defmodule AtlasWeb.McpImageUploadTest do
  use AtlasWeb.ConnCase, async: true

  import Atlas.ImageFixtures
  import AtlasWeb.McpHelpers
  import AtlasWeb.RpcHelpers, only: [csrf: 1, register: 2, rpc: 3]

  alias Atlas.Fixtures
  alias Atlas.Images.UploadRequest
  alias Atlas.Repo

  setup %{conn: conn} do
    gm_conn = register(conn, "image-gm@example.com")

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
    refute Map.has_key?(tools, "upload_image_data")
  end

  test "a local multipart upload returns the usual block for GM-only prep", ctx do
    inputs = inputs(ctx)
    upload = start(ctx, inputs)
    assert upload == start(ctx, inputs)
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
    assert response(transfer(upload, image), 204) == ""
    assert %{"id" => ^image_id} = status(ctx.token, upload)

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

    {player, _} = Fixtures.join_player(ctx.campaign, ctx.gm)
    player_token = token_for(player)
    assert {true, _} = call(player_token, "read_blocks", %{input: args})
    assert {true, _} = call(player_token, "begin_image_upload", %{input: inputs})
    assert {true, message} = call(player_token, "get_image_upload", status_input(upload))
    assert message =~ "was not found"
    refute message =~ image_id
    refute message =~ upload["upload"]["bearer_token"]
    assert {true, _} = call(token_for(ctx.gm), "get_image_upload", status_input(upload))
  end

  test "the upload page accepts multipart only from the same signed-in account", ctx do
    upload = start(ctx, inputs(ctx))
    path = "/api/image-uploads/#{upload["upload_id"]}"
    other = register(build_conn(), "different-image-account@example.com")
    assert build_conn() |> get(path) |> json_response(404)
    assert other |> recycle() |> get(path) |> json_response(404)
    assert ctx.gm_conn |> recycle() |> get(path) |> json_response(200) == %{"complete" => false}

    {session, csrf_token} = csrf(ctx.gm_conn)
    image = encode(solid(64, 48, [1, 2, 3]), ".webp")
    session = session |> recycle() |> put_private(:plug_skip_csrf_protection, false)

    assert_error_sent 403, fn -> multipart(session, path, image) end

    session
    |> put_req_header("x-csrf-token", csrf_token)
    |> multipart(path, image)
    |> response(204)

    assert %{"status" => "ready"} = status(ctx.token, upload)
    assert ctx.gm_conn |> recycle() |> get(path) |> json_response(200) == %{"complete" => true}
  end

  test "the credential authorizes only its upload and is revoked with the connection", ctx do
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

    [grant] = Ash.read!(Atlas.Mcp.Grant, action: :list, actor: ctx.gm)
    Ash.destroy!(grant, actor: ctx.gm)
    assert %{"error" => _} = transfer(upload, png()) |> json_response(401)
  end

  test "a bad file leaves a failure and the same request accepts a retry", ctx do
    upload = start(ctx, inputs(ctx))
    assert %{"error" => _} = transfer(upload, "%PDF-1.7") |> json_response(415)

    assert %{"status" => "failed", "error" => "unsupported_type"} = status(ctx.token, upload)

    assert response(transfer(upload, png()), 204) == ""
    assert %{"status" => "ready"} = status(ctx.token, upload)
  end

  test "a file over the image limit is refused before it is decoded", ctx do
    upload = start(ctx, inputs(ctx))
    oversized = :binary.copy(<<0>>, upload["max_bytes"] + 1)

    assert %{"error" => _} = transfer(upload, oversized) |> json_response(413)
    assert %{"status" => "failed", "error" => "too_large"} = status(ctx.token, upload)
  end

  test "an expired request cannot accept bytes by either upload path", ctx do
    upload = start(ctx, inputs(ctx))
    request = Repo.get!(UploadRequest, upload["upload_id"])

    request
    |> Ecto.Changeset.change(expires_at: DateTime.add(request.expires_at, -601))
    |> Repo.update!()

    assert %{"status" => "expired"} = status(ctx.token, upload)
    assert %{"error" => _} = transfer(upload, png()) |> json_response(401)

    path = "/api/image-uploads/#{upload["upload_id"]}"
    assert ctx.gm_conn |> recycle() |> get(path) |> json_response(404)
  end

  test "concurrent transfers resolve to one image", ctx do
    upload = start(ctx, inputs(ctx))
    image = png()

    tasks =
      for _ <- 1..2 do
        task =
          Task.async(fn ->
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
