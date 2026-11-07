defmodule Atlas.Mcp.ReadCheckpoint do
  @moduledoc """
  Reads the blocks of one saved version of a rich-text section. It implements
  `read_checkpoint`. Only an actor who may write the section may read its history.
  """
  use Ash.Resource.Actions.Implementation

  alias Atlas.RichText.Checkpoints

  @impl true
  def run(input, _opts, %{actor: actor}) do
    case Checkpoints.read(actor, input.arguments) do
      {:ok, result} -> {:ok, result}
      {:error, message} -> {:error, invalid(message)}
    end
  end

  defp invalid(message),
    do: Ash.Error.Changes.InvalidArgument.exception(field: :id, message: message)
end
