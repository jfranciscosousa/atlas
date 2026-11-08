defmodule Atlas.RichText.CheckpointsTest do
  use Atlas.DataCase, async: true
  use Oban.Testing, repo: Atlas.Repo

  import Atlas.Fixtures

  alias Atlas.Documents.{Checkpoint, CheckpointJob, Doc}
  alias Atlas.RichText.{Checkpoints, Collab, PlainText}

  require Ash.Query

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

  defp doc(target) do
    Doc
    |> Ash.Query.filter(
      kind == ^target.kind and record_id == ^target.id and
        section == ^Atom.to_string(target.section)
    )
    |> Ash.read_one!(authorize?: false)
  end

  defp set_times(target, edited_at, checkpointed_at) do
    Repo.query!(
      "UPDATE rich_text_docs SET edited_at = $1, checkpointed_at = $2 WHERE id = $3",
      [edited_at, checkpointed_at, Ecto.UUID.dump!(doc(target).id)]
    )
  end

  defp checkpoints(target) do
    Checkpoint
    |> Ash.Query.filter(
      kind == ^target.kind and record_id == ^target.id and
        section == ^Atom.to_string(target.section)
    )
    |> Ash.Query.sort(revision: :asc)
    |> Ash.read!(authorize?: false)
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

    assert [checkpoint] = checkpoints(ctx.target)
    assert checkpoint.revision == 1
  end

  test "creates one checkpoint after 30 seconds without edits", ctx do
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("First")], ctx.gm)

    now = DateTime.utc_now()
    set_times(ctx.target, DateTime.add(now, -31, :second), DateTime.add(now, -31, :second))

    assert {:ok, :created} = Checkpoints.sweep(ctx.target, now)
    assert [checkpoint] = checkpoints(ctx.target)
    assert checkpoint.revision == 1
    assert PlainText.render(checkpoint.json) == "First"

    assert {:ok, :none} = Checkpoints.sweep(ctx.target, now)
    assert [_] = checkpoints(ctx.target)
  end

  test "waits while edits are recent, and saves every 5 minutes of editing", ctx do
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("First")], ctx.gm)

    now = DateTime.utc_now()
    set_times(ctx.target, DateTime.add(now, -10, :second), DateTime.add(now, -10, :second))
    assert {:ok, {:wait, 20}} = Checkpoints.sweep(ctx.target, now)

    set_times(ctx.target, now, DateTime.add(now, -301, :second))
    assert {:ok, :created} = Checkpoints.sweep(ctx.target, now)
    assert [checkpoint] = checkpoints(ctx.target)
    assert checkpoint.revision == 1
  end

  test "create copies each new revision once", ctx do
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("First")], ctx.gm)

    assert {:ok, %Checkpoint{revision: 1}} = Checkpoints.create(ctx.target)
    assert {:ok, :none} = Checkpoints.create(ctx.target)
    assert [_] = checkpoints(ctx.target)
  end

  defp save_text!(ctx, text) do
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph(text)], ctx.gm)
  end

  test "identical content at a new revision makes no second checkpoint, but marks it done", ctx do
    save_text!(ctx, "Same")
    assert {:ok, %Checkpoint{revision: 1}} = Checkpoints.create(ctx.target)

    # Type and undo: revision 2 holds the same JSON as revision 1.
    save_text!(ctx, "Same")
    assert Ash.get!(Atlas.Campaigns.Session, ctx.session.id, actor: ctx.gm).prep_revision == 2

    now = DateTime.utc_now()
    set_times(ctx.target, DateTime.add(now, -31, :second), DateTime.add(now, -31, :second))

    assert {:ok, :none} = Checkpoints.sweep(ctx.target, now)
    assert [%{revision: 1}] = checkpoints(ctx.target)

    marked = doc(ctx.target)
    assert marked.checkpointed_revision == 2
    assert DateTime.diff(marked.checkpointed_at, now, :second) == 0

    assert {:ok, :none} = Checkpoints.sweep(ctx.target, now)
  end

  test "create skips content equal to the newest checkpoint and advances the marks", ctx do
    save_text!(ctx, "Same")
    assert {:ok, %Checkpoint{}} = Checkpoints.create(ctx.target)
    save_text!(ctx, "Same")

    assert {:ok, :none} = Checkpoints.create(ctx.target)
    assert [_] = checkpoints(ctx.target)
    assert doc(ctx.target).checkpointed_revision == 2
  end

  test "A, B, A keeps three checkpoints", ctx do
    for text <- ["A", "B", "A"] do
      save_text!(ctx, text)
      assert {:ok, %Checkpoint{}} = Checkpoints.create(ctx.target)
    end

    assert [%{revision: 1}, %{revision: 2}, %{revision: 3}] = checkpoints(ctx.target)
  end

  test "sweep returns :created only when a row was inserted", ctx do
    save_text!(ctx, "A")
    now = DateTime.utc_now()
    set_times(ctx.target, DateTime.add(now, -31, :second), DateTime.add(now, -31, :second))
    assert {:ok, :created} = Checkpoints.sweep(ctx.target, now)

    save_text!(ctx, "B")
    set_times(ctx.target, DateTime.add(now, -31, :second), DateTime.add(now, -31, :second))
    assert {:ok, :created} = Checkpoints.sweep(ctx.target, now)
    assert [_, _] = checkpoints(ctx.target)

    save_text!(ctx, "B")
    set_times(ctx.target, DateTime.add(now, -31, :second), DateTime.add(now, -31, :second))
    assert {:ok, :none} = Checkpoints.sweep(ctx.target, now)
    assert [_, _] = checkpoints(ctx.target)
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
    assert [%{revision: 1}] = checkpoints(ctx.target)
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

    assert [%{revision: 1}, %{revision: 2}, %{revision: 3} = snapshot] = checkpoints(ctx.target)
    assert PlainText.render(snapshot.json) == "C"
  end

  test "a restore saves the version before it, then creates a new revision", ctx do
    first =
      save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("First")], ctx.gm)

    {:ok, checkpoint} = Checkpoints.create(ctx.target)

    second =
      save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("Second")], ctx.gm,
        revision: first.prep_revision
      )

    assert {:ok, %{saved: true, revision: 3}} =
             Checkpoints.restore(
               ctx.gm,
               args("session", ctx.session.id, :prep, %{checkpoint_id: checkpoint.id})
             )

    saved = Ash.get!(Atlas.Campaigns.Session, ctx.session.id, actor: ctx.gm)
    assert text(saved, :prep) == "First"
    assert saved.prep_revision == 3
    assert [%{revision: 1}, %{revision: 2}] = checkpoints(ctx.target)
    assert second.prep_revision == 2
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

    assert [%{revision: 1}, %{revision: 2}] = checkpoints(ctx.target)
    assert doc(ctx.target).checkpointed_revision == 3

    now = DateTime.utc_now()
    set_times(ctx.target, DateTime.add(now, -31, :second), DateTime.add(now, -31, :second))
    assert {:ok, :none} = Checkpoints.sweep(ctx.target, now)
    assert [%{revision: 1}, %{revision: 2}] = checkpoints(ctx.target)

    save_text!(ctx, "C")
    set_times(ctx.target, DateTime.add(now, -31, :second), DateTime.add(now, -31, :second))
    assert {:ok, :created} = Checkpoints.sweep(ctx.target, now)
    assert [_, _, %{revision: 4}] = checkpoints(ctx.target)
  end

  test "the forbidden text is the one the web app compares with" do
    assert Checkpoints.forbidden_message() ==
             "is not a section that exists and that you may change"
  end

  test "a restore of a missing checkpoint names the missing checkpoint", ctx do
    save_text!(ctx, "A")

    assert {:error, "has no such checkpoint"} =
             Checkpoints.restore(
               ctx.gm,
               args("session", ctx.session.id, :prep, %{checkpoint_id: Ecto.UUID.generate()})
             )

    assert text(Ash.get!(Atlas.Campaigns.Session, ctx.session.id, actor: ctx.gm), :prep) == "A"
  end

  test "a restore with a stale expected revision changes nothing", ctx do
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("First")], ctx.gm)
    {:ok, checkpoint} = Checkpoints.create(ctx.target)
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("Second")], ctx.gm)

    assert {:error, message} =
             Checkpoints.restore(
               ctx.gm,
               args("session", ctx.session.id, :prep, %{
                 checkpoint_id: checkpoint.id,
                 expected_revision: 1
               })
             )

    assert message =~ "changed since you read it"
    saved = Ash.get!(Atlas.Campaigns.Session, ctx.session.id, actor: ctx.gm)
    assert text(saved, :prep) == "Second"
  end

  test "a reader cannot read or restore the history of a section they cannot edit", ctx do
    {player, _character} = join_player(ctx.campaign, ctx.gm)
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("Secret")], ctx.gm)
    {:ok, checkpoint} = Checkpoints.create(ctx.target)

    for result <- [
          Checkpoints.list(player, args("session", ctx.session.id, :prep)),
          Checkpoints.read(
            player,
            args("session", ctx.session.id, :prep, %{checkpoint_id: checkpoint.id})
          ),
          Checkpoints.restore(
            player,
            args("session", ctx.session.id, :prep, %{checkpoint_id: checkpoint.id})
          )
        ] do
      assert {:error, Checkpoints.forbidden_message()} == result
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
