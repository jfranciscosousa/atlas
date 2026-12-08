defmodule Atlas.Images.Image.GetUpload do
  use Ash.Resource.Actions.Implementation

  alias Atlas.Images.Image.UploadFromUrl
  alias Atlas.Images.UploadRequests

  @impl true
  def run(%{arguments: args, context: context}, _opts, %{actor: actor}) do
    case UploadRequests.status(actor, context[:mcp_grant_id], args.upload_id) do
      {:ok, result} -> {:ok, result}
      {:error, :not_found} -> {:error, UploadFromUrl.error(:upload_id, "was not found")}
    end
  end
end
