defmodule AtlasWeb.CampaignRpcTest do
  use AtlasWeb.ConnCase, async: true

  import AtlasWeb.RpcHelpers
  import Atlas.Fixtures, only: [paragraph: 1, save_section: 5]

  alias Atlas.Campaigns.Campaign

  @fields ["id", "name", "descriptionJson", "descriptionRevision", "progressRewardsRevision"]

  setup %{conn: conn} do
    conn = put_req_header(conn, "accept", "application/json")
    gm = register(conn, "gm@campaign-rpc.example.com")
    other = register(conn, "other@campaign-rpc.example.com")
    other_gm = register(conn, "other-gm@campaign-rpc.example.com")

    assert %{"success" => true} =
             rpc(other_gm, "create_campaign", %{input: %{name: "Elsewhere"}, fields: @fields})

    assert %{"success" => true, "data" => %{"id" => id}} =
             rpc(gm, "create_campaign", %{input: %{name: "The Sunken Keep"}, fields: @fields})

    {:ok, conn: conn, gm: gm, other: other, other_gm: other_gm, id: id}
  end

  test "a signed-in user creates a campaign, becomes its GM, and sees two empty sections", ctx do
    assert %{
             "success" => true,
             "data" => %{
               "name" => "The Sunken Keep",
               "descriptionJson" => [],
               "descriptionRevision" => 0
             }
           } = rpc(ctx.gm, "get_campaign", %{getBy: %{id: ctx.id}, fields: @fields})

    assert %{"success" => true, "data" => [%{"id" => id}]} =
             rpc(ctx.gm, "list_campaigns", %{fields: @fields})

    assert id == ctx.id
  end

  test "non-members and GMs of other campaigns cannot read or save", ctx do
    for {who, email} <- [
          {ctx.other, "other@campaign-rpc.example.com"},
          {ctx.other_gm, "other-gm@campaign-rpc.example.com"}
        ] do
      assert %{"success" => false, "errors" => [%{"type" => "not_found"} | _]} =
               rpc(who, "get_campaign", %{getBy: %{id: ctx.id}, fields: @fields})

      assert {:error, %Ash.Error.Forbidden{}} =
               save_section(Campaign, ctx.id, :description, [paragraph("hi")], email)

      assert %{"success" => true, "data" => data} = rpc(who, "list_campaigns", %{fields: @fields})
      refute ctx.id in Enum.map(data, & &1["id"])
    end

    assert %{"data" => %{"descriptionRevision" => 0}} =
             rpc(ctx.gm, "get_campaign", %{getBy: %{id: ctx.id}, fields: @fields})
  end

  test "anonymous requests are rejected", ctx do
    for {action, params} <- [
          {"list_campaigns", %{fields: @fields}},
          {"get_campaign", %{getBy: %{id: ctx.id}, fields: @fields}},
          {"create_campaign", %{input: %{name: "x"}, fields: @fields}}
        ] do
      assert %{"error" => "Sign in to continue."} = rpc(ctx.conn, action, params, 401)
    end
  end

  test "clients cannot set the GM, revision, or schema columns", ctx do
    other_id = json_response(ctx.other, 200)["user"]["id"]

    for input <- [%{name: "x", gmId: other_id}, %{name: "x", descriptionRevision: 9}] do
      assert %{"success" => false} =
               rpc(ctx.gm, "create_campaign", %{input: input, fields: @fields})
    end
  end

  test "the validation endpoint checks a campaign name without creating a campaign", ctx do
    {session, token} = csrf(ctx.gm)

    for {name, valid?} <- [{"Ember", true}, {String.duplicate("a", 201), false}] do
      response =
        session
        |> recycle()
        |> put_private(:plug_skip_csrf_protection, false)
        |> put_req_header("x-csrf-token", token)
        |> post(~p"/rpc/validate", %{action: "create_campaign", input: %{name: name}})
        |> json_response(200)

      assert response["success"] == valid?
    end

    assert %{"data" => [%{"name" => "The Sunken Keep"}]} =
             rpc(ctx.gm, "list_campaigns", %{fields: ["name"]})
  end

  test "names must be present and at most 200 characters", ctx do
    for input <- [%{}, %{name: "  "}, %{name: String.duplicate("a", 201)}] do
      assert %{"success" => false} =
               rpc(ctx.gm, "create_campaign", %{input: input, fields: @fields})
    end
  end
end
