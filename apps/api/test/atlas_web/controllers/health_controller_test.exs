defmodule AtlasWeb.HealthControllerTest do
  use AtlasWeb.ConnCase, async: false

  alias AtlasWeb.HealthController

  defmodule RecordingRepo do
    def query(_sql, _params, opts) do
      send(self(), {:health_query, opts})
      {:ok, %Postgrex.Result{rows: [[1]]}}
    end
  end

  setup do
    previous = Application.get_env(:atlas, :serve_frontend)
    Application.put_env(:atlas, :serve_frontend, false)

    on_exit(fn ->
      if is_nil(previous),
        do: Application.delete_env(:atlas, :serve_frontend),
        else: Application.put_env(:atlas, :serve_frontend, previous)
    end)

    root = Path.join(System.tmp_dir!(), "atlas-health-#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(root, "assets"))
    on_exit(fn -> File.rm_rf!(root) end)
    File.write!(Path.join(root, "index.html"), index())
    File.write!(Path.join(root, "assets/app-123.js"), "export {};")
    File.write!(Path.join(root, "assets/app-123.css"), "body{}")
    %{root: root}
  end

  test "health is public, accepts HTML, and returns no content", %{conn: conn} do
    conn = conn |> put_req_header("accept", "text/html") |> get(~p"/health")

    assert response(conn, 204) == ""
    assert get_resp_header(conn, "cache-control") == ["no-store"]
    assert get_resp_header(conn, "set-cookie") == []
  end

  test "health returns no content and service unavailable when the database cannot be used", %{
    conn: conn
  } do
    parent = self()

    {pid, ref} =
      spawn_monitor(fn ->
        Atlas.Repo.put_dynamic_repo(:unavailable_health_repo)
        send(parent, {:health_response, get(conn, ~p"/health")})
      end)

    assert_receive {:health_response, conn}
    assert_receive {:DOWN, ^ref, :process, ^pid, :normal}

    assert response(conn, 503) == ""
    assert get_resp_header(conn, "cache-control") == ["no-store"]
  end

  test "API-only mode is healthy without applied migrations or frontend assets", %{conn: conn} do
    # No interface can produce an unmigrated database, so remove the rows in the sandbox.
    Atlas.Repo.query!("DELETE FROM schema_migrations")

    assert conn |> get(~p"/health") |> response(204)
  end

  test "health checks do not log their database queries", %{conn: conn} do
    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        get(conn, ~p"/health")
        Application.put_env(:atlas, :serve_frontend, true)
        get(conn, ~p"/health")
      end)

    assert log =~ "GET /health"
    refute log =~ "SELECT"
  end

  test "database checks give up after two seconds", %{root: root} do
    # Expiry: no interface shows the query time limit, so record it at the database boundary.
    for frontend? <- [false, true] do
      HealthController.ready?(frontend?, RecordingRepo, root)
      assert_received {:health_query, opts}
      assert opts[:timeout] == 2_000
    end
  end

  test "native mode requires both applied schema and own packaged assets", %{root: root} do
    assert HealthController.ready?(true, Atlas.Repo, root)

    # No interface can change the applied migrations, so write them in the sandbox.
    # An extra, newer migration must not make an older release unready.
    Atlas.Repo.query!("INSERT INTO schema_migrations (version) VALUES (9223372036854775807)")
    assert HealthController.ready?(true, Atlas.Repo, root)

    File.rm!(Path.join(root, "assets/app-123.js"))
    refute HealthController.ready?(true, Atlas.Repo, root)
    File.write!(Path.join(root, "assets/app-123.js"), "export {};")

    Atlas.Repo.query!("""
    DELETE FROM schema_migrations WHERE version =
      (SELECT max(version) FROM schema_migrations WHERE version < 9223372036854775807)
    """)

    refute HealthController.ready?(true, Atlas.Repo, root)
  end

  test "native mode is not ready when the database cannot be used", %{root: root} do
    previous = Atlas.Repo.put_dynamic_repo(:unavailable_native_ready_repo)
    ready? = HealthController.ready?(true, Atlas.Repo, root)
    Atlas.Repo.put_dynamic_repo(previous)

    refute ready?
  end

  test "native HTTP response is generic when schema cannot be read", %{conn: conn} do
    Application.put_env(:atlas, :serve_frontend, true)
    previous_repo = Atlas.Repo.put_dynamic_repo(:unavailable_native_health_repo)

    conn =
      try do
        get(conn, ~p"/health")
      after
        Atlas.Repo.put_dynamic_repo(previous_repo)
      end

    assert response(conn, 503) == ""
    assert get_resp_header(conn, "cache-control") == ["no-store"]
    assert get_resp_header(conn, "set-cookie") == []
  end

  test "complete index accepts script src and TanStack inline module import", %{root: root} do
    assert HealthController.frontend_ready?(root)

    File.write!(
      Path.join(root, "index.html"),
      index(~s|<script type="module">import("/assets/app-123.js")</script>|)
    )

    assert HealthController.frontend_ready?(root)
  end

  test "missing, empty, placeholder and oversized index fail", %{root: root} do
    oversized = index() <> String.duplicate(" ", 256 * 1024)

    for html <- ["", "<html>placeholder</html>", oversized] do
      File.write!(Path.join(root, "index.html"), html)
      refute HealthController.frontend_ready?(root)
    end

    File.rm!(Path.join(root, "index.html"))
    refute HealthController.frontend_ready?(root)
  end

  test "every referenced local JS/CSS must exist and be nonempty", %{root: root} do
    File.write!(Path.join(root, "assets/app-123.css"), "")
    refute HealthController.frontend_ready?(root)
    File.write!(Path.join(root, "assets/app-123.css"), "body{}")

    File.write!(
      Path.join(root, "index.html"),
      index()
      |> String.replace(
        "</head>",
        ~s(<link rel="modulepreload" href="/assets/missing.js"></head>)
      )
    )

    refute HealthController.frontend_ready?(root)
  end

  test "remote assets cannot replace a local JS and CSS build", %{root: root} do
    File.write!(
      Path.join(root, "index.html"),
      String.replace(index(), "/assets/", "https://example.test/assets/")
    )

    refute HealthController.frontend_ready?(root)
  end

  test "query strings, relative asset URLs and additional remote references are supported", %{
    root: root
  } do
    html =
      index()
      |> String.replace("/assets/", "assets/")
      |> String.replace("app-123.js", "app-123.js?v=1")
      |> String.replace(
        "</head>",
        ~s(<script src="https://example.test/remote.js"></script></head>)
      )

    File.write!(Path.join(root, "index.html"), html)
    assert HealthController.frontend_ready?(root)
  end

  test "traversal, encoded paths and non-asset local paths fail closed", %{root: root} do
    # Each rejected path leads to a real file, so only the path rules can reject it.
    for file <- ["app.js", "assets/%2e%2e/app.js", "assets/a%2fb.js", "assets/a\\b.js"] do
      write!(root, file)
    end

    File.mkdir_p!(Path.join(root, "assets/nested"))

    for path <- [
          "/assets/../app.js",
          "/assets/%2e%2e/app.js",
          "/assets/nested/../../app.js",
          "/app.js",
          "/assets/a%2fb.js",
          "/assets/a\\b.js"
        ] do
      File.write!(
        Path.join(root, "index.html"),
        index() |> String.replace("/assets/app-123.js", path)
      )

      refute HealthController.frontend_ready?(root)
    end
  end

  test "symlink index, asset, directory and root are rejected", %{root: root} do
    File.rename!(Path.join(root, "index.html"), Path.join(root, "real.html"))
    File.ln_s!("real.html", Path.join(root, "index.html"))
    refute HealthController.frontend_ready?(root)
    File.rm!(Path.join(root, "index.html"))
    File.rename!(Path.join(root, "real.html"), Path.join(root, "index.html"))

    File.rename!(Path.join(root, "assets/app-123.js"), Path.join(root, "real.js"))
    File.ln_s!("../real.js", Path.join(root, "assets/app-123.js"))
    refute HealthController.frontend_ready?(root)
    File.rm!(Path.join(root, "assets/app-123.js"))
    File.rename!(Path.join(root, "real.js"), Path.join(root, "assets/app-123.js"))

    File.rename!(Path.join(root, "assets"), Path.join(root, "real-assets"))
    File.ln_s!("real-assets", Path.join(root, "assets"))
    refute HealthController.frontend_ready?(root)
    File.rm!(Path.join(root, "assets"))
    File.rename!(Path.join(root, "real-assets"), Path.join(root, "assets"))
    assert HealthController.frontend_ready?(root)

    link = root <> "-symlink"
    File.ln_s!(root, link)
    on_exit(fn -> File.rm!(link) end)
    refute HealthController.frontend_ready?(link)
  end

  test "an oversized asset makes the frontend not ready", %{root: root} do
    asset = Path.join(root, "assets/app-123.js")

    File.open!(asset, [:write, :binary], fn file ->
      {:ok, _} = :file.position(file, 64 * 1024 * 1024)
      :ok = IO.binwrite(file, "x")
    end)

    refute HealthController.frontend_ready?(root)
  end

  test "overlong asset paths and excessive nesting fail closed", %{root: root} do
    segment = String.duplicate("a", 200)

    for path <- [
          "/assets/#{segment}/#{segment}/#{segment}.js",
          "/assets/a/b/c/d/e/f/g/h/app.js"
        ] do
      write!(root, String.trim_leading(path, "/"))

      File.write!(
        Path.join(root, "index.html"),
        String.replace(index(), "/assets/app-123.js", path)
      )

      refute HealthController.frontend_ready?(root)
    end
  end

  test "an index with more than 256 asset references is not ready", %{root: root} do
    for n <- 1..255, do: write!(root, "assets/#{n}.css")

    # The index already references one script and one stylesheet.
    for {extra, ready?} <- [{254, true}, {255, false}] do
      tags = Enum.map_join(1..extra, &~s(<link href="/assets/#{&1}.css">))

      File.write!(
        Path.join(root, "index.html"),
        String.replace(index(), "</head>", tags <> "</head>")
      )

      assert HealthController.frontend_ready?(root) == ready?
    end
  end

  test "a directory in place of an asset is not ready", %{root: root} do
    File.rm!(Path.join(root, "assets/app-123.js"))
    File.mkdir!(Path.join(root, "assets/app-123.js"))
    refute HealthController.frontend_ready?(root)
  end

  defp write!(root, file) do
    path = Path.join(root, file)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, "x")
  end

  defp index(script \\ ~s(<script type="module" src="/assets/app-123.js"></script>)) do
    """
    <!DOCTYPE html><html><head>
    <link rel="stylesheet" href="/assets/app-123.css">
    </head><body>#{script}</body></html>
    """
  end
end
