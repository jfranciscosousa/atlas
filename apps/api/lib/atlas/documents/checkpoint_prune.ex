defmodule Atlas.Documents.CheckpointPrune do
  @moduledoc """
  Deletes rich-text checkpoints that are older than the retention period.

  The newest checkpoint of every section (highest revision for the same kind, record, and
  section) is always kept, however old it is.
  """
  use Oban.Worker, queue: :maintenance, max_attempts: 5

  alias Atlas.Repo

  @retention_days 30

  def retention_days, do: @retention_days

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    Repo.query!(
      """
      DELETE FROM rich_text_checkpoints c
      WHERE c.inserted_at < now() - make_interval(days => $1)
        AND EXISTS (
          SELECT 1 FROM rich_text_checkpoints n
          WHERE n.kind = c.kind
            AND n.record_id = c.record_id
            AND n.section = c.section
            AND n.revision > c.revision
        )
      """,
      [@retention_days]
    )

    :ok
  end
end
