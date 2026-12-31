# Atlas

Atlas is one app: a collaborative, text-first RPG campaign manager.

## Repository

- `apps/api`: Phoenix/Ash JSON backend, optionally serving the compiled frontend in releases. Read `apps/api/AGENTS.md` before backend work.
- `apps/web`: TanStack Start SPA. All application pages belong here.
- `packages/api-client`: generated AshTypescript contracts. Run `pnpm run api:generate`
  from the root after changing exposed actions. Do not edit generated contracts by hand.
  For RPC work and reviews, use `pnpm api:inspect renameNote` with the action name instead of
  reading the full generated files.
- Application pages and frontend source stay in `apps/web`; do not add application LiveViews.
  Releases may serve the compiled frontend from Phoenix: see "Backend" in `apps/api/AGENTS.md`.
- Preserve same-origin cookie authentication and CSRF protection.

## Languages and runtimes

- Use only JavaScript (TypeScript) and Elixir. Avoid every other programming language and runtime.
- Do not add Python, Ruby, Go, or any other language or runtime for code, tests, or tooling.

## Package manager

- Use pnpm for all JavaScript dependencies, scripts, and tools. Use the version pinned in `package.json`.
- Use `pnpm exec` for installed tools and `pnpm dlx` for temporary tools. Do not use `npm`, `npm exec`, `npx`, Yarn, or Bun for these tasks.
- Keep `pnpm-lock.yaml` as the only JavaScript dependency lockfile.
- Dockerfiles copy the pinned pnpm from `ghcr.io/pnpm/pnpm`. Do not install it with npm.

## Checks

- Run `pnpm run precommit` from the root to check the frontend and backend.
- For backend-only changes, run `mix precommit` from `apps/api`; it does not require Node.
- Neither precommit runs tests. Choose and run the tests that cover your change:
  `mix test <paths>` in `apps/api`, `pnpm --filter @atlas/web exec vitest run <paths>` for the web.
  `mix test --stale` finds backend tests that reference a changed module. It cannot see references
  by atom only, such as an Ash domain, or changes to `test/support`, `config`, and migrations.
- Do not run the full suites locally unless the change affects most of the app.
- CI runs the full backend and web suites and is the merge gate: merge only after CI is green.
- Fix failures before reporting completion.
- Apply every new migration to the development database yourself. Use your worktree's database
  (`atlas_dev_<slug>`), not `atlas_dev`. One PostgreSQL server on port 5432 holds all of them.
- `mix precommit` also runs `mix atlas.check_migrations`: every migration must apply to an empty
  database. A migration must not read a table that a later migration creates.
- Shell commands run with `LANG=C.UTF-8` (set in `mise.toml`). Do not export a locale yourself.

Never run Mix in the main checkout. Read `docs/worktrees.md` for missing dependencies, worktree
scripts, setup, cleanup, PostgreSQL and dev server operations. Read `docs/browser-sign-in.md`
before manual checks, browser use or sign-in. Use `scripts/browser` for browser work.

## Tests

Every behavior change and bug fix is test-driven. Before you write or change a test, or the code it
covers, read `.agents/skills/tdd/SKILL.md` with its `tests.md` and `mocking.md`, and obey every rule.

1. **Seams**: name the public boundary you will test at. Use an approved seam from the list below, or
   one that the task or spec names. For any other seam, state what it catches and misses, and wait
   until the user confirms it. A delegated agent returns that question to its parent and stops.
2. **Red**: write one test. Run it and see it fail because the behavior is missing.
3. **Green**: write only the code that passes that test. Then start the next test.
4. **Evidence**: report each new test with its red failure and its green result. If you wrote code
   before its test, say so.

A change without behavior, such as config, wiring, types or generated code, gets no new test. Name
that reason in the report. Do browser checks after the behavior is green.

Approved seams:

- **API**: HTTP endpoints, `/rpc/run`, MCP tools, websocket channels, received emails, Ash actions
  called with an actor, Oban job `perform`, Mix tasks, and public functions of domain modules.
