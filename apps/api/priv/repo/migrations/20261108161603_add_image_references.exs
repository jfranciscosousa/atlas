defmodule Atlas.Repo.Migrations.AddImageReferences do
  @moduledoc """
  Tracks which rich-text JSON holds which image, in `image_references`, with database triggers.

  The table and column names are hard-coded: a migration must not depend on application modules,
  which change over time. `Atlas.Images.ImageReferencesTest` fails when this list differs
  from the real rich-text sections.

  The triggers and the backfill run in one transaction. `CREATE TRIGGER` takes a SHARE ROW
  EXCLUSIVE lock on the table until commit. It waits for open writers and blocks new ones, so no
  write can commit between the backfill and the triggers.
  """

  use Ecto.Migration

  @columns [
    {"campaigns", "description_json"},
    {"campaigns", "progress_rewards_json"},
    {"sessions", "log_json"},
    {"sessions", "prep_json"},
    {"player_logs", "body_json"},
    {"characters", "description_json"},
    {"characters", "secret_notes_json"},
    {"notes", "body_json"},
    {"skills", "body_json"},
    {"entries", "description_json"},
    {"entries", "secret_notes_json"},
    {"rich_text_checkpoints", "json"}
  ]

  def up do
    create table(:image_references, primary_key: false) do
      add :image_id, references(:images, type: :uuid, on_delete: :restrict, on_update: :nothing),
        null: false,
        primary_key: true

      add :owner_table, :text, null: false, primary_key: true
      add :owner_id, :uuid, null: false, primary_key: true
      add :owner_column, :text, null: false, primary_key: true
    end

    create index(:image_references, [:owner_table, :owner_id, :owner_column])

    execute("""
    CREATE FUNCTION atlas_image_reference_ids(doc jsonb) RETURNS uuid[]
    LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
      SELECT coalesce(array_agg(DISTINCT m[1]::uuid), '{}'::uuid[])
      FROM jsonb_path_query(doc, '$.** ? (@.type == "image").props.url') AS url
      CROSS JOIN LATERAL regexp_match(
        url #>> '{}',
        '^atlas-image:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$'
      ) AS m
      WHERE m IS NOT NULL
    $$
    """)

    # TG_ARGV[0] names the JSON column. A save must never fail because of a bad URL: unknown
    # images are ignored. The key-share lock makes a concurrent image delete wait, and a
    # deleted image is skipped.
    execute("""
    CREATE FUNCTION atlas_sync_image_references() RETURNS trigger
    LANGUAGE plpgsql AS $$
    DECLARE
      json_column text := TG_ARGV[0];
      wanted uuid[];
    BEGIN
      IF TG_OP = 'DELETE' THEN
        DELETE FROM image_references
        WHERE owner_table = TG_TABLE_NAME AND owner_id = OLD.id AND owner_column = json_column;
        RETURN NULL;
      END IF;

      wanted := atlas_image_reference_ids(to_jsonb(NEW) -> json_column);

      IF cardinality(wanted) > 0 THEN
        PERFORM 1 FROM images WHERE id = ANY(wanted) ORDER BY id FOR KEY SHARE;

        INSERT INTO image_references (image_id, owner_table, owner_id, owner_column)
        SELECT id, TG_TABLE_NAME, NEW.id, json_column FROM images WHERE id = ANY(wanted)
        ON CONFLICT DO NOTHING;
      END IF;

      DELETE FROM image_references
      WHERE owner_table = TG_TABLE_NAME
        AND owner_id = NEW.id
        AND owner_column = json_column
        AND image_id <> ALL(wanted);

      RETURN NULL;
    END
    $$
    """)

    for {table, column} <- @columns do
      execute("""
      CREATE TRIGGER image_references_#{column}_insert
      AFTER INSERT ON #{table}
      FOR EACH ROW EXECUTE FUNCTION atlas_sync_image_references('#{column}')
      """)

      execute("""
      CREATE TRIGGER image_references_#{column}_update
      AFTER UPDATE OF #{column} ON #{table}
      FOR EACH ROW WHEN (OLD.#{column} IS DISTINCT FROM NEW.#{column})
      EXECUTE FUNCTION atlas_sync_image_references('#{column}')
      """)

      execute("""
      CREATE TRIGGER image_references_#{column}_delete
      AFTER DELETE ON #{table}
      FOR EACH ROW EXECUTE FUNCTION atlas_sync_image_references('#{column}')
      """)
    end

    for {table, column} <- @columns do
      execute("""
      INSERT INTO image_references (image_id, owner_table, owner_id, owner_column)
      SELECT i.id, '#{table}', t.id, '#{column}'
      FROM #{table} t
      CROSS JOIN LATERAL unnest(atlas_image_reference_ids(t.#{column})) AS ref(id)
      JOIN images i ON i.id = ref.id
      ON CONFLICT DO NOTHING
      """)
    end
  end

  def down do
    for {table, column} <- @columns, event <- ["insert", "update", "delete"] do
      execute("DROP TRIGGER IF EXISTS image_references_#{column}_#{event} ON #{table}")
    end

    execute("DROP FUNCTION atlas_sync_image_references()")
    execute("DROP FUNCTION atlas_image_reference_ids(jsonb)")

    drop table(:image_references)
  end
end
