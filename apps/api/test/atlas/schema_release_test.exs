defmodule Atlas.SchemaReleaseTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  defmodule ReadOnlyRepo do
    use Ecto.Repo, otp_app: :atlas, adapter: Ecto.Adapters.Postgres
  end

  setup do
    previous = Application.fetch_env!(:atlas, :ecto_repos)
    Application.put_env(:atlas, :ecto_repos, [ReadOnlyRepo])

    repo_config =
      Atlas.Repo.config()
      |> Keyword.take([
        :url,
        :username,
        :password,
        :hostname,
        :port,
        :database,
        :socket_dir,
        :ssl
      ])

    on_exit(fn ->
      Application.put_env(:atlas, :ecto_repos, previous)
      Application.delete_env(:atlas, ReadOnlyRepo)
    end)

    %{repo_config: repo_config}
  end

  test "startup accepts a complete schema on a read-only database", %{repo_config: config} do
    start_config(config, parameters: [default_transaction_read_only: "on"])

    assert Atlas.Release.check_schema!() == :ok
    assert Process.whereis(ReadOnlyRepo) == nil
  end

  test "startup rejects an empty migration history", %{repo_config: config} do
    # Each fresh connection sees only this empty migration table, not the public one.
    start_config(config,
      after_connect:
        {Postgrex, :query!, ["CREATE TEMP TABLE schema_migrations (version bigint)", []]}
    )

    assert_startup_rejected()
  end

  test "startup rejects a database without a migration history", %{repo_config: config} do
    start_config(config, parameters: [search_path: "pg_catalog"])

    assert_startup_rejected()
  end

  test "startup rejects a database query error without logging its details", %{
    repo_config: config
  } do
    broken_view = """
    CREATE TEMP VIEW schema_migrations AS
    SELECT version::bigint AS version FROM (VALUES ('secret query details')) AS data(version)
    """

    start_config(config, after_connect: {Postgrex, :query!, [broken_view, []]})

    refute capture_log(&assert_startup_rejected/0) =~ "secret query details"
  end

  defp start_config(config, opts) do
    Application.put_env(:atlas, ReadOnlyRepo, Keyword.merge(config, opts))
  end

  defp assert_startup_rejected do
    error =
      assert_raise RuntimeError, fn ->
        Atlas.Release.check_schema!()
      end

    refute Exception.message(error) =~ "secret query details"
    assert Process.whereis(ReadOnlyRepo) == nil
  end
end
