defmodule AtlasWeb.Plugs.McpSkills do
  @moduledoc false

  import Plug.Conn
  require Logger

  alias AshAi.Mcp.Server
  alias Atlas.Mcp.Skills

  @version "2026-07-28"
  @version_key "io.modelcontextprotocol/protocolVersion"
  @server_info_key "io.modelcontextprotocol/serverInfo"
  @extension "io.modelcontextprotocol/skills"

  def init(opts), do: opts

  def call(
        %{method: "POST", body_params: %{"method" => method, "params" => params}} = conn,
        opts
      ) do
    with %{"_meta" => %{@version_key => @version}} <- params,
         operation when not is_nil(operation) <- operation(method, params) do
      # AshAi 1.5 has no custom dispatch hook. Extend only replies produced after
      # its origin, envelope, version and header checks pass.
      register_before_send(conn, &extend_reply(&1, operation, params, opts))
    else
      _ -> conn
    end
  end

  def call(conn, _opts), do: conn

  defp operation("server/discover", _params), do: :discover
  defp operation("skills/list", _params), do: :list
  defp operation("skills/get", _params), do: :get
  defp operation("resources/read", %{"uri" => "skill://" <> _}), do: :read
  defp operation(_, _), do: nil

  defp extend_reply(conn, operation, params, opts) do
    case Jason.decode(conn.resp_body) do
      {:ok, response} -> extend_response(conn, operation, params, opts, response)
      _ -> conn
    end
  end

  defp extend_response(
         %{status: 200} = conn,
         :discover,
         _params,
         _opts,
         %{"result" => %{"capabilities" => capabilities}} = response
       ) do
    capabilities =
      capabilities
      |> Map.put_new("resources", %{})
      |> Map.update("extensions", %{@extension => %{}}, &Map.put(&1, @extension, %{}))

    json(conn, 200, put_in(response, ["result", "capabilities"], capabilities))
  end

  defp extend_response(
         %{status: 404} = conn,
         operation,
         params,
         opts,
         %{"id" => id, "error" => %{"code" => -32_601}}
       )
       when operation in [:list, :get] do
    run(conn, operation, params, opts, id)
  end

  defp extend_response(
         %{status: 200} = conn,
         :read,
         params,
         opts,
         %{"id" => id, "error" => %{"code" => -32_602, "message" => "Resource not found"}}
       ) do
    run(conn, :read, params, opts, id)
  end

  defp extend_response(conn, _operation, _params, _opts, _response), do: conn

  defp run(conn, operation, params, opts, id) do
    actor = Ash.PlugHelpers.get_actor(conn)

    case apply(Skills, operation, [actor, params]) do
      {:ok, result} ->
        result = Map.put(result, "_meta", %{@server_info_key => Server.get_server_info(opts)})
        json(conn, 200, %{"jsonrpc" => "2.0", "id" => id, "result" => result})

      {:error, reason} when reason in [:invalid_cursor, :invalid_uri, :not_found] ->
        error(conn, id, -32_602, error_message(reason))

      {:error, error} ->
        Logger.error("MCP skill #{operation} failed: #{inspect(error.__struct__)}")
        error(conn, id, -32_603, "MCP skill request failed")
    end
  end

  defp error_message(:invalid_cursor), do: "Invalid skill cursor"
  defp error_message(:invalid_uri), do: "Expected a skill URI"
  defp error_message(:not_found), do: "Skill not found"

  defp error(conn, id, code, message) do
    json(conn, 200, %{
      "jsonrpc" => "2.0",
      "id" => id,
      "error" => %{"code" => code, "message" => message}
    })
  end

  defp json(conn, status, response),
    do: %{conn | status: status, resp_body: Jason.encode!(response)}
end
