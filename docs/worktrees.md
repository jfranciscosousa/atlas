# Worktree operations

Read this before you create or clean up a worktree, start or stop PostgreSQL or the dev servers,
or run a worktree script.

## Setup

A worktree has its own databases, `atlas_dev_<slug>` and `atlas_test_<slug>`. `scripts/worktree-setup`
creates them and copies built dependencies from the main checkout. T3 Code runs it on worktree
creation (`t3.json`).

Run `scripts/worktree-setup` yourself when `deps` is missing or a mix task fails on an unknown
dependency. It prints one line per step and keeps the full output in a log file. Give it a timeout
of at least 600 s. Do not pass `--skip-refresh` unless you are offline.

Setup is safe: it calls `scripts/refresh-main`, which fast-forwards the main checkout only when it
is clean and on `master`, and builds its dependencies. `scripts/refresh-main` is also safe to run
alone. Never run Mix in the main checkout: the timer owns its builds.

`scripts/worktree-doctor` checks that the worktree is ready and prints the fix for each failure.

## Databases

PostgreSQL runs as the systemd user service `atlas-postgres` (`mise run db:install` sets it up;
`scripts/db-service status` checks it). One PostgreSQL server on port 5432 holds all worktree
databases.

Never start the server with `pg_ctl` from your shell: it stops when your session ends. Never run
`initdb`, or delete a data directory. If the server is down, run `mise run db:start`.

The root `AGENTS.md` gives the migration rule and the database name to use.

## Refresh timer

A systemd user timer runs `scripts/refresh-main --warm` every 15 minutes. It updates the main
checkout and, when `master` has a new commit, compiles dev and test, so new worktrees copy a current
build. When the last warm commit is still current, it stops after the fetch. To force a full run, delete
`.git/atlas-warm-head` in the main checkout.

- Install it with `mise run refresh:install`.
- Check it with `scripts/refresh-service status`.
- Run it now with `scripts/refresh-service run`.

## Dev servers

Start both servers with `scripts/dev --detach`. They run as a systemd user service, so they survive
the end of your shell. `scripts/dev status|logs|stop` act on this worktree only.

Never use `pkill`, `killall`, or `nohup` for the servers: `pkill -f` kills other worktrees' servers
and your own shell.

`pnpm run dev` runs them in the foreground. A worktree gets its own ports (web 3100-3499, API
4100-4499) from its directory name; the main checkout keeps 3000 and 4000. The script prints the
URLs.

## Cleanup

`scripts/worktree-prune` lists the databases of deleted worktrees; `--force` drops them.

`scripts/worktree-cleanup` does not run by itself. Run it by hand. It removes old, clean, fully
merged worktrees and prunes; it only lists them unless you pass `--force`.
