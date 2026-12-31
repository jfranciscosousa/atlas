defmodule Atlas.Images.CleanupTest do
  use Atlas.DataCase, async: true

  import Atlas.Fixtures

  alias Atlas.Images.{Cleanup, Image}
  alias Atlas.RichText.{Checkpoints, Collab}

  setup do
    gm = user()
    campaign = campaign(gm)

    note =
      Ash.create!(Atlas.Content.Note, %{campaign_id: campaign.id, title: "Images"}, actor: gm)

    session = Ash.create!(Atlas.Campaigns.Session, %{campaign_id: campaign.id}, actor: gm)

    %{gm: gm, campaign: campaign, note: note, session: session}
  end

  defp stored?(image, actor) do
    match?(%Image{}, Ash.get!(Image, image.id, actor: actor, not_found_error?: false))
  end

  defp file?(image) do
    url = Atlas.Storage.signed_url(image.storage_key)
    token = String.replace_prefix(url, "/api/images/", "")
    match?({:ok, _}, Atlas.Storage.LocalDisk.read_signed(token))
  end

  test "deletes removed images from storage and the database; repeated runs succeed", ctx do
    image = uploaded_image(ctx.gm)
    save_section!(Atlas.Content.Note, ctx.note.id, :body, [image_block(image)], ctx.gm)
    save_section!(Atlas.Content.Note, ctx.note.id, :body, [], ctx.gm)

    assert :ok = Cleanup.perform(%Oban.Job{})
    refute stored?(image, ctx.gm)
    refute file?(image)
    assert :ok = Cleanup.perform(%Oban.Job{})

    assert {:error, _} =
             save_section(Atlas.Content.Note, ctx.note.id, :body, [image_block(image)], ctx.gm)
  end

  test "keeps recent uploads that no section uses", ctx do
    recent = uploaded_image(ctx.gm, false)

    assert :ok = Cleanup.perform(%Oban.Job{})
    assert stored?(recent, ctx.gm)
    assert file?(recent)
  end

  test "keeps images in nested blocks of archived notes", ctx do
    image = uploaded_image(ctx.gm)
    blocks = [Map.put(paragraph("Parent"), "children", [image_block(image)])]
    save_section!(Atlas.Content.Note, ctx.note.id, :body, blocks, ctx.gm)
    ctx.note |> Ash.Changeset.for_update(:archive, %{}, actor: ctx.gm) |> Ash.update!()

    assert :ok = Cleanup.perform(%Oban.Job{})
    assert stored?(image, ctx.gm)
    assert file?(image)
  end

  test "keeps shared images until the last reference is removed, including GM-only prep", ctx do
    image = uploaded_image(ctx.gm)
    save_section!(Atlas.Content.Note, ctx.note.id, :body, [image_block(image)], ctx.gm)
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [image_block(image)], ctx.gm)
    save_section!(Atlas.Content.Note, ctx.note.id, :body, [], ctx.gm)
    assert :ok = Cleanup.perform(%Oban.Job{})
    assert stored?(image, ctx.gm)
    assert file?(image)

    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [], ctx.gm)
    assert :ok = Cleanup.perform(%Oban.Job{})
    refute stored?(image, ctx.gm)
    refute file?(image)
  end

  test "keeps an image that only a checkpoint still holds", ctx do
    image = uploaded_image(ctx.gm)
    save_section!(Atlas.Content.Note, ctx.note.id, :body, [image_block(image)], ctx.gm)

    target = elem(Collab.parse("note:#{ctx.note.id}:body"), 1)
    assert {:ok, _checkpoint} = Checkpoints.create(target)

    save_section!(Atlas.Content.Note, ctx.note.id, :body, [], ctx.gm)
    assert :ok = Cleanup.perform(%Oban.Job{})
    assert stored?(image, ctx.gm)
    assert file?(image)

    Repo.query!("DELETE FROM rich_text_checkpoints WHERE record_id = $1", [
      Ecto.UUID.dump!(ctx.note.id)
    ])

    assert :ok = Cleanup.perform(%Oban.Job{})
    refute stored?(image, ctx.gm)
    refute file?(image)
  end

  test "one run sorts many images: checkpoint images stay, the rest go", ctx do
    nested = uploaded_image(ctx.gm)
    top = uploaded_image(ctx.gm)
    unused = for _ <- 1..5, do: uploaded_image(ctx.gm)

    wrapper = %{
      "id" => "wrapper",
      "type" => "paragraph",
      "props" => %{},
      "children" => [image_block(nested)]
    }

    save_section!(Atlas.Content.Note, ctx.note.id, :body, [wrapper, image_block(top)], ctx.gm)

    target = elem(Collab.parse("note:#{ctx.note.id}:body"), 1)
    assert {:ok, _checkpoint} = Checkpoints.create(target)
    save_section!(Atlas.Content.Note, ctx.note.id, :body, [], ctx.gm)

    assert :ok = Cleanup.perform(%Oban.Job{})

    assert stored?(nested, ctx.gm)
    assert stored?(top, ctx.gm)
    for image <- unused, do: refute(stored?(image, ctx.gm))
  end

  test "one run keeps images held by live sections of several resources and deletes the rest",
       ctx do
    in_note = uploaded_image(ctx.gm)
    in_log = uploaded_image(ctx.gm)
    in_prep = uploaded_image(ctx.gm)
    unused = for _ <- 1..3, do: uploaded_image(ctx.gm)

    nested = [Map.put(paragraph("Parent"), "children", [image_block(in_note)])]
    save_section!(Atlas.Content.Note, ctx.note.id, :body, nested, ctx.gm)
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :log, [image_block(in_log)], ctx.gm)
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [image_block(in_prep)], ctx.gm)

    assert :ok = Cleanup.perform(%Oban.Job{})

    for image <- [in_note, in_log, in_prep] do
      assert stored?(image, ctx.gm)
      assert file?(image)
    end

    for image <- unused do
      refute stored?(image, ctx.gm)
      refute file?(image)
    end
  end

  test "missing objects do not prevent metadata cleanup", ctx do
    image = uploaded_image(ctx.gm)
    assert :ok = Atlas.Storage.delete(image.storage_key)
    assert :ok = Cleanup.perform(%Oban.Job{})
    refute stored?(image, ctx.gm)
  end

  test "storage failures keep metadata for a retry", ctx do
    image = uploaded_image(ctx.gm)
    root = Application.fetch_env!(:atlas, Atlas.Storage) |> Keyword.fetch!(:root)
    path = Path.join(root, image.storage_key)
    File.rm!(path)
    File.mkdir!(path)
    on_exit(fn -> File.rmdir(path) end)

    assert {:error, :eperm} = Cleanup.perform(%Oban.Job{})
    assert stored?(image, ctx.gm)
    File.rmdir!(path)
    assert :ok = Cleanup.perform(%Oban.Job{})
    refute stored?(image, ctx.gm)
  end

  test "the job is scheduled" do
    crontab = Application.fetch_env!(:atlas, Oban)[:cron][:crontab]
    assert List.keymember?(crontab, Cleanup, 1)
  end

  test "runs on the maintenance queue and is unique for an hour" do
    changes = Cleanup.new(%{}).changes
    assert changes.queue == "maintenance"
    assert Atlas.Documents.CheckpointPrune.new(%{}).changes.queue == "maintenance"

    assert {:ok, first} = Oban.insert(Cleanup.new(%{}))
    assert {:ok, second} = Oban.insert(Cleanup.new(%{}))
    assert second.id == first.id
    assert second.conflict?
  end

  test "logs the candidates, the deleted images and the duration", ctx do
    kept = uploaded_image(ctx.gm)
    save_section!(Atlas.Content.Note, ctx.note.id, :body, [image_block(kept)], ctx.gm)
    for _ <- 1..2, do: uploaded_image(ctx.gm)

    # The test configuration logs warnings and above only.
    Logger.put_module_level(Cleanup, :info)
    on_exit(fn -> Logger.delete_module_level(Cleanup) end)

    log = ExUnit.CaptureLog.capture_log(fn -> assert :ok = Cleanup.perform(%Oban.Job{}) end)

    assert log =~ ~r/Image cleanup: 2 candidates, 2 deleted, \d+ ms/
  end
end
