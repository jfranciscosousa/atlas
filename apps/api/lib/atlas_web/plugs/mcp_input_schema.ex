defmodule AtlasWeb.Plugs.McpInputSchema do
  @moduledoc false
  import Plug.Conn

  def init(opts), do: opts

  def call(%{body_params: %{"method" => "tools/list"}} = conn, _opts) do
    register_before_send(conn, fn conn ->
      case Jason.decode(conn.resp_body) do
        {:ok, %{"result" => %{"tools" => tools}} = response} ->
          tools = Enum.map(tools, &normalize_tool/1)
          %{conn | resp_body: Jason.encode!(put_in(response, ["result", "tools"], tools))}

        _ ->
          conn
      end
    end)
  end

  def call(conn, _opts), do: conn

  # AshAi 1.5 omits null from this nullable UUID's MCP input schema.
  defp normalize_tool(%{"name" => "set_note_session"} = tool) do
    tool
    |> put_in(["inputSchema", "properties", "input", "required"], ["session_id"])
    |> update_in(["inputSchema", "properties", "input", "properties", "session_id"], fn schema ->
      %{"anyOf" => [Map.delete(schema, "nullable"), %{"type" => "null"}]}
    end)
  end

  defp normalize_tool(tool), do: tool
end
