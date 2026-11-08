defmodule Atlas.Images.Cleanup do
  @moduledoc "Deletes unreferenced images daily. New uploads have a 24-hour grace period."
  use Oban.Worker, queue: :default, max_attempts: 5

  alias Atlas.Repo
  alias Atlas.RichText

  # A checkpoint made while the run is open may not show in the first query. The recheck covers
  # this window. The margin is larger than any save transaction.
  @recheck_margin "1 hour"

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    live = live_references_sql()

    %{rows: [[cutoff]]} =
      Repo.query!("SELECT (clock_timestamp() AT TIME ZONE 'utc') - interval '#{@recheck_margin}'")

    # One scan of the checkpoints and of the live sections finds every image they hold. A
    # per-image scan would read each table once for each image.
    %{rows: rows} =
      Repo.query!("""
      WITH checkpoint_images AS MATERIALIZED (
        #{image_refs_sql("rich_text_checkpoints", "json")}
      ),
      live_images AS MATERIALIZED (
        #{live_image_refs_sql()}
      )
      SELECT id FROM images
      WHERE inserted_at < now() - interval '24 hours'
        AND NOT EXISTS (
          SELECT 1 FROM live_images WHERE ref = 'atlas-image:' || images.id::text
        )
        AND NOT EXISTS (
          SELECT 1 FROM checkpoint_images WHERE ref = 'atlas-image:' || images.id::text
        )
      """)

    Enum.reduce_while(rows, :ok, fn [id], :ok ->
      case delete_unused(id, live, cutoff) do
        {:ok, _} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp delete_unused(id, live, cutoff) do
    Repo.transaction(fn ->
      # Saves hold a shared lock on referenced images until their JSON commits.
      case Repo.query!("SELECT storage_key FROM images WHERE id = $1 FOR UPDATE", [id]).rows do
        [] ->
          :ok

        [[key]] ->
          unused? =
            Repo.query!(
              """
              SELECT id FROM images
              WHERE id = $1
                AND NOT EXISTS (#{live})
                AND NOT EXISTS (#{recent_checkpoints_sql()})
              """,
              [id, cutoff]
            ).num_rows == 1

          if unused? do
            # Keep metadata on storage failure so Oban can retry. Delete is idempotent.
            case Atlas.Storage.delete(key) do
              :ok -> Repo.query!("DELETE FROM images WHERE id = $1", [id])
              {:error, reason} -> Repo.rollback(reason)
            end
          end
      end
    end)
  end

  defp image_refs_sql(table, column) do
    """
    SELECT DISTINCT url #>> '{}' AS ref
    FROM #{table}
    CROSS JOIN LATERAL jsonb_path_query(#{column}, '$.** ? (@.type == "image").props.url') AS url
    """
  end

  defp live_image_refs_sql do
    live_sections()
    |> Enum.map(fn {table, column} -> image_refs_sql(table, column) end)
    |> Enum.join(" UNION ALL ")
  end

  # Per-image check. The recheck runs under the row lock, so it must stay exact for one image.
  defp live_references_sql do
    live_sections()
    |> Enum.map(fn {table, column} ->
      """
      SELECT 1 FROM #{table}
      WHERE jsonb_path_exists(#{column},
        '$.** ? (@.type == "image" && @.props.url == $ref)',
        jsonb_build_object('ref', 'atlas-image:' || images.id::text))
      """
    end)
    |> Enum.join(" UNION ALL ")
  end

  defp live_sections do
    Application.fetch_env!(:atlas, :ash_domains)
    |> Enum.flat_map(&Ash.Domain.Info.resources/1)
    |> Enum.flat_map(fn resource ->
      Enum.map(RichText.sections(resource), fn section ->
        {quote_identifier(AshPostgres.DataLayer.Info.table(resource)),
         quote_identifier(RichText.json_attribute(section))}
      end)
    end)
  end

  # Only checkpoints newer than the cutoff: the date test runs before the JSON test.
  defp recent_checkpoints_sql do
    """
    SELECT 1 FROM rich_text_checkpoints
    WHERE inserted_at >= $2
      AND jsonb_path_exists(json,
        '$.** ? (@.type == "image" && @.props.url == $ref)',
        jsonb_build_object('ref', 'atlas-image:' || images.id::text))
    """
  end

  defp quote_identifier(value), do: "\"" <> String.replace(to_string(value), "\"", "\"\"") <> "\""
end
