defmodule Atlas.Images.Image.BeginUpload do
  use Ash.Resource.Actions.Implementation

  alias Atlas.Images.Image.UploadFromUrl
  alias Atlas.Images.UploadRequests
  alias Atlas.Mcp.EditBlocks

  @impl true
  def run(%{arguments: args, context: context}, _opts, %{actor: actor}) do
    with {:ok, target} <- EditBlocks.target_of(args),
         {:ok, upload} <-
           UploadRequests.start(actor, context[:mcp_grant_id], target, args.request_id) do
      {:ok, UploadRequests.instructions(upload)}
    else
      {:error, :conflict} ->
        {:error, UploadFromUrl.error(:request_id, "was already used for a different section")}

      {:error, :expired} ->
        {:error, UploadFromUrl.error(:request_id, "expired; use a new request ID")}

      {:error, _} ->
        {:error, UploadFromUrl.error(:section, "is not a section you may write")}
    end
  end
end
