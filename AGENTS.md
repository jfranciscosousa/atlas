# Atlas

Atlas is one app: a collaborative, text-first RPG campaign manager.

## Repository

- `apps/api`: Phoenix/Ash JSON backend, optionally serving the compiled frontend in releases. Read `apps/api/AGENTS.md` before backend work.
- `apps/web`: TanStack Start SPA. All application pages belong here.
- `packages/api-client`: generated AshTypescript contracts. Run `pnpm run api:generate`
  from the root after changing exposed actions. Do not edit generated contracts by hand.
- Application pages and frontend source stay in `apps/web`; do not add application LiveViews.
- Approved release exception: Phoenix may serve public compiled frontend outputs when
  `SERVE_FRONTEND=true`. Frontend compilation remains a separate build step, never a Mix task.
  Keep API/auth/MCP/OAuth/socket/health/dev routes reserved, and keep local API/Vite behavior unchanged.
  Historical files from `FRONTEND_ASSET_DIR` are available only under `/assets`, never as SPA HTML.
- Preserve same-origin cookie authentication and CSRF protection.

## Languages and runtimes

- Use only JavaScript (TypeScript) and Elixir. Avoid every other programming language and runtime.
- Do not add Python, Ruby, Go, or any other language or runtime for code, tests, or tooling.

## Package manager

- Use pnpm for all JavaScript dependencies, scripts, and tools. Use the version pinned in `package.json`.
- Use `pnpm exec` for installed tools and `pnpm dlx` for temporary tools. Do not use `npm`, `npm exec`, `npx`, Yarn, or Bun for these tasks.
- Keep `pnpm-lock.yaml` as the only JavaScript dependency lockfile.
- The Dockerfile may use npm only to install the pinned pnpm version globally.

## Checks

- Run `pnpm run precommit` from the root to check the frontend and backend.
- For backend-only changes, run `mix precommit` from `apps/api`; it does not require Node.
- Fix failures before reporting completion.
- Apply every new migration to the development database yourself. Do not ask. Use your worktree's
  database (`atlas_dev_<slug>`), not `atlas_dev`. One PostgreSQL server on port 5432 holds all of them.
- PostgreSQL runs as the systemd user service `atlas-postgres` (`mise run db:install` sets it up;
  `scripts/db-service status` checks it). Never start it with `pg_ctl` from your shell: it stops when
  your session ends. Never run `initdb`, or delete a data directory. If the server is down, run
  `mise run db:start`.
- `mix precommit` also runs `mix atlas.check_migrations`: every migration must apply to an empty
  database. A migration must not read a table that a later migration creates.
- A worktree has its own databases, `atlas_dev_<slug>` and `atlas_test_<slug>`. `scripts/worktree-setup`
  creates them and copies built dependencies from the main checkout. T3 Code runs it on worktree creation (`t3.json`).
  Run it yourself when `deps` is missing or a mix task fails on an unknown dependency. It prints one line
  per step and keeps the full output in a log file. `scripts/worktree-doctor` checks that the worktree is
  ready and prints the fix for each failure. Setup is safe: it calls
  `scripts/refresh-main`, which fast-forwards the main checkout only when it is clean and on `master`, and
  builds its dependencies. `scripts/refresh-main` is also safe to run alone. `--skip-refresh` skips it.
  `scripts/worktree-prune` lists the databases of deleted worktrees; `--force` drops them.
  `scripts/worktree-cleanup` does not run by itself. Run it by hand. It removes old, clean, fully merged
  worktrees and prunes; it only lists them unless you pass `--force`.
- Start the dev servers with `scripts/dev --detach`. They run as a systemd user service, so they survive
  the end of your shell. `scripts/dev status|logs|stop` act on this worktree only. Never use `pkill`,
  `killall` or `nohup` for the servers: `pkill -f` kills other worktrees' servers and your own shell.
  `pnpm run dev` runs them in the foreground. A worktree gets its own ports (web 3100-3499,
  API 4100-4499) from its directory name; the main checkout keeps 3000 and 4000. The script prints the URLs.
- Shell commands run with `LANG=C.UTF-8` (set in `mise.toml`). Do not export a locale yourself.
- To sign in during manual or browser checks, use `agent@example.com` / `dev-password-123`. Setup creates
  it in every worktree database. `mix atlas.dev_user [EMAIL]` creates or confirms any account without the
  confirmation email. It does not run in production.
- Use `scripts/browser` instead of `agent-browser`. It gives each worktree its own browser session, so
  agents in different worktrees do not share tabs or cookies. Never run `agent-browser close --all`.
  Before `open` and `auth login` on a local URL it checks the web server, the API and the database, and
  names the fault. Read that message before you retry a sign-in.
- To sign in, use an auth profile. Save it once, then log in with the URL of the dev server you started:
  `printf %s dev-password-123 | scripts/browser auth save atlas-dev --url http://localhost:3000/sign-in --username agent@example.com --password-stdin`
  `scripts/browser auth login atlas-dev --url <web URL from pnpm run dev>/sign-in`

## Git

