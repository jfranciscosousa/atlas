defmodule Atlas.Documents.CheckpointPruneTest do
  use Atlas.DataCase, async: true

  import Atlas.Fixtures

  alias Atlas.Documents.CheckpointPrune
  alias Atlas.Images.Image
  alias Atlas.RichText.{Checkpoints, Collab, PlainText}

  setup do
    gm = user()
    campaign = campaign(gm)
    session = Ash.create!(Atlas.Campaigns.Session, %{campaign_id: campaign.id}, actor: gm)
    target = elem(Collab.parse("session:#{session.id}:prep"), 1)
    {:ok, _} = Collab.open(target, gm)

    %{gm: gm, session: session, target: target}
  end

  defp checkpoint!(ctx, text) do
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph(text)], ctx.gm)
    {:ok, checkpoint} = Checkpoints.create(ctx.target)
    checkpoint
  end

  # The history interface does not let editors backdate a checkpoint.
  defp age!(checkpoint, days) do
    Repo.query!(
      "UPDATE rich_text_checkpoints SET inserted_at = now() - make_interval(days => $1) WHERE id = $2",
      [days, Ecto.UUID.dump!(checkpoint.id)]
    )
  end

  defp history_ids(ctx, section \\ :prep) do
    {:ok, %{checkpoints: history}} = Checkpoints.list(ctx.gm, args(ctx, %{section: section}))
    Enum.map(history, & &1.id)
  end

  defp args(ctx, extra),
    do: Map.merge(%{kind: "session", id: ctx.session.id, section: :prep}, extra)

  defp image_url(ctx, image) do
    Image
    |> Ash.ActionInput.for_action(:signed_url, %{id: image.id}, actor: ctx.gm)
    |> Ash.run_action()
  end

  test "deletes checkpoints older than 30 days and keeps newer ones", ctx do
    old = checkpoint!(ctx, "Old")
    recent = checkpoint!(ctx, "Recent")
    fresh = checkpoint!(ctx, "Fresh")
    age!(old, 31)
    age!(recent, 29)

    assert :ok = CheckpointPrune.perform(%Oban.Job{})

    assert history_ids(ctx) == [fresh.id, recent.id]
  end

  test "repeated runs are idempotent", ctx do
    oldest = checkpoint!(ctx, "Oldest")
    newest_old = checkpoint!(ctx, "Newest old")
    fresh = checkpoint!(ctx, "Fresh")
    age!(oldest, 40)
    age!(newest_old, 31)

    assert :ok = CheckpointPrune.perform(%Oban.Job{})
    assert :ok = CheckpointPrune.perform(%Oban.Job{})

    assert history_ids(ctx) == [fresh.id]
  end

  test "a section whose only checkpoint is old keeps it", ctx do
    only = checkpoint!(ctx, "Only")
    age!(only, 31)

    assert :ok = CheckpointPrune.perform(%Oban.Job{})
    assert :ok = CheckpointPrune.perform(%Oban.Job{})

    assert history_ids(ctx) == [only.id]
  end

  test "a section with only old checkpoints keeps the one with the highest revision", ctx do
    first = checkpoint!(ctx, "First")
    second = checkpoint!(ctx, "Second")
    third = checkpoint!(ctx, "Third")
    age!(first, 50)
    age!(second, 40)
    age!(third, 31)

    assert :ok = CheckpointPrune.perform(%Oban.Job{})

    assert history_ids(ctx) == [third.id]
  end

  test "each section keeps its own newest old checkpoint", ctx do
    other = elem(Collab.parse("session:#{ctx.session.id}:log"), 1)
    {:ok, _} = Collab.open(other, ctx.gm)

    prep_old = checkpoint!(ctx, "Prep old")
    prep_newest = checkpoint!(ctx, "Prep newest")

    save_section!(Atlas.Campaigns.Session, ctx.session.id, :log, [paragraph("Log old")], ctx.gm)
    {:ok, log_old} = Checkpoints.create(other)

    save_section!(
      Atlas.Campaigns.Session,
      ctx.session.id,
      :log,
      [paragraph("Log newest")],
      ctx.gm
    )

    {:ok, log_newest} = Checkpoints.create(other)

    for checkpoint <- [prep_old, prep_newest, log_old, log_newest], do: age!(checkpoint, 35)

    assert :ok = CheckpointPrune.perform(%Oban.Job{})

    assert history_ids(ctx) == [prep_newest.id]
    assert history_ids(ctx, :log) == [log_newest.id]
  end

  test "a kept newest old checkpoint can still be read and restored", ctx do
    old = checkpoint!(ctx, "Old text")
    age!(old, 45)
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("Current")], ctx.gm)
    before = Ash.get!(Atlas.Campaigns.Session, ctx.session.id, actor: ctx.gm)

    assert :ok = CheckpointPrune.perform(%Oban.Job{})

    assert {:ok, %{blocks: [%{"content" => [%{"text" => "Old text"}]}]}} =
             Checkpoints.read(ctx.gm, args(ctx, %{checkpoint_id: old.id}))

    assert {:ok, %{saved: true, revision: revision}} =
             Checkpoints.restore(ctx.gm, args(ctx, %{checkpoint_id: old.id}))

    assert revision > before.prep_revision

    saved = Ash.get!(Atlas.Campaigns.Session, ctx.session.id, actor: ctx.gm)
    assert PlainText.render(saved.prep_json) == "Old text"
  end

  test "a pruned checkpoint cannot be read or restored", ctx do
    old = checkpoint!(ctx, "Old")
    _newer = checkpoint!(ctx, "Newer")
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("Current")], ctx.gm)
    age!(old, 31)
    assert :ok = CheckpointPrune.perform(%Oban.Job{})

    assert {:error, _} =
             Checkpoints.read(ctx.gm, args(ctx, %{checkpoint_id: old.id}))

    assert {:error, _} =
             Checkpoints.restore(ctx.gm, args(ctx, %{checkpoint_id: old.id}))

    saved = Ash.get!(Atlas.Campaigns.Session, ctx.session.id, actor: ctx.gm)
    assert PlainText.render(saved.prep_json) == "Current"
  end

  test "image cleanup removes an image that only a pruned checkpoint held", ctx do
    pruned_image = uploaded_image(ctx.gm)
    kept_image = uploaded_image(ctx.gm)

    save_section!(
      Atlas.Campaigns.Session,
      ctx.session.id,
      :prep,
      [image_block(pruned_image)],
      ctx.gm
    )

    {:ok, old} = Checkpoints.create(ctx.target)

    save_section!(
      Atlas.Campaigns.Session,
      ctx.session.id,
      :prep,
      [image_block(kept_image)],
      ctx.gm
    )

    {:ok, kept} = Checkpoints.create(ctx.target)
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [], ctx.gm)

    age!(old, 31)
    age!(kept, 31)
    assert :ok = CheckpointPrune.perform(%Oban.Job{})
    assert :ok = Atlas.Images.Cleanup.perform(%Oban.Job{})

    assert history_ids(ctx) == [kept.id]
    assert {:error, _} = image_url(ctx, pruned_image)
    assert {:ok, _url} = image_url(ctx, kept_image)
  end

  test "the prune runs before the image cleanup" do
    config = Application.fetch_env!(:atlas, Oban)
    crontab = config[:cron][:crontab]

    prune = Enum.find_index(crontab, &match?({_, CheckpointPrune}, &1))
    cleanup = Enum.find_index(crontab, &match?({_, Atlas.Images.Cleanup}, &1))

    assert prune < cleanup
  end
end
