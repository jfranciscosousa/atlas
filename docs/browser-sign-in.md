# Browser and sign-in

Read this before a manual or browser check, or before you open a local page or sign in.

## Browser

Use `scripts/browser` instead of `agent-browser`. It gives each worktree its own browser session,
so agents in different worktrees do not share tabs or cookies. Never run `agent-browser close --all`.

Before `open` and `auth login` on a local URL, it checks the web server, the API, and the database,
and names the fault. Read that message before you retry a sign-in.

## Sign in

Use the dev account `agent@example.com` / `dev-password-123`. Worktree setup creates it in every
worktree database. `mix atlas.dev_user [EMAIL]` creates or confirms any account without the
confirmation email. It does not run in production.

Save an auth profile once, then sign in with the URL of the dev server you started:

```sh
printf %s dev-password-123 | scripts/browser auth save atlas-dev --url http://localhost:3000/sign-in --username agent@example.com --password-stdin
scripts/browser auth login atlas-dev --url <web URL from pnpm run dev>/sign-in
```
