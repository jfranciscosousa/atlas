defmodule Atlas.SchemaReadinessTest do
  use Atlas.DataCase, async: true

  alias Atlas.SchemaReadiness

  defmodule ReadOnlyRepo do
    def query(_sql, _params, _opts) do
      case Process.get(:schema_query_result) do
        :raise -> raise "secret database credentials"
        :exit -> exit({:connection_error, "secret database credentials"})
        result -> result
      end
    end
  end

  setup do
    path = Path.join(System.tmp_dir!(), "atlas-schema-#{System.unique_integer([:positive])}")
    File.mkdir_p!(path)
    on_exit(fn -> File.rm_rf!(path) end)
    File.write!(Path.join(path, "1_first.exs"), "raise \"must never execute migrations\"")
    File.write!(Path.join(path, "2_second.exs"), "raise \"must never execute migrations\"")
    %{path: path}
  end

  test "readiness allows extra applied migrations but fails if a required migration is missing",
       %{
         path: path
       } do
    Repo.query!("CREATE TEMP TABLE schema_migrations (version bigint NOT NULL)")
    Repo.query!("INSERT INTO schema_migrations VALUES (1), (999)")
    refute SchemaReadiness.ready?(Repo, path)

    Repo.query!("INSERT INTO schema_migrations VALUES (2)")
    assert SchemaReadiness.ready?(Repo, path)
  end

  test "empty, absent and duplicate migration packages fail closed", %{path: path} do
    Repo.query!("CREATE TEMP TABLE schema_migrations (version bigint NOT NULL)")
    Repo.query!("INSERT INTO schema_migrations VALUES (1), (2)")
    File.write!(Path.join(path, "2_duplicate.exs"), "")
    refute SchemaReadiness.ready?(Repo, path)
    refute SchemaReadiness.ready?(Repo, Path.join(path, "absent"))

    empty = Path.join(path, "empty")
    File.mkdir!(empty)
    refute SchemaReadiness.ready?(Repo, empty)
  end

  test "uninitialized schema, DB failures, exceptions and exits fail without logging details", %{
    path: path
  } do
    log =
      ExUnit.CaptureLog.capture_log(fn ->
        for result <- [
              {:error, %Postgrex.Error{postgres: %{code: :undefined_table, pg_code: "42P01"}}},
              {:error, %DBConnection.ConnectionError{message: "secret database credentials"}},
              :raise,
              :exit,
              {:ok,
               %Postgrex.Result{
                 command: :select,
                 columns: ["version"],
                 rows: [["invalid"]],
                 num_rows: 1,
                 connection_id: 12_345,
                 messages: []
               }}
            ] do
          Process.put(:schema_query_result, result)
          refute SchemaReadiness.ready?(ReadOnlyRepo, path)
        end
      end)

    refute log =~ "secret"
  end
end