- Do not create branches. Work in a worktree by default. A worktree has its own `fs/` branch;
  that is the only branch you create.
- Commit to `master` and push only when the user says to push to `master`.

## Page titles

The browser tab title tells a person which page a tab shows. A person may have many Atlas tabs open
and reads only the start of each title. Every page must set its title.

- Format: `{Page} · {Container} · Atlas`. List the parts from the most specific to the least
  specific. The separator is ` · `. `pageTitle()` in `apps/web/src/lib/page-title.ts` builds the
  string and always adds `Atlas` last. Do not build a title by hand.
- Page: the name of the thing the page shows. A list page uses its heading ("Sessions", "Notes",
  "World", "Archived notes"). A detail page uses the name of the item: a session uses
  `sessionLabel()` ("Session 3: The Sunken Keep"), a character uses its name or "Unnamed
  character", a note, entry, or skill uses its name. The campaign page uses the campaign name.
- Container: the campaign name for every page inside a campaign. A skill page uses "Skills",
  because a skill belongs to no campaign. A page outside a campaign has no container
  ("Campaigns", "Settings", "Your profile", "Sign in").
- Preview as player: put "Player preview" between the page and the campaign name, for example
  `Count Strahd · Player preview · Curse of Strahd · Atlas`. Use `PREVIEW_TITLE`.
- Do not put filters, search queries, sort order, page numbers, counts, or the active tab in a
  title. Only a change of page changes the title. The archived view is a page of its own.
- Error and empty states have titles too: "Session not found", "Invalid invitation", "Page not
  found", "Connection error". Use the `NotFound` component for a missing resource. It sets the
  title. Do not copy its markup into a route.
- How: call `usePageTitle(...parts)` from `apps/web/src/hooks/use-page-title.ts` in the component
  that renders the page. Pass names that the component reads from the query cache, not from the
  route loader, so a rename changes the tab at once. Do not use the route `head`: it runs once
  when the route loads. The root route keeps `Atlas` as the fallback for the first load.
- A route that only renders a shared component, such as `AuthForm` or `EntryPage`, leaves the call
  to that component. Add the route to `DELEGATES` in `apps/web/src/lib/page-title.test.ts`.
- `page-title.test.ts` fails for a route file that never calls `usePageTitle`. Fix the page, not
  the test.
- Check a new page in the browser with `scripts/browser get title`, including a rename on the
  page and the not-found case.

## Product rules and documentation

Do not use Notion. Do not read it, write to it, or keep tasks, plans, or decisions in it. Do not
use GitHub Issues or any other tracker. The repository is the only source of truth.

- Read the code, the tests, and `GLOSSARY.md` before you build.
- A rule the user gives you in chat is a decision. Apply it in the code and the tests. Name it in
  the commit message.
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
- Every rich-text field behaves the same: one editor, one image behavior, one autosave path.
  Do not build a variant with fewer features.

## Domain docs

Atlas is one app with one glossary: `GLOSSARY.md` at the repository root. Read it before work.
Use its terms in code and tests. When a new term is resolved, add it there.

## Runtime and dependency maintenance

- Keep these in step: `mise.toml`, the Dockerfiles, `docker-compose.yml`, the CI workflows, and the pnpm pin in `package.json`. This covers Node, pnpm, Elixir, Erlang, and PostgreSQL.
- Production runs on Coolify with Docker compose. Docker can be missing in an agent environment. Then report that container builds were not verified.
- The Docker builders pre-seed the `y_ex` and `vix` NIF caches. Both downloads worked with empty caches on the local host. Remove the workaround only after both container builds work without it (checked 2026-11-18).
- `tsrs` has no stable release for the oxlint type checker. Keep the beta until a stable release works (checked 2026-11-18).
- BlockNote pins `lib0` to an older RC. Rolldown pins the `@emnapi` WASM packages to an older beta. Babel uses prereleases of `gensync` and `@jridgewell/gen-mapping`. Recheck when the parent packages accept newer releases (checked 2026-11-18).
- Open audit findings (checked 2026-11-18):
  - `assent` 0.2.13 (critical, GHSA-9fr5-g44g-9526): Ash Authentication 4.15.1 requires Assent below 0.3.0. The dependency ships in the API, but Atlas does not configure Apple sign-in. Recheck when Ash Authentication allows the fixed release.
  - `minimatch` 10.2.6 (moderate, GHSA-g3hv-75wg-m249): shadcn and Stryker require 10.x. Recheck when both accept 11.0.1 or later. Build and test only.
  - `qs` 6.15.1 (moderate, GHSA-q8mj-m7cp-5q26, GHSA-x5fp-wj9c-mxmx, GHSA-4mjr-xmp4-gh2g, GHSA-6pq8-jhm2-2vcw): Stryker requires `typed-rest-client` 2.3.x, which pins `qs`. Recheck when that chain accepts 6.16.1 or later. Test only.
  - `picomatch` 2.3.2 and 4.0.7 (high, GHSA-fc5q-39xc-vjpf): no fixed release. The paths go through shadcn and the TanStack/Vite build tools, not the deployed SPA. Recheck when a fix ships.
