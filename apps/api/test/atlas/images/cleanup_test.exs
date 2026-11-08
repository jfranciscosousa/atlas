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

  defp image(gm, old? \\ true) do
    key = "images/#{Ecto.UUID.generate()}.webp"
    :ok = Atlas.Storage.put(key, "webp", "image/webp")

    image =
      Ash.create!(Image, %{storage_key: key, byte_size: 4, width: 1, height: 1}, actor: gm)

    if old? do
      Repo.query!("UPDATE images SET inserted_at = now() - interval '2 days' WHERE id = $1", [
        Ecto.UUID.dump!(image.id)
      ])
    end

    on_exit(fn -> Atlas.Storage.delete(key) end)
    image
  end

  defp block(image) do
    %{
      "id" => "image",
      "type" => "image",
      "props" => %{"url" => "atlas-image:#{image.id}"},
      "children" => []
    }
  end

  defp stored?(image),
    do: Ash.get(Image, image.id, authorize?: false, not_found_error?: false) != {:ok, nil}

  defp file?(image) do
    url = Atlas.Storage.signed_url(image.storage_key)
    token = String.replace_prefix(url, "/api/images/", "")
    match?({:ok, _}, Atlas.Storage.LocalDisk.read_signed(token))
  end

  test "deletes removed images from storage and the database; repeated runs succeed", ctx do
    image = image(ctx.gm)
    save_section!(Atlas.Content.Note, ctx.note.id, :body, [block(image)], ctx.gm)
    save_section!(Atlas.Content.Note, ctx.note.id, :body, [], ctx.gm)

    assert :ok = Cleanup.perform(%Oban.Job{})
    refute stored?(image)
    refute file?(image)
    assert :ok = Cleanup.perform(%Oban.Job{})

    assert {:error, _} =
             save_section(Atlas.Content.Note, ctx.note.id, :body, [block(image)], ctx.gm)
  end

  test "keeps recent uploads and images referenced by nested blocks in archived notes", ctx do
    recent = image(ctx.gm, false)
    referenced = image(ctx.gm)
    blocks = [Map.put(paragraph("Parent"), "children", [block(referenced)])]
    save_section!(Atlas.Content.Note, ctx.note.id, :body, blocks, ctx.gm)
    ctx.note |> Ash.Changeset.for_update(:archive, %{}, actor: ctx.gm) |> Ash.update!()

    assert :ok = Cleanup.perform(%Oban.Job{})

    for image <- [recent, referenced] do
      assert stored?(image)
      assert file?(image)
    end
  end

  test "keeps shared images until the last reference is removed, including GM-only prep", ctx do
    image = image(ctx.gm)
    save_section!(Atlas.Content.Note, ctx.note.id, :body, [block(image)], ctx.gm)
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [block(image)], ctx.gm)
    save_section!(Atlas.Content.Note, ctx.note.id, :body, [], ctx.gm)
    assert :ok = Cleanup.perform(%Oban.Job{})
    assert stored?(image)
    assert file?(image)

    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [], ctx.gm)
    assert :ok = Cleanup.perform(%Oban.Job{})
    refute stored?(image)
    refute file?(image)
  end

  test "keeps an image that only a checkpoint still holds", ctx do
    image = image(ctx.gm)
    save_section!(Atlas.Content.Note, ctx.note.id, :body, [block(image)], ctx.gm)

    target = elem(Collab.parse("note:#{ctx.note.id}:body"), 1)
    assert {:ok, _checkpoint} = Checkpoints.create(target)

    save_section!(Atlas.Content.Note, ctx.note.id, :body, [], ctx.gm)
    assert :ok = Cleanup.perform(%Oban.Job{})
    assert stored?(image)
    assert file?(image)

    Repo.query!("DELETE FROM rich_text_checkpoints WHERE record_id = $1", [
      Ecto.UUID.dump!(ctx.note.id)
    ])

    assert :ok = Cleanup.perform(%Oban.Job{})
    refute stored?(image)
    refute file?(image)
  end

  test "one run sorts many images: checkpoint images stay, the rest go", ctx do
    nested = image(ctx.gm)
    top = image(ctx.gm)
    unused = for _ <- 1..5, do: image(ctx.gm)

    wrapper = %{
      "id" => "wrapper",
      "type" => "paragraph",
      "props" => %{},
      "children" => [block(nested)]
    }

    save_section!(Atlas.Content.Note, ctx.note.id, :body, [wrapper, block(top)], ctx.gm)

    target = elem(Collab.parse("note:#{ctx.note.id}:body"), 1)
    assert {:ok, _checkpoint} = Checkpoints.create(target)
    save_section!(Atlas.Content.Note, ctx.note.id, :body, [], ctx.gm)

    assert :ok = Cleanup.perform(%Oban.Job{})

    assert stored?(nested)
    assert stored?(top)
    for image <- unused, do: refute(stored?(image))
  end

  test "one run keeps images held by live sections of several resources and deletes the rest",
       ctx do
    in_note = image(ctx.gm)
    in_log = image(ctx.gm)
    in_prep = image(ctx.gm)
    unused = for _ <- 1..3, do: image(ctx.gm)

    nested = [Map.put(paragraph("Parent"), "children", [block(in_note)])]
    save_section!(Atlas.Content.Note, ctx.note.id, :body, nested, ctx.gm)
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :log, [block(in_log)], ctx.gm)
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [block(in_prep)], ctx.gm)

    assert :ok = Cleanup.perform(%Oban.Job{})

    for image <- [in_note, in_log, in_prep] do
      assert stored?(image)
      assert file?(image)
    end

    for image <- unused do
      refute stored?(image)
      refute file?(image)
    end
  end

  test "missing objects do not prevent metadata cleanup", ctx do
    image = image(ctx.gm)
    assert :ok = Atlas.Storage.delete(image.storage_key)
    assert :ok = Cleanup.perform(%Oban.Job{})
    refute stored?(image)
  end

  test "storage failures keep metadata for a retry", ctx do
    image = image(ctx.gm)
    root = Application.fetch_env!(:atlas, Atlas.Storage) |> Keyword.fetch!(:root)
    path = Path.join(root, image.storage_key)
    File.rm!(path)
    File.mkdir!(path)
    on_exit(fn -> File.rmdir(path) end)

    assert {:error, :eperm} = Cleanup.perform(%Oban.Job{})
    assert stored?(image)
    File.rmdir!(path)
    assert :ok = Cleanup.perform(%Oban.Job{})
    refute stored?(image)
  end

  test "cron runs at midnight UTC" do
    config = Application.fetch_env!(:atlas, Oban)
    assert config[:cron][:timezone] == "Etc/UTC"
    assert {"0 0 * * *", Cleanup} in config[:cron][:crontab]
  end
end
