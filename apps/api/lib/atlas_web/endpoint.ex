defmodule AtlasWeb.Endpoint do
  use Phoenix.Endpoint, otp_app: :atlas

  @session_options [
    store: :cookie,
    key: "_atlas_key",
    signing_salt: "Emd3hwBg",
    same_site: "Lax",
    # Matches the one-day session token. "Remember me" restores a longer session.
    max_age: 24 * 60 * 60,
    secure: Application.compile_env(:atlas, :secure_cookies, false)
  ]

  # The cookie session authenticates the socket. check_origin stays on (the default).
  socket "/socket", AtlasWeb.RichTextSocket,
    websocket: [connect_info: [session: @session_options], max_frame_size: 1_000_000],
    longpoll: false

  if Mix.env() == :dev do
    plug Tidewave
  end

  if code_reloading? do
    plug AshAi.Mcp.Dev, otp_app: :atlas, path: "/ash_ai/mcp"
    plug Phoenix.CodeReloader
    plug AshPhoenix.Plug.CheckCodegenStatus
    plug Phoenix.Ecto.CheckRepoStatus, otp_app: :atlas
  end

  plug Plug.RequestId
  plug Plug.Telemetry, event_prefix: [:phoenix, :endpoint]

  # Runs before Plug.Head so static HEAD requests retain their original method.
  # Disabled at runtime by default; reserved backend paths always pass through.
  plug AtlasWeb.Plugs.Frontend

  plug AtlasWeb.Plugs.ImageUploadAuth

  plug Plug.Parsers,
    # Multipart carries image uploads: 25 MB plus form overhead. One MCP call can carry many
    # sections of up to 1 MB each, so JSON needs more than the default of 1 MB.
    parsers: [
      :urlencoded,
      {:multipart, file_length: 27_000_000},
      {:json, length: 8_000_000}
    ],
    pass: ["*/*"],
    json_decoder: Phoenix.json_library()

  plug Plug.Head
  plug Plug.Session, @session_options
  plug AtlasWeb.Router
end
