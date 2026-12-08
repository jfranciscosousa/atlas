defmodule Atlas.Images.Cleanup do
  @moduledoc """
  Deletes unreferenced images daily. New uploads have a 24-hour grace period.

  `image_references` lists every image that a rich-text JSON holds. Database triggers keep it
  current, and a foreign key stops the database from deleting a referenced image.
  """
  use Oban.Worker, queue: :maintenance, max_attempts: 5, unique: [period: 3600]

  alias Atlas.Repo

  require Logger

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    started = System.monotonic_time(:millisecond)
    :ok = Atlas.Images.UploadRequests.prune_expired()

    %{rows: rows} =
      Repo.query!("""
      SELECT id FROM images
      WHERE inserted_at < now() - interval '24 hours'
        AND NOT EXISTS (SELECT 1 FROM image_references r WHERE r.image_id = images.id)
      """)

    {result, deleted} =
      Enum.reduce_while(rows, {:ok, 0}, fn [id], {:ok, deleted} ->
        case delete_unused(id) do
          {:ok, :deleted} -> {:cont, {:ok, deleted + 1}}
          {:ok, :kept} -> {:cont, {:ok, deleted}}
          {:error, reason} -> {:halt, {{:error, reason}, deleted}}
        end
      end)

    Logger.info(
      "Image cleanup: #{length(rows)} candidates, #{deleted} deleted, " <>
        "#{System.monotonic_time(:millisecond) - started} ms"
    )

    result
  end

  defp delete_unused(id) do
    Repo.transaction(fn ->
      # A save that adds a reference takes a key-share lock on the image, so it waits for this
      # lock. The recheck below then sees every committed reference.
      case Repo.query!("SELECT storage_key FROM images WHERE id = $1 FOR UPDATE", [id]).rows do
        [] ->
          :kept

        [[key]] ->
          unused? =
            Repo.query!(
              """
              SELECT 1 FROM images
              WHERE id = $1
                AND NOT EXISTS (SELECT 1 FROM image_references r WHERE r.image_id = images.id)
              """,
              [id]
            ).num_rows == 1

          if unused? do
            # Keep metadata on storage failure so Oban can retry. Delete is idempotent.
            case Atlas.Storage.delete(key) do
              :ok ->
                Repo.query!("DELETE FROM images WHERE id = $1", [id])
                :deleted

              {:error, reason} ->
                Repo.rollback(reason)
            end
          else
            :kept
          end
      end
    end)
  end
end
