defmodule Atlas.MixProject do
  use Mix.Project

  def project do
    [
      app: :atlas,
      version: "0.1.0",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      listeners: [Phoenix.CodeReloader],
      consolidate_protocols: Mix.env() != :dev
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {Atlas.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  def cli do
    [
      preferred_envs: [precommit: :test]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      {:req_llm, "~> 1.30"},
      {:bcrypt_elixir, "~> 3.0"},
      {:picosat_elixir, "~> 0.2"},
      {:sourceror, "~> 1.8", only: [:dev, :test]},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:ash_credo, "~> 0.20", only: [:dev, :test], runtime: false},
      {:muex, "~> 0.13.1", only: [:dev, :test], runtime: false},
      {:oban, "~> 2.0"},
      {:ash_typescript, "~> 0.19"},
      {:usage_rules, "~> 1.3", only: [:dev]},
      {:ash_ai, "~> 1.5"},
      {:ymlr, "~> 5.0"},
      {:tidewave, "~> 0.9.2", only: [:dev]},
      {:ash_oban, "~> 0.10"},
      {:ash_authentication_phoenix, "~> 2.0"},
      {:ash_authentication, "~> 4.15"},
      {:ash_postgres, "~> 2.0"},
      {:ash_phoenix, "~> 2.0"},
      {:ash, "~> 3.37"},
      {:igniter, "~> 0.6", only: [:dev, :test]},
      {:phoenix, "~> 1.8.15"},
      {:phoenix_ecto, "~> 4.5"},
      {:ecto_sql, "~> 3.13"},
      {:postgrex, ">= 0.0.0"},
      {:swoosh, "~> 1.29"},
      {:req, "~> 0.5"},
      {:req_s3, "~> 0.2.5"},
      {:image, "~> 1.0"},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:jason, "~> 1.2"},
      {:dns_cluster, "~> 0.3.1"},
      {:bandit, "~> 1.14"},
      {:y_ex, "~> 0.13"}
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: ["deps.get", "ash.setup", "run priv/repo/seeds.exs"],
      "ecto.setup": ["ecto.create", "ecto.migrate", "run priv/repo/seeds.exs"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      test: ["ash.setup --quiet", "test"],
      precommit: [
        "compile --warnings-as-errors",
        "deps.unlock --unused",
        "format",
        "credo --strict",
        "atlas.check_migrations"
      ],
      mutation: &mutation/1
    ]
  end

  # Mutation testing pilot: run by hand or on a schedule, never in precommit.
  # Muex runs each mutant in a /tmp sandbox that symlinks config/, so
  # config/worktree.exs finds no .git file there and would pick the main
  # checkout's atlas_test database. config/test.exs appends
  # MIX_TEST_PARTITION to the database name, so this restores the worktree's.
  defp mutation(args) do
    {suffix, _} = Code.eval_file("config/worktree.exs")
    System.put_env("MIX_TEST_PARTITION", suffix)
    Mix.Task.run("muex", args)
  end
end
