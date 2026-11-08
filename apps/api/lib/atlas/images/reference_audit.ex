defmodule Atlas.Images.ReferenceAudit do
  @moduledoc """
  Weekly check of `image_references` against the rich-text JSON. It deletes nothing.

  One statement scans every rich-text column and compares the images it finds with the table, so
  both sides come from one snapshot. The scan does not use the trigger function: it is an
  independent check of it.

  - A missing row is a reference in the JSON that the table lacks. The nightly cleanup could
    delete that image. This is the dangerous case.
  - A stale row is a row in the table that no JSON holds. It only keeps an image longer.
  """
  use Oban.Worker, queue: :maintenance, max_attempts: 1, unique: [period: 3600]

  alias Atlas.Repo
  alias Atlas.RichText

  require Logger

  @examples 10

  @doc "The `{table, column}` pairs that hold rich-text JSON: every live section and the checkpoints."
  def sections do
    live =
      Application.fetch_env!(:atlas, :ash_domains)
      |> Enum.flat_map(&Ash.Domain.Info.resources/1)
      |> Enum.flat_map(fn resource ->
        Enum.map(RichText.sections(resource), fn section ->
          {AshPostgres.DataLayer.Info.table(resource),
           to_string(RichText.json_attribute(section))}
        end)
      end)

    Enum.sort(live ++ [{"rich_text_checkpoints", "json"}])
  end

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    %{missing: missing, stale: stale} = run()

    if missing.count > 0 do
      Logger.error(
        "Image reference audit: #{missing.count} references in the JSON are missing from " <>
          "image_references. Examples: #{inspect(missing.examples)}"
      )
    end

    if stale.count > 0 do
      Logger.warning(
        "Image reference audit: #{stale.count} stale rows in image_references. " <>
          "Examples: #{inspect(stale.examples)}"
      )
    end

    :ok
  end

  @doc """
  Recomputes the references and compares them with the table. Returns
  `%{missing: %{count: n, examples: [...]}, stale: %{count: n, examples: [...]}}`. An example is
  a map with `image_id`, `owner_table`, `owner_id` and `owner_column`.
  """
  def run do
    %{rows: [[missing_count, missing_examples, stale_count, stale_examples]]} =
      Repo.query!(
        """
        WITH found AS MATERIALIZED (
          #{Enum.map_join(sections(), " UNION ALL ", &scan_sql/1)}
        ),
        actual AS (
          SELECT DISTINCT i.id AS image_id, f.owner_table, f.owner_id, f.owner_column
          FROM found f
          JOIN images i ON 'atlas-image:' || i.id::text = f.ref
        ),
        missing AS (
          SELECT a.* FROM actual a
          WHERE NOT EXISTS (
            SELECT 1 FROM image_references r
            WHERE r.image_id = a.image_id AND r.owner_table = a.owner_table
              AND r.owner_id = a.owner_id AND r.owner_column = a.owner_column
          )
        ),
        stale AS (
          SELECT r.* FROM image_references r
          WHERE NOT EXISTS (
            SELECT 1 FROM actual a
            WHERE r.image_id = a.image_id AND r.owner_table = a.owner_table
              AND r.owner_id = a.owner_id AND r.owner_column = a.owner_column
          )
        )
        SELECT
          (SELECT count(*) FROM missing),
          (SELECT coalesce(jsonb_agg(to_jsonb(m)), '[]'::jsonb)
             FROM (SELECT * FROM missing LIMIT #{@examples}) m),
          (SELECT count(*) FROM stale),
          (SELECT coalesce(jsonb_agg(to_jsonb(s)), '[]'::jsonb)
             FROM (SELECT * FROM stale LIMIT #{@examples}) s)
        """,
        [],
        timeout: :timer.minutes(10)
      )

    %{
      missing: %{count: missing_count, examples: missing_examples},
      stale: %{count: stale_count, examples: stale_examples}
    }
  end

  defp scan_sql({table, column}) do
    """
    SELECT #{literal(table)} AS owner_table, t.id AS owner_id,
           #{literal(column)} AS owner_column, url #>> '{}' AS ref
    FROM #{identifier(table)} t
    CROSS JOIN LATERAL jsonb_path_query(
      t.#{identifier(column)}, '$.** ? (@.type == "image").props.url'
    ) AS url
    """
  end

  defp identifier(value), do: "\"" <> String.replace(value, "\"", "\"\"") <> "\""
  defp literal(value), do: "'" <> String.replace(value, "'", "''") <> "'"
end
