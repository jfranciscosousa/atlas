defmodule AtlasWeb.McpCheckpointsTest do
  @moduledoc """
  The MCP view of rich-text history.

  A checkpoint belongs to one section and one record. Only a person who may write that section
  may list, read or restore it. A restore writes a new revision, so it never loses text.
  """
  use AtlasWeb.ConnCase, async: true

  import AtlasWeb.McpHelpers
  import Atlas.Fixtures, only: [join_player: 2, paragraph: 1, save_section!: 5]

  alias Atlas.RichText.{Checkpoints, Collab, PlainText}

  setup do
    gm = Atlas.Fixtures.user()
    campaign = Atlas.Fixtures.campaign(gm)
    session = Ash.create!(Atlas.Campaigns.Session, %{campaign_id: campaign.id}, actor: gm)
    {player, _character} = join_player(campaign, gm)

    {:ok,
     gm: gm,
     campaign: campaign,
     session: session,
     player: player,
     token: token_for(gm),
     player_token: token_for(player)}
  end

  defp target(kind, id, section),
    do: elem(Collab.parse("#{kind}:#{id}:#{section}"), 1)

  defp input(kind, id, section, extra \\ %{}),
    do: %{input: Map.merge(%{kind: kind, id: id, section: section}, extra)}

  defp list(token, kind, id, section),
    do: ok!(token, "list_checkpoints", input(kind, id, section))

  defp read(token, kind, id, section, checkpoint_id),
    do: ok!(token, "read_checkpoint", input(kind, id, section, %{checkpoint_id: checkpoint_id}))

  defp restore(token, kind, id, section, checkpoint_id, extra),
    do:
      ok!(
        token,
        "restore_checkpoint",
        input(kind, id, section, Map.put(extra, :checkpoint_id, checkpoint_id))
      )

  defp text(record, section) do
    record
    |> Map.fetch!(Atlas.RichText.json_attribute(section))
    |> PlainText.render()
  end

  test "the GM lists, reads and restores a saved version", ctx do
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("First")], ctx.gm)
    {:ok, first} = Checkpoints.create(target("session", ctx.session.id, :prep))

    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("Second")], ctx.gm)

    assert %{
             "revision" => 2,
             "checkpoints" => [
               %{"id" => first_id, "revision" => 1, "preview" => "First", "inserted_at" => _}
             ]
           } = list(ctx.token, "session", ctx.session.id, "prep")

    assert first_id == first.id

    assert %{
             "id" => ^first_id,
             "revision" => 1,
             "audience" => "gm_only",
             "blocks" => [%{"type" => "paragraph", "content" => [%{"text" => "First"}]}]
           } = read(ctx.token, "session", ctx.session.id, "prep", first.id)

    assert %{"saved" => true, "revision" => 3, "audience" => "gm_only"} =
             restore(ctx.token, "session", ctx.session.id, "prep", first.id, %{
               expected_revision: 2
             })

    saved = Ash.get!(Atlas.Campaigns.Session, ctx.session.id, actor: ctx.gm)
    assert text(saved, :prep) == "First"

    assert %{"checkpoints" => [%{"revision" => 2}, %{"revision" => 1}]} =
             list(ctx.token, "session", ctx.session.id, "prep")
  end

  test "a player never sees or restores the history of a section they cannot edit", ctx do
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("Secret")], ctx.gm)
    {:ok, checkpoint} = Checkpoints.create(target("session", ctx.session.id, :prep))
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("Now")], ctx.gm)

    for {tool, extra} <- [
          {"list_checkpoints", %{}},
          {"read_checkpoint", %{checkpoint_id: checkpoint.id}},
          {"restore_checkpoint", %{checkpoint_id: checkpoint.id}}
        ] do
      assert {true, message} =
               call(ctx.player_token, tool, input("session", ctx.session.id, "prep", extra))

      assert message =~ "may change"
    end

    saved = Ash.get!(Atlas.Campaigns.Session, ctx.session.id, actor: ctx.gm)
    assert text(saved, :prep) == "Now"
  end

  test "a restore with an old revision changes nothing", ctx do
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("First")], ctx.gm)
    {:ok, checkpoint} = Checkpoints.create(target("session", ctx.session.id, :prep))
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("Second")], ctx.gm)

    assert {true, message} =
             call(
               ctx.token,
               "restore_checkpoint",
               input("session", ctx.session.id, "prep", %{
                 checkpoint_id: checkpoint.id,
                 expected_revision: 1
               })
             )

    assert message =~ "changed since you read it"
    saved = Ash.get!(Atlas.Campaigns.Session, ctx.session.id, actor: ctx.gm)
    assert text(saved, :prep) == "Second"
  end

  test "a checkpoint belongs to one section only", ctx do
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("First")], ctx.gm)
    {:ok, checkpoint} = Checkpoints.create(target("session", ctx.session.id, :prep))

    assert {true, message} =
             call(
               ctx.token,
               "read_checkpoint",
               input("session", ctx.session.id, "log", %{checkpoint_id: checkpoint.id})
             )

    assert message =~ "has no such checkpoint"
  end
end
