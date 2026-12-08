defmodule AtlasWeb.Plugs.ImageUploadAuth do
  @moduledoc false
  import Plug.Conn

  alias Atlas.Images.UploadRequests

  def init(opts), do: opts

  def call(%{method: "POST", path_info: ["api", "image-uploads", id, "file"]} = conn, _opts) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         {:ok, upload, actor} <- UploadRequests.authorize_token(id, token) do
      conn
      |> assign(:image_upload, {upload, actor})
      |> put_resp_header("cache-control", "no-store")
    else
      _ ->
        conn
        |> put_resp_header("cache-control", "no-store")
        |> put_resp_content_type("application/json")
        |> send_resp(401, ~s({"error":"Upload credential is invalid or expired."}))
        |> halt()
    end
  end

  def call(conn, _opts), do: conn
end
