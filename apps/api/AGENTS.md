# Atlas API

These rules apply to the Phoenix/Ash backend. Shared rules are in the root `AGENTS.md`.

## Backend

- Run Mix tasks from `apps/api`.
- Keep application endpoints JSON-only. Application pages and frontend source belong in `apps/web`.
- Approved release exception: `AtlasWeb.Plugs.Frontend` may serve public compiled outputs with
  `SERVE_FRONTEND=true` (default off). Never build frontend assets in Mix or add application LiveViews.
  Keep API/auth/MCP/OAuth/socket/health/dev routes reserved, and keep local API/Vite behavior unchanged.
  Preserve missing-asset 404s and GET/HEAD HTML negotiation. Serve immutable assets, no-cache HTML,
  and historical files from `FRONTEND_ASSET_DIR` only under `/assets`; never historical HTML.
- Use the included `Req` library for HTTP requests, not HTTPoison, Tesla, or `:httpc`.
- Router scopes already prefix route modules with their configured alias. Do not duplicate it.
- Do not use the removed `Phoenix.View` module.

## Elixir

- Define one module per file.
- Never call `String.to_atom/1` on user input.
- Use standard date and time modules. Do not add date/time dependencies without approval,
  except when date/time parsing requires one.

## Checks and tests

- The root `AGENTS.md` has the rules for precommit, useful tests, and player-view tests.
- Read task help with `mix help <task>` before using unfamiliar Mix tasks.
- For focused failures, run `mix test <path>` or `mix test --failed`.
- Do not run `mix deps.clean --all` without a specific reason.
- Give each test file its own email domain, such as `gm@note-rpc.example.com`. Two async tests that
  insert the same email wait for each other in PostgreSQL.
- Start test processes with `start_supervised!/1` so tests clean them up.
- Do not synchronize tests with `Process.sleep/1` or `Process.alive?/1`.
  Monitor termination and assert the `:DOWN` message, or use `:sys.get_state/1`
  to synchronize after earlier messages.
