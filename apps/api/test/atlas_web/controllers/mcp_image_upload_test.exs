defmodule AtlasWeb.McpImageUploadTest do
  use AtlasWeb.ConnCase, async: true

  import Atlas.ImageFixtures
  import AtlasWeb.McpHelpers
  import AtlasWeb.RpcHelpers, only: [register: 2, rpc: 3]

  alias Atlas.Fixtures
  alias Atlas.Images.UploadRequest
  alias Atlas.Repo

  setup %{conn: conn} do
    gm_conn = register(conn, "image-gm@mcp-image-upload.example.com")

    gm =
      Ash.get!(Atlas.Accounts.User, json_response(gm_conn, 200)["user"]["id"], authorize?: false)

    campaign = Fixtures.campaign(gm)
    session = Ash.create!(Atlas.Campaigns.Session, %{campaign_id: campaign.id}, actor: gm)
    {:ok, gm_conn: gm_conn, gm: gm, campaign: campaign, session: session, token: token_for(gm)}
  end

  test "tool discovery directs local and generated files to multipart, not Base64", ctx do
    tools =
      build_conn()
      |> put_req_header("authorization", "Bearer " <> ctx.token)
      |> put_req_header("accept", "application/json, text/event-stream")
      |> post("/mcp", %{jsonrpc: "2.0", id: 1, method: "tools/list"})
      |> json_response(200)
      |> get_in(["result", "tools"])
      |> Map.new(&{&1["name"], &1["description"]})

    assert tools["begin_image_upload"] =~ "multipart/form-data"
    assert tools["begin_image_upload"] =~ "Treat the upload credential as a secret."
    assert tools["begin_image_upload"] =~ ~r/^  curl --disable .*--header @-/m
    assert tools["begin_image_upload"] =~ "Never encode the file as"
    assert tools["upload_image"] =~ "use begin_image_upload"
    assert Map.has_key?(tools, "get_image_upload")
  end

  test "a local multipart upload returns an image block that the GM can add to prep", ctx do
    inputs = inputs(ctx)
    upload = start(ctx, inputs)
    refute Map.has_key?(upload, "browser_url")
    assert %{"status" => "pending"} = status(ctx.token, upload)

    image = encode(solid(64, 48, [1, 2, 3]), ".jpg")
    assert response(transfer(upload, image), 204) == ""

    assert %{
             "id" => image_id,
             "status" => "ready",
             "width" => 64,
             "height" => 48,
             "block" => %{"type" => "image", "props" => %{"url" => ref}} = block
           } = status(ctx.token, upload)

    assert ref == "atlas-image:#{image_id}"

    args = Map.take(inputs, [:kind, :id, :section])
    operation = %{op: "insert", blocks: [block]}
    edit = Map.put(args, :operations, [operation])
    assert %{"saved" => true} = ok!(ctx.token, "edit_blocks", %{input: edit})

    assert %{"blocks" => [%{"type" => "image", "props" => %{"url" => ^ref}}]} =
             ok!(ctx.token, "read_blocks", %{input: args})

    assert %{"success" => true, "data" => url} =
             rpc(ctx.gm_conn, "get_image_url", %{input: %{id: image_id}})

    assert <<"RIFF", _::binary-size(4), "WEBP", _::binary>> =
             build_conn() |> get(url) |> response(200)
  end

  test "repeating the request or transfer does not create another image", ctx do
    inputs = inputs(ctx)
    upload = start(ctx, inputs)
    assert upload == start(ctx, inputs)

    image = png()
    assert response(transfer(upload, image), 204) == ""
    assert %{"id" => image_id} = status(ctx.token, upload)
    assert response(transfer(upload, image), 204) == ""
    assert %{"id" => ^image_id} = status(ctx.token, upload)
  end

  test "a player cannot upload to prep or see a GM's uploaded image there", ctx do
    inputs = inputs(ctx)
    upload = start(ctx, inputs)
    assert response(transfer(upload, png()), 204) == ""
    assert %{"id" => image_id, "block" => block} = status(ctx.token, upload)

    args = Map.take(inputs, [:kind, :id, :section])
    edit = Map.put(args, :operations, [%{op: "insert", blocks: [block]}])
    assert %{"saved" => true} = ok!(ctx.token, "edit_blocks", %{input: edit})

    {player, _} = Fixtures.join_player(ctx.campaign, ctx.gm)
    player_token = token_for(player)
    assert {true, _} = call(player_token, "read_blocks", %{input: args})
    assert {true, _} = call(player_token, "begin_image_upload", %{input: inputs})
    assert {true, message} = call(player_token, "get_image_upload", status_input(upload))
    assert message =~ "was not found"
    refute message =~ image_id
    refute message =~ upload["upload"]["bearer_token"]
  end

  test "another MCP connection for the same GM cannot read the upload status", ctx do
    upload = start(ctx, inputs(ctx))
    other = token_for(ctx.gm)

    assert {true, message} = call(other, "get_image_upload", status_input(upload))

    assert {true, ^message} =
             call(other, "get_image_upload", %{input: %{upload_id: Ecto.UUID.generate()}})
  end

  test "a signed-in Atlas session does not replace the scoped upload credential", ctx do
    upload = start(ctx, inputs(ctx))
    path = URI.parse(upload["upload"]["url"]).path

    assert ctx.gm_conn |> recycle() |> multipart(path, png()) |> json_response(401)
    assert %{"status" => "pending"} = status(ctx.token, upload)
  end

  test "an upload credential cannot be used for a different request", ctx do
    upload = start(ctx, inputs(ctx))
    other = start(ctx, inputs(ctx))
    path = URI.parse(other["upload"]["url"]).path
    token = upload["upload"]["bearer_token"]

    conn =
      build_conn()
      |> put_req_header("authorization", "Bearer " <> token)
      |> put_req_header("content-type", "application/json")
      |> post(path, "not json")

    assert %{"error" => _} = json_response(conn, 401)
  end

  test "revoking the MCP connection revokes its upload credential", ctx do
    upload = start(ctx, inputs(ctx))

    assert %{"data" => [%{"id" => id}]} =
             rpc(ctx.gm_conn, "list_mcp_connections", %{fields: ["id"]})

    assert %{"success" => true} = rpc(ctx.gm_conn, "revoke_mcp_connection", %{identity: id})
    assert %{"error" => _} = transfer(upload, png()) |> json_response(401)
  end

  test "a bad file leaves a failure and the same request accepts a retry", ctx do
    upload = start(ctx, inputs(ctx))
    assert %{"error" => _} = transfer(upload, "%PDF-1.7") |> json_response(415)

    assert %{"status" => "failed", "error" => "unsupported_type"} = status(ctx.token, upload)

    assert response(transfer(upload, png()), 204) == ""
    assert %{"status" => "ready"} = status(ctx.token, upload)
  end

  test "a file over the advertised image limit is refused as too large", ctx do
    upload = start(ctx, inputs(ctx))
    oversized = :binary.copy(<<0>>, upload["max_bytes"] + 1)

    assert %{"error" => _} = transfer(upload, oversized) |> json_response(413)
    assert %{"status" => "failed", "error" => "too_large"} = status(ctx.token, upload)
  end

  test "an expired request cannot accept bytes", ctx do
    upload = start(ctx, inputs(ctx))
    # The upload endpoints cannot advance the clock or expire a request on demand.
    UploadRequest
    |> Repo.get!(upload["upload_id"])
    |> Ecto.Changeset.change(expires_at: ~U[2000-01-01 00:00:00Z])
    |> Repo.update!()

    assert %{"status" => "expired"} = status(ctx.token, upload)
    assert %{"error" => _} = transfer(upload, png()) |> json_response(401)
  end

  test "concurrent transfers resolve to one image", ctx do
    upload = start(ctx, inputs(ctx))
    image = png()

    supervisor = start_supervised!(Task.Supervisor)

    tasks =
      for _ <- 1..2 do
        task =
          Task.Supervisor.async_nolink(supervisor, fn ->
            receive do
              :transfer -> transfer(upload, image).status
            end
          end)

        Ecto.Adapters.SQL.Sandbox.allow(Repo, self(), task.pid)
        task
      end

    Enum.each(tasks, &send(&1.pid, :transfer))
    statuses = Task.await_many(tasks)

    assert 204 in statuses
    assert Enum.all?(statuses, &(&1 in [204, 409]))
    assert %{"status" => "ready", "id" => image_id} = status(ctx.token, upload)
    assert transfer(upload, image).status == 204
    assert %{"id" => ^image_id} = status(ctx.token, upload)
  end

  test "a request ID cannot be reused for a different section", ctx do
    args = inputs(ctx)
    start(ctx, args)

    assert {true, message} =
             call(ctx.token, "begin_image_upload", %{input: %{args | section: "log"}})

    assert message =~ "different section"
  end

  defp inputs(ctx),
    do: %{kind: "session", id: ctx.session.id, section: "prep", request_id: Ecto.UUID.generate()}

  defp start(ctx, args), do: ok!(ctx.token, "begin_image_upload", %{input: args})
  defp status(token, upload), do: ok!(token, "get_image_upload", status_input(upload))
  defp status_input(upload), do: %{input: %{upload_id: upload["upload_id"]}}

  defp transfer(%{"upload" => upload}, binary) do
    build_conn()
    |> put_req_header("authorization", "Bearer " <> upload["bearer_token"])
    |> multipart(URI.parse(upload["url"]).path, binary)
  end

  defp multipart(conn, path, binary) do
    boundary = "atlas-test-image"

    body =
      "--#{boundary}\r\n" <>
        ~s(Content-Disposition: form-data; name="file"; filename="test-image") <>
        "\r\nContent-Type: application/octet-stream\r\n\r\n" <>
        binary <> "\r\n--#{boundary}--\r\n"

    conn
    |> put_req_header("content-type", "multipart/form-data; boundary=#{boundary}")
    |> post(path, body)
  end
end
