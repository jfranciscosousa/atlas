defmodule Atlas.Documents.CheckpointPruneTest do
  use Atlas.DataCase, async: true

  import Atlas.Fixtures

  alias Atlas.Documents.{Checkpoint, CheckpointPrune}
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

  defp age!(checkpoint, days) do
    Repo.query!(
      "UPDATE rich_text_checkpoints SET inserted_at = now() - make_interval(days => $1) WHERE id = $2",
      [days, Ecto.UUID.dump!(checkpoint.id)]
    )
  end

  defp stored?(%Checkpoint{id: id}),
    do: Ash.get(Checkpoint, id, authorize?: false, not_found_error?: false) != {:ok, nil}

  defp args(ctx, extra),
    do: Map.merge(%{kind: "session", id: ctx.session.id, section: :prep}, extra)

  defp image(gm) do
    key = "images/#{Ecto.UUID.generate()}.webp"
    :ok = Atlas.Storage.put(key, "webp", "image/webp")

    image =
      Ash.create!(Image, %{storage_key: key, byte_size: 4, width: 1, height: 1}, actor: gm)

    Repo.query!("UPDATE images SET inserted_at = now() - interval '2 days' WHERE id = $1", [
      Ecto.UUID.dump!(image.id)
    ])

    on_exit(fn -> Atlas.Storage.delete(key) end)
    image
  end

  defp image_block(image) do
    %{
      "id" => "image",
      "type" => "image",
      "props" => %{"url" => "atlas-image:#{image.id}"},
      "children" => []
    }
  end

  defp image_stored?(image),
    do: Ash.get(Image, image.id, authorize?: false, not_found_error?: false) != {:ok, nil}

  test "retention is 30 days" do
    assert CheckpointPrune.retention_days() == 30
  end

  test "deletes checkpoints older than 30 days and keeps newer ones", ctx do
    old = checkpoint!(ctx, "Old")
    recent = checkpoint!(ctx, "Recent")
    fresh = checkpoint!(ctx, "Fresh")
    age!(old, 31)
    age!(recent, 29)

    assert :ok = CheckpointPrune.perform(%Oban.Job{})

    refute stored?(old)
    assert stored?(recent)
    assert stored?(fresh)
  end

  test "repeated runs are idempotent", ctx do
    oldest = checkpoint!(ctx, "Oldest")
    newest_old = checkpoint!(ctx, "Newest old")
    fresh = checkpoint!(ctx, "Fresh")
    age!(oldest, 40)
    age!(newest_old, 31)

    assert :ok = CheckpointPrune.perform(%Oban.Job{})
    assert :ok = CheckpointPrune.perform(%Oban.Job{})

    refute stored?(oldest)
    refute stored?(newest_old)
    assert stored?(fresh)
  end

  test "a section whose only checkpoint is old keeps it", ctx do
    only = checkpoint!(ctx, "Only")
    age!(only, 31)

    assert :ok = CheckpointPrune.perform(%Oban.Job{})
    assert :ok = CheckpointPrune.perform(%Oban.Job{})

    assert stored?(only)
  end

  test "a section with only old checkpoints keeps the one with the highest revision", ctx do
    first = checkpoint!(ctx, "First")
    second = checkpoint!(ctx, "Second")
    third = checkpoint!(ctx, "Third")
    age!(first, 50)
    age!(second, 40)
    age!(third, 31)

    assert :ok = CheckpointPrune.perform(%Oban.Job{})

    refute stored?(first)
    refute stored?(second)
    assert stored?(third)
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

    refute stored?(prep_old)
    assert stored?(prep_newest)
    refute stored?(log_old)
    assert stored?(log_newest)
  end

  test "a kept newest old checkpoint can still be read and restored", ctx do
    old = checkpoint!(ctx, "Old text")
    age!(old, 45)
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [paragraph("Current")], ctx.gm)
    before = Ash.get!(Atlas.Campaigns.Session, ctx.session.id, actor: ctx.gm)

    assert :ok = CheckpointPrune.perform(%Oban.Job{})

    assert {:ok, %{blocks: blocks}} =
             Checkpoints.read(ctx.gm, args(ctx, %{checkpoint_id: old.id}))

    assert inspect(blocks) =~ "Old text"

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

    assert {:error, "has no such checkpoint"} =
             Checkpoints.read(ctx.gm, args(ctx, %{checkpoint_id: old.id}))

    assert {:error, "has no such checkpoint"} =
             Checkpoints.restore(ctx.gm, args(ctx, %{checkpoint_id: old.id}))

    saved = Ash.get!(Atlas.Campaigns.Session, ctx.session.id, actor: ctx.gm)
    assert PlainText.render(saved.prep_json) == "Current"
  end

  test "image cleanup removes an image that only a pruned checkpoint held", ctx do
    pruned_image = image(ctx.gm)
    kept_image = image(ctx.gm)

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

    refute stored?(old)
    assert stored?(kept)
    refute image_stored?(pruned_image)
    assert image_stored?(kept_image)
  end

  test "the prune runs before the image cleanup" do
    config = Application.fetch_env!(:atlas, Oban)
    crontab = config[:cron][:crontab]

    prune = Enum.find_index(crontab, &match?({_, CheckpointPrune}, &1))
    cleanup = Enum.find_index(crontab, &match?({_, Atlas.Images.Cleanup}, &1))

    assert {"30 23 * * *", CheckpointPrune} in crontab
    assert prune < cleanup
    assert config[:cron][:timezone] == "Etc/UTC"
  end
end