- **Web**: exported functions and hooks, route objects, and rendered output.
- **Scripts**: the command line and exported functions.
- **Boundaries to fake**: external HTTP services, the AI provider, browser APIs, and the clock.

A `@doc false` function is not a public function.

These rules apply to Atlas tests:

- A test must fail when our code has a plausible bug. Test behavior. Do not test wording, config
  values, types, library behavior, or that a removed feature is gone.
- Before you add a test, search for one that already covers the behavior. Extend it if you can.
- Observe results through the interface that callers use. Read tables, process state or source text
  only when no interface can show the behavior, and state that reason in a comment.
- Surface coverage tests list the public contract. They are required by the rules below, and they
  are not implementation-coupled.
- Keep a wording test only when losing the text can leak secrets, such as the warning before a tool
  publishes text to players.

## Git

- Do not create branches. Work in a worktree by default. A worktree has its own `fs/` branch;
  that is the only branch you create.
- Commit to `master` and push only when the user says to push to `master`.

## Workflow tools

- Use `scripts/check --dry-run` to select precommit and suggest tests. `scripts/check` runs
  precommit only. Choose and run focused tests separately.
- Use `scripts/changes` to compare handwritten, generated and test changes with `origin/master`.
  Review the diff yourself. The duplication scan is a heuristic.
- For CI performance, use `scripts/ci-report <before-run-id> <after-run-id>`. Distinguish cache
  restores from exact hits. For PR monitoring or merging, use the `atlas-pr-completion` skill.

## Definition of done

- **Scope**: verify the original request. Leave unrelated user changes intact.
- **Duplication**: check callers for repeated logic. Reuse existing code before adding abstractions.
- **Narrow reads**: read the files and sections the change touches. Search first, and open a whole
  file or directory only when the task needs it.
- **Focused verification**: run the required checks and focused tests. Report the
  exact command and result, and name what you did not run.
- **Measured results**: report measured numbers, such as test counts and before/after sizes, not
  estimates. List limitations separately.

## Page titles

Every page sets its browser tab title. Read `docs/page-titles.md` before you add a page or change
its title.

## Product rules and documentation

Do not use Notion. Do not read it, write to it, or keep tasks, plans, or decisions in it. Do not
use GitHub Issues or any other tracker. The repository is the only source of truth.

- Read the code and the tests before you build.
- A rule the user gives you in chat is a decision. Apply it in the code and name it in the commit
  message. Add a test when the rule changes behavior.
- If the code or an earlier rule conflicts with what the user asks, stop and report the conflict.
  Do not override a decision silently.
- Treat a proposal or an open question as unresolved. Ask the user when it blocks the task.
- Do not add Markdown documentation or decision records unless the user asks. The exceptions are
  `AGENTS.md` and `GLOSSARY.md`.
- The app and MCP must match. Whatever a person sees in the app, the same person sees through
  MCP and the AI features, with the same names, labels, and access rules. When you change what
  one surface shows or hides, change the others in the same commit, and add a test that
  compares them. A difference is a bug, not a design choice.
- A hidden resource stays hidden at the backend. A new path that exposes one ships with a
  player-view test in the same commit. A path is an RPC action, an aggregate, a relationship, a
  search field, a mention label, or a websocket join or message. The test reads as a player and
  asserts that the path returns no hidden entry, no archived entry, and no secret notes. Register
  the path in that resource's surface coverage test; it fails until you do. A path without that
  test is incomplete.
- Image access: A signed-in account that knows an image's random UUID may get a short-lived
  signed download URL, even if the image appears only in a GM-only section. This is intentional.
  A restricted section must not disclose its image IDs or URLs to readers who cannot read that
  section. MCP image uploads do not require a change to this read policy.
- Every rich-text field behaves the same: one editor, one image behavior, one autosave path.
  Do not build a variant with fewer features.

## Domain docs

Atlas is one app with one glossary: `GLOSSARY.md` at the repository root. Read it before work.
Use its terms in code and tests. When a new term is resolved, add it there.

[Runtime and dependency maintenance](docs/maintenance.md): Read before updates or dependency audits.
