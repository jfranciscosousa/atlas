defmodule AtlasWeb.McpImageUploadController do
  use AtlasWeb, :controller

  alias Atlas.Images.UploadRequests

  plug :merge_resp_headers, [{"cache-control", "no-store"}]

  def show(conn, %{"id" => id}) do
    with %Atlas.Accounts.User{} = actor <- conn.assigns[:current_user],
         {:ok, upload, _} <- UploadRequests.authorize(id, actor),
         false <- UploadRequests.expired?(upload) do
      json(conn, %{complete: not is_nil(upload.image_id)})
    else
      _ -> error(conn, :not_found, "Upload request not found or expired.")
    end
  end

  def browser_upload(conn, %{"id" => id} = params) do
    with %Atlas.Accounts.User{} = actor <- conn.assigns[:current_user],
         {:ok, upload, _} <- UploadRequests.authorize(id, actor) do
      transfer(conn, params, upload, actor)
    else
      _ -> error(conn, :not_found, "Upload request not found or expired.")
    end
  end

  def local_upload(%{assigns: %{image_upload: {upload, actor}}} = conn, params),
    do: transfer(conn, params, upload, actor)

  def local_upload(conn, _params),
    do: error(conn, :unauthorized, "An upload credential is required.")

  defp transfer(conn, %{"file" => %Plug.Upload{path: path}}, upload, actor) do
    case UploadRequests.upload(upload, actor, path) do
      :ok ->
        send_resp(conn, :no_content, "")

      {:error, :processing} ->
        error(conn, :conflict, "Upload is already processing. Check its status.")

      {:error, :expired} ->
        error(conn, :gone, "This upload request expired. Start a new upload.")

      {:error, :not_found} ->
        error(conn, :not_found, "Upload request not found or expired.")

      {:error, :too_large} ->
        error(conn, :request_entity_too_large, "The image is larger than 25 MiB.")

      {:error, :unsupported_type} ->
        error(conn, :unsupported_media_type, "Use a JPEG, PNG, WebP, GIF, SVG or AVIF image.")

      {:error, :unsafe_svg} ->
        error(conn, :unprocessable_entity, "The SVG refers to external files.")

      {:error, :too_many_pixels} ->
        error(conn, :unprocessable_entity, "The image has too many pixels.")

      {:error, :unreadable} ->
        error(conn, :unprocessable_entity, "The image could not be decoded or converted.")

      {:error, :timeout} ->
        error(conn, :service_unavailable, "Image processing timed out.")

      {:error, _} ->
        error(
          conn,
          :service_unavailable,
          "Atlas could not store the image. Check status and retry."
        )
    end
  end

  defp transfer(conn, _params, _upload, _actor),
    do: error(conn, :unprocessable_entity, "Choose an image file.")

  defp error(conn, status, message), do: conn |> put_status(status) |> json(%{error: message})
end
