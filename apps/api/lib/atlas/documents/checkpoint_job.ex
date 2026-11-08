defmodule Atlas.Documents.CheckpointJob do
  @moduledoc """
  Wakes one rich-text section to save a checkpoint when one is due. The job reschedules itself
  while people keep editing.
  """
  use Oban.Worker, queue: :default, max_attempts: 5

  alias Atlas.RichText.{Checkpoints, Collab}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"kind" => kind, "id" => id, "section" => section}}) do
    case Collab.parse("#{kind}:#{id}:#{section}") do
      {:ok, target} ->
        case Checkpoints.sweep(target) do
          {:ok, {:wait, seconds}} -> Checkpoints.schedule(target, seconds)
          _ -> :ok
        end

      :error ->
        :ok
    end
  end
end
