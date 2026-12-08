defmodule Atlas.Images.UploadRequests do
  @moduledoc false
  import Ecto.Query
  require Logger

  alias Atlas.Images.{Image, UploadRequest, Uploads}
  alias Atlas.Mcp.Grant
  alias Atlas.Repo
  alias Atlas.RichText.Collab

  @salt "mcp-image-upload"
  @ttl 600
  @lease 120
  @retention 86_400

  def start(actor, grant_id, target, request_id) do
    with :ok <- can_upload(actor, target),
         true <- live_grant?(actor, grant_id) do
      attrs = %UploadRequest{
        grant_id: grant_id,
        target: reference(target),
        request_id: request_id,
        expires_at: DateTime.add(now(), @ttl)
      }

      with {:ok, _} <-
             Repo.insert(attrs, on_conflict: :nothing, conflict_target: [:grant_id, :request_id]),
           %UploadRequest{target: ref} = upload <-
             Repo.get_by(UploadRequest, grant_id: grant_id, request_id: request_id),
           true <- ref == attrs.target do
        if expired?(upload), do: {:error, :expired}, else: {:ok, upload}
      else
        _ -> {:error, :conflict}
      end
    else
      _ -> {:error, :not_found}
    end
  end

  def status(actor, grant_id, id) do
    with {:ok, upload, _actor} <- authorize(id, actor),
         true <- upload.grant_id == grant_id do
      {:ok, result(upload, actor)}
    else
      _ -> {:error, :not_found}
    end
  end

  def authorize(id, actor) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %UploadRequest{} = upload <- Repo.get(UploadRequest, id),
         {:ok, grant} <- Ash.get(Grant, upload.grant_id, authorize?: false, load: [:user]),
         false <- is_nil(grant.access_token_hash),
         true <- is_nil(actor) or grant.user_id == actor.id,
         {:ok, target} <- Collab.parse(upload.target),
         :ok <- can_upload(grant.user, target) do
      {:ok, upload, grant.user}
    else
      _ -> {:error, :not_found}
    end
  end

  def authorize_token(id, token) do
    with {:ok, ^id} <- Phoenix.Token.verify(AtlasWeb.Endpoint, @salt, token, max_age: @ttl),
         {:ok, upload, actor} <- authorize(id, nil),
         false <- expired?(upload) do
      {:ok, upload, actor}
    else
      _ -> {:error, :not_found}
    end
  end

  def expired?(upload), do: DateTime.compare(upload.expires_at, now()) != :gt

  def instructions(upload) do
    base = AtlasWeb.OAuthMetadataController.base_url()
    url = base <> "/api/image-uploads/#{upload.id}/file"

    %{
      upload_id: upload.id,
      expires_at: upload.expires_at,
      max_bytes: Atlas.Images.Processor.max_bytes(),
      browser_url: base <> "/image-upload/#{upload.id}",
      upload: %{
        method: "POST",
        url: url,
        form_field: "file",
        bearer_token:
          Phoenix.Token.sign(AtlasWeb.Endpoint, @salt, upload.id,
            signed_at: DateTime.to_unix(upload.expires_at) - @ttl
          )
      }
    }
  end

  def upload(%UploadRequest{} = upload, actor, path) do
    cond do
      expired?(upload) -> {:error, :expired}
      upload.image_id -> :ok
      true -> process(upload, actor, path)
    end
  end

  def prune_expired do
    cutoff = DateTime.add(now(), -@retention)
    Repo.delete_all(from u in UploadRequest, where: u.expires_at < ^cutoff)
    :ok
  end

  defp process(upload, actor, path) do
    lease_id = Ecto.UUID.generate()
    now = now()
    leased = from(u in UploadRequest, where: u.id == ^upload.id and u.lease_id == ^lease_id)

    claim =
      from u in UploadRequest,
        where:
          u.id == ^upload.id and is_nil(u.image_id) and u.expires_at > ^now and
            (is_nil(u.lease_expires_at) or u.lease_expires_at <= ^now)

    case Repo.update_all(claim,
           set: [lease_id: lease_id, lease_expires_at: DateTime.add(now, @lease), failure: nil]
         ) do
      {1, _} ->
        store(leased, upload, actor, path)

      _ ->
        if match?(
             %UploadRequest{image_id: id} when not is_nil(id),
             Repo.get(UploadRequest, upload.id)
           ), do: :ok, else: {:error, :processing}
    end
  end

  defp store(leased, upload, actor, path) do
    started = System.monotonic_time(:millisecond)

    case Uploads.upload_image(actor, path) do
      {:ok, image} ->
        with {:ok, _, _} <- authorize(upload.id, actor),
             {1, _} <-
               Repo.update_all(leased,
                 set: [image_id: image.id, lease_id: nil, lease_expires_at: nil]
               ) do
          log(upload, started, "ready")
          :ok
        else
          _ -> {:error, :not_found}
        end

      {:error, reason} ->
        failure = failure_code(reason)
        log(upload, started, failure)
        Repo.update_all(leased, set: [failure: failure, lease_id: nil, lease_expires_at: nil])
        {:error, reason}
    end
  end

  defp result(upload, actor) do
    cond do
      upload.image_id ->
        case Ash.get(Image, upload.image_id, actor: actor) do
          {:ok, image} -> Map.put(Uploads.result(image), :status, "ready")
          _ -> %{status: "expired"}
        end

      expired?(upload) ->
        %{status: "expired"}

      upload.lease_expires_at && DateTime.compare(upload.lease_expires_at, now()) == :gt ->
        %{status: "processing"}

      upload.failure ->
        %{status: "failed", error: upload.failure}

      true ->
        %{status: "pending"}
    end
  end

  defp can_upload(actor, target) do
    with true <- Ash.can?({Image, :create}, actor),
         {:ok, _} <- Collab.fetch_editable(target, actor) do
      :ok
    else
      _ -> {:error, :not_found}
    end
  end

  defp live_grant?(actor, id) when is_binary(id) do
    match?(
      {:ok, %Grant{access_token_hash: hash} = grant}
      when not is_nil(hash) and grant.user_id == actor.id,
      Ash.get(Grant, id, actor: actor)
    )
  end

  defp live_grant?(_actor, _id), do: false

  defp failure_code(reason)
       when reason in [
              :too_large,
              :unsupported_type,
              :unsafe_svg,
              :too_many_pixels,
              :unreadable,
              :timeout,
              :storage_failed,
              :record_failed,
              :not_found
            ],
       do: Atom.to_string(reason)

  defp failure_code(_), do: "storage_failed"

  defp log(upload, started, result) do
    duration = System.monotonic_time(:millisecond) - started
    Logger.info("MCP image upload #{upload.id}: #{result} after #{duration}ms")
  end

  defp reference(target), do: "#{target.kind}:#{target.id}:#{target.section}"
  defp now, do: DateTime.utc_now(:second)
end
