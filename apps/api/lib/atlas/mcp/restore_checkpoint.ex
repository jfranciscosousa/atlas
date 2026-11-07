defmodule Atlas.Mcp.RestoreCheckpoint do
  @moduledoc """
  Restores one saved version of a rich-text section as a new revision. It implements
  `restore_checkpoint`. The version before the restore is saved as a checkpoint first, so a
  restore never loses text. Only an actor who may write the section may restore it.
  """
  use Ash.Resource.Actions.Implementation

  alias Atlas.RichText.Checkpoints

  @impl true
  def run(input, _opts, %{actor: actor}) do
    case Checkpoints.restore(actor, input.arguments) do
      {:ok, result} -> {:ok, result}
      {:error, message} -> {:error, invalid(message)}
    end
  end

  defp invalid(message),
    do: Ash.Error.Changes.InvalidArgument.exception(field: :id, message: message)
end
