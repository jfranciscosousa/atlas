defmodule Atlas.Images.ReferenceAuditTest do
  use Atlas.DataCase, async: true

  import ExUnit.CaptureLog
  import Atlas.Fixtures

  alias Atlas.Images.ReferenceAudit

  setup do
    gm = user()
    campaign = campaign(gm)

    note =
      Ash.create!(Atlas.Content.Note, %{campaign_id: campaign.id, title: "Images"}, actor: gm)

    image = uploaded_image(gm)
    save_section!(Atlas.Content.Note, note.id, :body, [image_block(image)], gm)

    %{gm: gm, note: note, image: image}
  end

  defp sql!(sql, params), do: Repo.query!(sql, params)

  test "a consistent state is clean", _ctx do
    assert %{missing: %{count: 0, examples: []}, stale: %{count: 0, examples: []}} =
             ReferenceAudit.run()
  end

  test "a missing row is reported with an example", ctx do
    sql!("DELETE FROM image_references WHERE image_id = $1", [Ecto.UUID.dump!(ctx.image.id)])

    assert %{missing: %{count: 1, examples: [example]}, stale: %{count: 0}} =
             ReferenceAudit.run()

    assert example == %{
             "image_id" => ctx.image.id,
             "owner_table" => "notes",
             "owner_id" => ctx.note.id,
             "owner_column" => "body_json"
           }
  end

  test "a stale row is reported with an example", ctx do
    other = uploaded_image(ctx.gm)

    sql!(
      "INSERT INTO image_references (image_id, owner_table, owner_id, owner_column) VALUES ($1, 'notes', $2, 'body_json')",
      [Ecto.UUID.dump!(other.id), Ecto.UUID.dump!(ctx.note.id)]
    )

    assert %{missing: %{count: 0}, stale: %{count: 1, examples: [example]}} =
             ReferenceAudit.run()

    assert example["image_id"] == other.id
  end

  test "the audit deletes nothing", ctx do
    other = uploaded_image(ctx.gm)

    sql!(
      "INSERT INTO image_references (image_id, owner_table, owner_id, owner_column) VALUES ($1, 'notes', $2, 'body_json')",
      [Ecto.UUID.dump!(other.id), Ecto.UUID.dump!(ctx.note.id)]
    )

    sql!("DELETE FROM image_references WHERE image_id = $1", [Ecto.UUID.dump!(ctx.image.id)])
    before = sql!("SELECT count(*) FROM image_references", []).rows

    ReferenceAudit.run()

    assert sql!("SELECT count(*) FROM image_references", []).rows == before
    assert sql!("SELECT count(*) FROM images", []).rows != [[0]]
  end

  test "the job logs an error for a missing row and a warning for a stale row, and succeeds",
       ctx do
    other = uploaded_image(ctx.gm)

    sql!(
      "INSERT INTO image_references (image_id, owner_table, owner_id, owner_column) VALUES ($1, 'notes', $2, 'body_json')",
      [Ecto.UUID.dump!(other.id), Ecto.UUID.dump!(ctx.note.id)]
    )

    sql!("DELETE FROM image_references WHERE image_id = $1", [Ecto.UUID.dump!(ctx.image.id)])

    log =
      capture_log([level: :warning], fn -> assert :ok = ReferenceAudit.perform(%Oban.Job{}) end)

    assert log =~ "[error]"
    assert log =~ "1 references in the JSON are missing"
    assert log =~ "[warning]"
    assert log =~ "1 stale rows"
  end

  test "the job does not report drift when the state is clean" do
    log =
      capture_log([level: :warning], fn -> assert :ok = ReferenceAudit.perform(%Oban.Job{}) end)

    refute log =~ "Image reference audit:"
  end

  test "the job runs weekly on the maintenance queue" do
    config = Application.fetch_env!(:atlas, Oban)
    assert {"0 3 * * 0", ReferenceAudit} in config[:cron][:crontab]
    assert config[:queues][:maintenance] == 2
    assert ReferenceAudit.new(%{}).changes.queue == "maintenance"
  end
end
