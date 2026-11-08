defmodule Atlas.Mcp.ListCheckpoints do
  @moduledoc """
  Lists the saved versions of one rich-text section, newest first. It implements
  `list_checkpoints`. Only an actor who may write the section may read its history.
  """
  use Ash.Resource.Actions.Implementation

  alias Atlas.RichText.Checkpoints

  @impl true
  def run(input, _opts, %{actor: actor}) do
    case Checkpoints.list(actor, input.arguments) do
      {:ok, result} -> {:ok, result}
      {:error, message} -> {:error, invalid(message)}
    end
  end

  defp invalid(message),
    do: Ash.Error.Changes.InvalidArgument.exception(field: :id, message: message)
end
