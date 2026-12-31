defmodule Atlas.RichText.CheckpointsTest do
  use Atlas.DataCase, async: true
  use Oban.Testing, repo: Atlas.Repo

  import Atlas.Fixtures

  alias Atlas.Documents.CheckpointJob
  alias Atlas.RichText.{Checkpoints, Collab, PlainText}

  setup do
    gm = user()
    campaign = campaign(gm)
    session = Ash.create!(Atlas.Campaigns.Session, %{campaign_id: campaign.id}, actor: gm)
    target = target("session", session.id, :prep)
    {:ok, _} = Collab.open(target, gm)

    %{gm: gm, campaign: campaign, session: session, target: target}
  end

  defp target(kind, id, section),
    do: elem(Collab.parse("#{kind}:#{id}:#{section}"), 1)

  defp args(kind, id, section, extra \\ %{}) do
    Map.merge(%{kind: kind, id: id, section: section}, extra)
  end

  # The editor cannot set past edit or checkpoint times.
  defp set_times(target, edited_at, checkpointed_at) do
    Repo.query!(
      """
      UPDATE rich_text_docs SET edited_at = $1, checkpointed_at = COALESCE($2, checkpointed_at)
      WHERE kind = $3 AND record_id = $4 AND section = $5
      """,
      [
        edited_at,
        checkpointed_at,
        target.kind,
        Ecto.UUID.dump!(target.id),
        to_string(target.section)
      ]
    )
  end

  defp history(%{gm: gm, session: session}) do
    {:ok, %{checkpoints: checkpoints}} = Checkpoints.list(gm, args("session", session.id, :prep))
    checkpoints
  end

  defp text(record, section) do
    record
    |> Map.fetch!(Atlas.RichText.json_attribute(section))
    |> PlainText.render()
  end

  test "a save schedules the next check, and the job saves a due revision", ctx do
    {:ok, plan} =
      Atlas.Mcp.EditBlocks.plan(ctx.gm, %{
        kind: :session,
        id: ctx.session.id,
        section: :prep,
        operations: [
          %{"op" => "insert", "blocks" => [%{"type" => "paragraph", "content" => "First"}]}
        ]
      })

    assert {:ok, {:changed, 1}} = Collab.apply_update(plan.target, ctx.gm, plan.update)

    assert_enqueued(
      worker: CheckpointJob,
      args: %{kind: "session", id: ctx.session.id, section: "prep"}
    )

    now = DateTime.utc_now()
    set_times(ctx.target, DateTime.add(now, -31, :second), DateTime.add(now, -31, :second))

    assert :ok =
             perform_job(CheckpointJob, %{
               kind: "session",
               id: ctx.session.id,
               section: "prep"
             })

    assert [%{revision: 1}] = history(ctx)
  end

  test "creates one checkpoint after 30 seconds without edits", ctx do
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("First")], ctx.gm)

    now = DateTime.utc_now()
    set_times(ctx.target, DateTime.add(now, -31, :second), DateTime.add(now, -31, :second))

    assert {:ok, :created} = Checkpoints.sweep(ctx.target, now)
    assert [%{revision: 1, id: id}] = history(ctx)

    assert {:ok, %{blocks: [%{"content" => [%{"text" => "First"}]}]}} =
             Checkpoints.read(
               ctx.gm,
               args("session", ctx.session.id, :prep, %{checkpoint_id: id})
             )

    assert {:ok, :none} = Checkpoints.sweep(ctx.target, now)
    assert [%{id: ^id}] = history(ctx)
  end

  test "waits while edits are recent, and saves every 5 minutes of editing", ctx do
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("First")], ctx.gm)

    now = DateTime.utc_now()
    set_times(ctx.target, DateTime.add(now, -10, :second), DateTime.add(now, -10, :second))
    assert {:ok, {:wait, 20}} = Checkpoints.sweep(ctx.target, now)

    set_times(ctx.target, now, DateTime.add(now, -301, :second))
    assert {:ok, :created} = Checkpoints.sweep(ctx.target, now)
    assert [%{revision: 1}] = history(ctx)
  end

  defp save_text!(ctx, text) do
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph(text)], ctx.gm)
  end

  test "identical content at a new revision makes no second checkpoint, but marks it done", ctx do
    save_text!(ctx, "Same")
    assert {:ok, %{revision: 1}} = Checkpoints.create(ctx.target)

    # Type and undo: revision 2 holds the same JSON as revision 1.
    save_text!(ctx, "Same")
    assert Ash.get!(Atlas.Campaigns.Session, ctx.session.id, actor: ctx.gm).prep_revision == 2

    now = DateTime.utc_now()
    set_times(ctx.target, DateTime.add(now, -31, :second), DateTime.add(now, -31, :second))

    assert {:ok, :none} = Checkpoints.sweep(ctx.target, now)
    assert [%{revision: 1}] = history(ctx)

    set_times(ctx.target, now, nil)
    assert {:ok, :none} = Checkpoints.sweep(ctx.target, now)

    save_text!(ctx, "Different")
    next_edit = DateTime.add(now, 280, :second)
    set_times(ctx.target, next_edit, nil)
    assert {:ok, {:wait, 20}} = Checkpoints.sweep(ctx.target, next_edit)
  end

  test "create skips the same revision and identical content at a later revision", ctx do
    save_text!(ctx, "Same")
    assert {:ok, %{revision: 1}} = Checkpoints.create(ctx.target)
    assert {:ok, :none} = Checkpoints.create(ctx.target)
    save_text!(ctx, "Same")

    assert {:ok, :none} = Checkpoints.create(ctx.target)
    assert [%{revision: 1}] = history(ctx)

    now = DateTime.utc_now()
    set_times(ctx.target, now, now)
    assert {:ok, :none} = Checkpoints.sweep(ctx.target, now)
  end

  test "a section can return to older text and keep all three checkpoints", ctx do
    for text <- ["A", "B", "A"] do
      save_text!(ctx, text)
      assert {:ok, %{id: _}} = Checkpoints.create(ctx.target)
    end

    assert [
             %{revision: 3, preview: "A"},
             %{revision: 2, preview: "B"},
             %{revision: 1, preview: "A"}
           ] =
             history(ctx)
  end

  test "restoring the newest checkpoint's own content makes no duplicate snapshot", ctx do
    save_text!(ctx, "First")
    {:ok, checkpoint} = Checkpoints.create(ctx.target)

    assert {:ok, %{saved: true, revision: 2}} =
             Checkpoints.restore(
               ctx.gm,
               args("session", ctx.session.id, :prep, %{checkpoint_id: checkpoint.id})
             )

    saved = Ash.get!(Atlas.Campaigns.Session, ctx.session.id, actor: ctx.gm)
    assert text(saved, :prep) == "First"
    assert saved.prep_revision == 2
    assert [%{revision: 1}] = history(ctx)
  end

  test "restoring an older checkpoint still saves a different current text", ctx do
    save_text!(ctx, "A")
    {:ok, older} = Checkpoints.create(ctx.target)
    save_text!(ctx, "B")
    {:ok, _} = Checkpoints.create(ctx.target)
    save_text!(ctx, "C")

    assert {:ok, %{saved: true, revision: 4}} =
             Checkpoints.restore(
               ctx.gm,
               args("session", ctx.session.id, :prep, %{checkpoint_id: older.id})
             )

    assert [%{revision: 3, id: before_restore}, %{revision: 2}, %{revision: 1}] = history(ctx)

    assert {:ok, %{blocks: [%{"content" => [%{"text" => "C"}]}]}} =
             Checkpoints.read(
               ctx.gm,
               args("session", ctx.session.id, :prep, %{checkpoint_id: before_restore})
             )
  end

  test "a restore marks the new revision done, so the sweep stores no copy of the restored text",
       ctx do
    save_text!(ctx, "A")
    {:ok, older} = Checkpoints.create(ctx.target)
    save_text!(ctx, "B")

    assert {:ok, %{saved: true, revision: 3}} =
             Checkpoints.restore(
               ctx.gm,
               args("session", ctx.session.id, :prep, %{checkpoint_id: older.id})
             )

    saved = Ash.get!(Atlas.Campaigns.Session, ctx.session.id, actor: ctx.gm)
    assert text(saved, :prep) == "A"
    assert saved.prep_revision == 3
    assert [%{revision: 2}, %{revision: 1}] = history(ctx)

    now = DateTime.utc_now()
    set_times(ctx.target, now, now)
    assert {:ok, :none} = Checkpoints.sweep(ctx.target, now)
    assert {:ok, :none} = Checkpoints.sweep(ctx.target, DateTime.add(now, 31, :second))
    assert [%{revision: 2}, %{revision: 1}] = history(ctx)

    save_text!(ctx, "C")
    set_times(ctx.target, DateTime.add(now, -31, :second), DateTime.add(now, -31, :second))
    assert {:ok, :created} = Checkpoints.sweep(ctx.target, now)
    assert [%{revision: 4}, %{revision: 2}, %{revision: 1}] = history(ctx)
  end

  test "a player cannot discover GM-only prep through its history", ctx do
    {player, _character} = join_player(ctx.campaign, ctx.gm)
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("Secret")], ctx.gm)
    {:ok, checkpoint} = Checkpoints.create(ctx.target)
    missing_session_id = Ash.UUID.generate()

    for {action, extra} <- [
          {&Checkpoints.list/2, %{}},
          {&Checkpoints.read/2, %{checkpoint_id: checkpoint.id}},
          {&Checkpoints.restore/2, %{checkpoint_id: checkpoint.id}}
        ] do
      assert {:error, _} =
               missing = action.(player, args("session", missing_session_id, :prep, extra))

      assert action.(player, args("session", ctx.session.id, :prep, extra)) == missing
    end
  end

  test "history hides the name of a mention that the reader may not see", ctx do
    hidden = entry(ctx.gm, ctx.campaign, "npc", "GM secret")

    note =
      Ash.create!(Atlas.Content.Note, %{campaign_id: ctx.campaign.id, title: "Shared"},
        actor: ctx.gm
      )

    note
    |> Ash.Changeset.for_update(:set_visibility, %{visibility: :everyone}, actor: ctx.gm)
    |> Ash.update!()

    blocks = [
      %{
        "id" => "p1",
        "type" => "paragraph",
        "props" => %{},
        "content" => [
          %{"type" => "mention", "props" => %{"kind" => "npc", "id" => hidden.id}}
        ],
        "children" => []
      }
    ]

    save_section!(Atlas.Content.Note, note.id, :body, blocks, ctx.gm)
    {:ok, checkpoint} = Checkpoints.create(target("note", note.id, :body))

    {player, _character} = join_player(ctx.campaign, ctx.gm)

    assert {:ok, %{checkpoints: [summary]}} =
             Checkpoints.list(player, args("note", note.id, :body))

    assert summary.preview == "Restricted entry"

    assert {:ok, %{blocks: [block]}} =
             Checkpoints.read(
               player,
               args("note", note.id, :body, %{checkpoint_id: checkpoint.id})
             )

    assert [%{"props" => %{"label" => "Restricted entry"}}] = block["content"]

    assert {:ok, %{checkpoints: [gm_summary]}} =
             Checkpoints.list(ctx.gm, args("note", note.id, :body))

    assert gm_summary.preview == "GM secret"
  end

  test "an editor lists and reads the history of a section they may edit", ctx do
    {player, _character} = join_player(ctx.campaign, ctx.gm)

    note =
      Ash.create!(Atlas.Content.Note, %{campaign_id: ctx.campaign.id, title: "Shared"},
        actor: ctx.gm
      )

    note
    |> Ash.Changeset.for_update(:set_visibility, %{visibility: :everyone}, actor: ctx.gm)
    |> Ash.update!()

    save_section!(Atlas.Content.Note, note.id, :body, [paragraph("First")], player)
    {:ok, checkpoint} = Checkpoints.create(target("note", note.id, :body))

    assert {:ok, %{revision: 1, checkpoints: [summary]}} =
             Checkpoints.list(player, args("note", note.id, :body))

    assert summary.revision == 1
    assert summary.preview == "First"

    assert {:ok, %{revision: 1, blocks: [block], audience: :everyone}} =
             Checkpoints.read(
               player,
               args("note", note.id, :body, %{checkpoint_id: checkpoint.id})
             )

    assert block["type"] == "paragraph"
  end
end
