defmodule AtlasWeb.CheckpointRpcTest do
  @moduledoc """
  The app's view of rich-text history, and the check that MCP shows the same.

  The app calls the RPC actions below. MCP calls the tools. Both must show the same versions,
  the same previews and blocks, and hide the same sections. Only a person who may write a
  section may list, read or restore its history.
  """
  use AtlasWeb.ConnCase, async: true

  import AtlasWeb.McpHelpers, only: [token_for: 1, ok!: 3]
  import AtlasWeb.RpcHelpers
  import Atlas.Fixtures, only: [paragraph: 1, save_section!: 5]

  alias Atlas.RichText.{Checkpoints, Collab, PlainText}

  setup %{conn: conn} do
    conn = put_req_header(conn, "accept", "application/json")
    gm = register(conn, "gm@checkpoint-rpc.example.com")
    outsider = register(conn, "outsider@checkpoint-rpc.example.com")

    assert %{"success" => true, "data" => %{"id" => campaign_id}} =
             rpc(gm, "create_campaign", %{input: %{name: "The Sunken Keep"}, fields: ["id"]})

    assert %{"success" => true, "data" => %{"token" => invitation}} =
             rpc(gm, "create_invitation", %{
               input: %{campaignId: campaign_id},
               fields: ["token"]
             })

    player = register(conn, "ann@checkpoint-rpc.example.com")

    assert %{"success" => true} =
             rpc(player, "join_campaign", %{input: %{token: invitation}, fields: ["id"]})

    gm_user = Atlas.Fixtures.user_by_email("gm@checkpoint-rpc.example.com")
    player_user = Atlas.Fixtures.user_by_email("ann@checkpoint-rpc.example.com")
    session = Ash.create!(Atlas.Campaigns.Session, %{campaign_id: campaign_id}, actor: gm_user)

    {:ok,
     gm: gm,
     player: player,
     outsider: outsider,
     campaign_id: campaign_id,
     session: session,
     gm_user: gm_user,
     player_user: player_user,
     gm_token: token_for(gm_user),
     player_token: token_for(player_user)}
  end

  defp target(kind, id, section),
    do: elem(Collab.parse("#{kind}:#{id}:#{section}"), 1)

  defp app(who, action, kind, id, section, extra \\ %{}) do
    rpc(who, action, %{
      input: Map.merge(%{kind: kind, id: id, section: section}, extra)
    })
  end

  defp mcp(token, action, kind, id, section, extra \\ %{}) do
    ok!(token, action, %{
      input: Map.merge(%{kind: kind, id: id, section: section}, extra)
    })
  end

  defp text(record, section) do
    record
    |> Map.fetch!(Atlas.RichText.json_attribute(section))
    |> PlainText.render()
  end

  test "the GM lists, reads and restores a section's history in the app and through MCP", ctx do
    save_section!(
      Atlas.Campaigns.Session,
      ctx.session.id,
      :prep,
      [paragraph("First")],
      ctx.gm_user
    )

    {:ok, first} = Checkpoints.create(target("session", ctx.session.id, :prep))

    save_section!(
      Atlas.Campaigns.Session,
      ctx.session.id,
      :prep,
      [paragraph("Second")],
      ctx.gm_user
    )

    app_list = app(ctx.gm, "list_checkpoints", "session", ctx.session.id, "prep")
    mcp_list = mcp(ctx.gm_token, "list_checkpoints", "session", ctx.session.id, "prep")

    assert %{"success" => true, "data" => app_history} = app_list
    assert app_history == mcp_list

    assert %{
             "revision" => 2,
             "checkpoints" => [
               %{"id" => first_id, "revision" => 1, "preview" => "First", "inserted_at" => _}
             ]
           } = app_history

    assert first_id == first.id

    assert %{"success" => true, "data" => app_read} =
             app(ctx.gm, "read_checkpoint", "session", ctx.session.id, "prep", %{
               checkpointId: first.id
             })

    assert app_read ==
             mcp(ctx.gm_token, "read_checkpoint", "session", ctx.session.id, "prep", %{
               checkpoint_id: first.id
             })

    assert %{
             "id" => ^first_id,
             "revision" => 1,
             "audience" => "gm_only",
             "blocks" => [%{"type" => "paragraph", "content" => [%{"text" => "First"}]}]
           } = app_read

    assert %{"success" => true, "data" => %{"saved" => true, "revision" => 3}} =
             app(ctx.gm, "restore_checkpoint", "session", ctx.session.id, "prep", %{
               checkpointId: first.id,
               expectedRevision: 2
             })

    saved = Ash.get!(Atlas.Campaigns.Session, ctx.session.id, actor: ctx.gm_user)
    assert text(saved, :prep) == "First"

    assert %{"success" => true, "data" => %{"checkpoints" => [second, previous]}} =
             app(ctx.gm, "list_checkpoints", "session", ctx.session.id, "prep")

    assert %{"revision" => 2, "preview" => "Second"} = second
    assert %{"revision" => 1, "preview" => "First"} = previous

    assert %{"saved" => true, "revision" => 4, "audience" => "gm_only"} =
             mcp(ctx.gm_token, "restore_checkpoint", "session", ctx.session.id, "prep", %{
               checkpoint_id: second["id"],
               expected_revision: 3
             })

    saved = Ash.get!(Atlas.Campaigns.Session, ctx.session.id, actor: ctx.gm_user)
    assert text(saved, :prep) == "Second"
  end

  test "a player cannot list, read or restore the history of a section they cannot edit", ctx do
    save_section!(
      Atlas.Campaigns.Session,
      ctx.session.id,
      :prep,
      [paragraph("Secret")],
      ctx.gm_user
    )

    {:ok, checkpoint} = Checkpoints.create(target("session", ctx.session.id, :prep))
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("Now")], ctx.gm_user)

    for who <- [ctx.player, ctx.outsider],
        {action, extra} <- [
          {"list_checkpoints", %{}},
          {"read_checkpoint", %{checkpointId: checkpoint.id}},
          {"restore_checkpoint", %{checkpointId: checkpoint.id}}
        ] do
      assert %{"success" => false, "errors" => [%{"message" => message}]} =
               app(who, action, "session", ctx.session.id, "prep", extra)

      assert message == "is not a section that exists and that you may change"
    end

    saved = Ash.get!(Atlas.Campaigns.Session, ctx.session.id, actor: ctx.gm_user)
    assert text(saved, :prep) == "Now"
  end

  test "restoring a missing checkpoint names the missing checkpoint", ctx do
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("Now")], ctx.gm_user)

    assert %{"success" => false, "errors" => [%{"message" => message}]} =
             app(ctx.gm, "restore_checkpoint", "session", ctx.session.id, "prep", %{
               checkpointId: Ecto.UUID.generate()
             })

    assert message == "has no such checkpoint"
    saved = Ash.get!(Atlas.Campaigns.Session, ctx.session.id, actor: ctx.gm_user)
    assert text(saved, :prep) == "Now"
  end

  test "a player who may edit a section lists and reads its history", ctx do
    note =
      Ash.create!(Atlas.Content.Note, %{campaign_id: ctx.campaign_id, title: "Shared"},
        actor: ctx.gm_user
      )

    note
    |> Ash.Changeset.for_update(:set_visibility, %{visibility: :everyone}, actor: ctx.gm_user)
    |> Ash.update!()

    save_section!(Atlas.Content.Note, note.id, :body, [paragraph("First")], ctx.player_user)
    {:ok, checkpoint} = Checkpoints.create(target("note", note.id, :body))

    assert %{"success" => true, "data" => %{"checkpoints" => [%{"preview" => "First"}]}} =
             app(ctx.player, "list_checkpoints", "note", note.id, "body")

    assert %{"success" => true, "data" => %{"blocks" => [%{"type" => "paragraph"}]}} =
             app(ctx.player, "read_checkpoint", "note", note.id, "body", %{
               checkpointId: checkpoint.id
             })
  end
end
