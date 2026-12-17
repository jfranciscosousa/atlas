# Runtime and dependency maintenance

## Runtime pins and deployment

Keep Node, pnpm, Elixir, Erlang, and PostgreSQL aligned across `mise.toml`, the
Dockerfiles, `docker-compose.yml`, CI, and the `package.json` runtime pins.

The repository documents Coolify with Docker Compose as the production deploy
path. If Docker is unavailable, report container builds as unverified.

## Workarounds and prereleases

Last checked 2026-12-17.

- The root and API Dockerfiles use `curl` to pre-seed the `y_ex` and `vix` NIF
  caches before `mix deps.compile`. This bypasses Erlang's HTTP client rejecting
  large GitHub redirect headers. Both packages still verify checksums. The
  release assets for `y_ex` 0.15.0 (NIF 2.15) and `vix` 0.46.0 (NIF 2.17) exist
  on GitHub for x86_64 and aarch64. Remove the workaround only after both
  container builds work without it. Docker is unavailable here, so this is untested.
- Keep `tsrs` `7.1.0-rc.5`, the newest release, until a stable release works with
  oxlint's type checker. No stable release exists yet.
- BlockNote `0.58.0` pins `lib0` to `1.0.0-rc.36`. `rc.37` exists, but only a
  BlockNote release can move it. Babel uses prereleases of `gensync` and
  `@jridgewell/gen-mapping`. Recheck when the parent packages accept stable releases.
- Hold `ash_typescript` at exactly `0.19.4` in `apps/api/mix.exs`. Version `0.20.1`
  adds `ash_rpc` and fails codegen: "returns an undeclared custom type,
  Atlas.RichText.Document". Fix: declare the type in the manifest `custom_types`,
  then move to `0.20.x`.
- Hold `bcrypt_elixir` at `3.3.2`. Version `4.0.0` conflicts with the `~> 3.0`
  requirement of `ash_authentication` and `ash_authentication_phoenix`.
- `pnpm-workspace.yaml` overrides `typed-rest-client` to `3.1.3` (Stryker requests
  `~2.3.0`, which pins a vulnerable `qs`) and `minimatch` under Stryker core to
  `11.0.10` (Stryker requests `~10.2.4`). Both are test-only. A Stryker dry run
  passes. Remove them when Stryker accepts patched versions of both. Keep
  `minimatch` below `11.0.15` until that release passes the pnpm minimum release
  age; do not add `minimumReleaseAgeExclude` entries.
- `mise install erlang@29.2` timed out while it built from source. Use the prebuilt
  OTP 29.2 build from builds.hex.pm if the build fails again.

## Open audit findings

Last checked 2026-12-17. pnpm: no findings. Hex: one finding. Dependabot alerts
are disabled (HTTP 403). `mix deps.audit` is unavailable.

- `assent` `0.2.13` (critical, [GHSA-9fr5-g44g-9526](https://github.com/advisories/GHSA-9fr5-g44g-9526)):
  Ash Authentication `4.15.4` requires Assent below `0.3.0`; the fix is in `0.3.2`.
  The dependency ships in the API, but Atlas does not configure Apple sign-in.
  Recheck when Ash Authentication allows Assent `0.3.2` or later. Decide whether
  to accept the residual risk before deploying.

## Verification on 2026-12-17

The update moved Node to `26.15.1` (fixes the critical `JSON.parse()` memory
corruption, CVE-2026-143945, in all earlier 26.x releases) and pnpm to `12.29.0`.
Erlang `29.2`, Elixir `1.20.5`, and PostgreSQL `18.7` are current. No migrations
or host settings changed. The `mise` global config outside this repository must
also use Node `26.15.1`.

- Passed: frozen pnpm and locked Hex installs, `pnpm run precommit`, 157 web tests,
  41 tooling tests, 676 API tests, 26 packaging tests (need `umask 022`), Stryker dry run.
- Unverified: container builds and Coolify settings. Docker is unavailable.
- Not run: mutation tests and hosted CI. No browser E2E suite exists.
