defmodule Atlas.Images.ImageReferencesTest do
  use Atlas.DataCase, async: true

  import Atlas.Fixtures

  alias Atlas.Documents.CheckpointPrune
  alias Atlas.Images.{Cleanup, ReferenceAudit}
  alias Atlas.RichText
  alias Atlas.RichText.{Checkpoints, Collab}

  setup do
    gm = user()
    campaign = campaign(gm)

    note =
      Ash.create!(Atlas.Content.Note, %{campaign_id: campaign.id, title: "Images"}, actor: gm)

    session = Ash.create!(Atlas.Campaigns.Session, %{campaign_id: campaign.id}, actor: gm)

    %{gm: gm, campaign: campaign, note: note, session: session}
  end

  # The sections that the application declares, found without `ReferenceAudit`.
  defp declared_columns do
    live =
      for domain <- Application.fetch_env!(:atlas, :ash_domains),
          resource <- Ash.Domain.Info.resources(domain),
          section <- RichText.sections(resource) do
        {AshPostgres.DataLayer.Info.table(resource),
         Atom.to_string(RichText.json_attribute(section))}
      end

    live ++ [{"rich_text_checkpoints", "json"}]
  end

  defp trigger_definitions(table) do
    Repo.query!(
      """
      SELECT pg_get_triggerdef(oid) FROM pg_trigger
      WHERE tgrelid = $1::text::regclass AND NOT tgisinternal
      """,
      [table]
    ).rows
    |> List.flatten()
  end

  defp references(owner_id) do
    Repo.query!(
      """
      SELECT image_id::text, owner_table, owner_column FROM image_references
      WHERE owner_id = $1 ORDER BY 1, 2, 3
      """,
      [Ecto.UUID.dump!(owner_id)]
    ).rows
    |> Enum.map(&List.to_tuple/1)
  end

  defp reference_count(image) do
    Repo.query!("SELECT count(*) FROM image_references WHERE image_id = $1", [
      Ecto.UUID.dump!(image.id)
    ]).rows
    |> hd()
    |> hd()
  end

  defp stored?(image),
    do:
      Ash.get(Atlas.Images.Image, image.id, authorize?: false, not_found_error?: false) !=
        {:ok, nil}

  defp write_json!(table, column, id, json) do
    Repo.query!("UPDATE #{table} SET #{column} = $1 WHERE id = $2", [json, Ecto.UUID.dump!(id)])
  end

  test "every rich-text column has insert, update and delete triggers" do
    columns = declared_columns()
    assert length(columns) == 12
    assert Enum.sort(columns) == ReferenceAudit.sections()

    for {table, column} <- columns do
      definitions = trigger_definitions(table)
      call = "EXECUTE FUNCTION atlas_sync_image_references('#{column}')"

      for event <- ["AFTER INSERT ON", ~s(AFTER UPDATE OF "?#{column}"? ON), "AFTER DELETE ON"] do
        assert Enum.any?(definitions, &(&1 =~ Regex.compile!(event) and &1 =~ call)),
               "#{table}.#{column} has no trigger for #{event}"
      end
    end
  end

  test "a save adds a reference and replacing the image moves it", ctx do
    first = uploaded_image(ctx.gm)
    second = uploaded_image(ctx.gm)

    save_section!(Atlas.Content.Note, ctx.note.id, :body, [image_block(first)], ctx.gm)
    assert references(ctx.note.id) == [{first.id, "notes", "body_json"}]

    save_section!(Atlas.Content.Note, ctx.note.id, :body, [image_block(second)], ctx.gm)
    assert references(ctx.note.id) == [{second.id, "notes", "body_json"}]

    save_section!(Atlas.Content.Note, ctx.note.id, :body, [], ctx.gm)
    assert references(ctx.note.id) == []
  end

  test "a save that keeps the image set does not rewrite its rows", ctx do
    image = uploaded_image(ctx.gm)
    save_section!(Atlas.Content.Note, ctx.note.id, :body, [image_block(image)], ctx.gm)

    xmin = fn ->
      Repo.query!("SELECT xmin::text FROM image_references WHERE image_id = $1", [
        Ecto.UUID.dump!(image.id)
      ]).rows
    end

    before = xmin.()

    save_section!(
      Atlas.Content.Note,
      ctx.note.id,
      :body,
      [paragraph("Typing"), image_block(image)],
      ctx.gm
    )

    assert xmin.() == before
  end

  test "images in nested blocks are found", ctx do
    nested = uploaded_image(ctx.gm)
    deeper = uploaded_image(ctx.gm)

    inner = Map.put(paragraph("Inner", "inner"), "children", [image_block(deeper, "deep")])
    outer = Map.put(paragraph("Outer", "outer"), "children", [image_block(nested, "nest"), inner])
    save_section!(Atlas.Content.Note, ctx.note.id, :body, [outer], ctx.gm)

    assert references(ctx.note.id) ==
             Enum.sort([
               {nested.id, "notes", "body_json"},
               {deeper.id, "notes", "body_json"}
             ])
  end

  test "an unknown or malformed image URL breaks no write and creates no row", ctx do
    image = uploaded_image(ctx.gm)

    urls = [
      "atlas-image:#{Ecto.UUID.generate()}",
      "atlas-image:not-a-uuid",
      "atlas-image:#{String.upcase(image.id)}",
      "atlas-image:#{image.id} ",
      "https://example.com/#{image.id}",
      "",
      42
    ]

    blocks =
      urls
      |> Enum.with_index()
      |> Enum.map(fn {url, index} ->
        %{"id" => "b#{index}", "type" => "image", "props" => %{"url" => url}, "children" => []}
      end)

    assert %{num_rows: 1} = write_json!("notes", "body_json", ctx.note.id, blocks)
    assert references(ctx.note.id) == []
  end

  test "the save action refuses an image that does not exist and writes no row", ctx do
    ghost = %{id: Ecto.UUID.generate()}

    assert {:error, _} =
             save_section(Atlas.Content.Note, ctx.note.id, :body, [image_block(ghost)], ctx.gm)

    assert references(ctx.note.id) == []
  end

  test "two sections hold an image until both let go", ctx do
    image = uploaded_image(ctx.gm)
    save_section!(Atlas.Content.Note, ctx.note.id, :body, [image_block(image)], ctx.gm)
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [image_block(image)], ctx.gm)
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :log, [image_block(image)], ctx.gm)
    assert reference_count(image) == 3

    save_section!(Atlas.Content.Note, ctx.note.id, :body, [], ctx.gm)
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :log, [], ctx.gm)
    assert reference_count(image) == 1
    assert :ok = Cleanup.perform(%Oban.Job{})
    assert stored?(image)

    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [], ctx.gm)
    assert reference_count(image) == 0
    assert :ok = Cleanup.perform(%Oban.Job{})
    refute stored?(image)
  end

  test "deleting the parent record deletes its rows", ctx do
    image = uploaded_image(ctx.gm)
    save_section!(Atlas.Content.Note, ctx.note.id, :body, [image_block(image)], ctx.gm)
    assert reference_count(image) == 1

    Repo.query!("DELETE FROM notes WHERE id = $1", [Ecto.UUID.dump!(ctx.note.id)])

    assert reference_count(image) == 0
  end

  test "deleting a record deletes the rows of each of its sections", ctx do
    image = uploaded_image(ctx.gm)
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [image_block(image)], ctx.gm)
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :log, [image_block(image)], ctx.gm)
    assert reference_count(image) == 2

    Repo.query!("DELETE FROM sessions WHERE id = $1", [Ecto.UUID.dump!(ctx.session.id)])

    assert reference_count(image) == 0
  end

  test "a checkpoint adds rows and the prune, a raw DELETE, removes them", ctx do
    image = uploaded_image(ctx.gm)
    target = elem(Collab.parse("note:#{ctx.note.id}:body"), 1)

    save_section!(Atlas.Content.Note, ctx.note.id, :body, [image_block(image)], ctx.gm)
    {:ok, old} = Checkpoints.create(target)
    assert references(old.id) == [{image.id, "rich_text_checkpoints", "json"}]

    save_section!(Atlas.Content.Note, ctx.note.id, :body, [], ctx.gm)
    {:ok, _newer} = Checkpoints.create(target)

    Repo.query!(
      "UPDATE rich_text_checkpoints SET inserted_at = now() - interval '31 days' WHERE id = $1",
      [Ecto.UUID.dump!(old.id)]
    )

    assert :ok = CheckpointPrune.perform(%Oban.Job{})
    assert references(old.id) == []
    assert reference_count(image) == 0
  end

  test "restoring a checkpoint that brings an image back keeps the image", ctx do
    image = uploaded_image(ctx.gm)
    target = elem(Collab.parse("session:#{ctx.session.id}:prep"), 1)
    {:ok, _} = Collab.open(target, ctx.gm)

    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [image_block(image)], ctx.gm)
    {:ok, checkpoint} = Checkpoints.create(target)
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :prep, [], ctx.gm)

    live = fn ->
      Repo.query!(
        "SELECT count(*) FROM image_references WHERE owner_table = 'sessions' AND image_id = $1",
        [Ecto.UUID.dump!(image.id)]
      ).rows
    end

    assert live.() == [[0]]

    args = %{kind: "session", id: ctx.session.id, section: :prep, checkpoint_id: checkpoint.id}
    assert {:ok, %{saved: true}} = Checkpoints.restore(ctx.gm, args)
    assert live.() == [[1]]

    # Only live text holds the image once the checkpoints are gone.
    Repo.query!("DELETE FROM rich_text_checkpoints WHERE record_id = $1", [
      Ecto.UUID.dump!(ctx.session.id)
    ])

    assert :ok = Cleanup.perform(%Oban.Job{})
    assert stored?(image)
  end

  test "the database refuses to delete an image that a reference points to", ctx do
    image = uploaded_image(ctx.gm)
    save_section!(Atlas.Content.Note, ctx.note.id, :body, [image_block(image)], ctx.gm)

    error =
      assert_raise Postgrex.Error, fn ->
        Repo.transaction(fn ->
          Repo.query!("DELETE FROM images WHERE id = $1", [Ecto.UUID.dump!(image.id)])
        end)
      end

    assert error.postgres.code == :restrict_violation
    assert stored?(image)
  end

  test "the audit finds no difference after normal writes", ctx do
    image = uploaded_image(ctx.gm)
    save_section!(Atlas.Content.Note, ctx.note.id, :body, [image_block(image)], ctx.gm)
    save_section!(Atlas.Campaigns.Session, ctx.session.id, :log, [image_block(image)], ctx.gm)

    assert %{missing: %{count: 0}, stale: %{count: 0}} = ReferenceAudit.run()
  end
end
