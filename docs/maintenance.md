# Runtime and dependency maintenance

## Runtime pins and deployment

Keep Node, pnpm, Elixir, Erlang, and PostgreSQL aligned across `mise.toml`, the
Dockerfiles, `docker-compose.yml`, CI, and the `package.json` runtime pins.

The repository documents Coolify with Docker Compose as the production deploy
path. If Docker is unavailable, report container builds as unverified.

## Workarounds and prereleases

Last checked 2026-12-10.

- The root and API Dockerfiles use `curl` to pre-seed the `y_ex` and `vix` NIF
  caches before `mix deps.compile`. This bypasses Erlang's HTTP client rejecting
  large GitHub redirect headers. Both packages still verify checksums. The
  release assets for `y_ex` 0.14.0 (NIF 2.15) and `vix` 0.44.1 (NIF 2.17) exist
  on GitHub. Remove the workaround only after both container builds work without it.
- Keep `tsrs` `7.1.0-rc.2` until a stable release works with oxlint's type
  checker. `7.1.0-rc.3` exists but is newer than the pnpm minimum release age.
  Move to it after that age passes.
- BlockNote pins `lib0` to `1.0.0-rc.36`. Rolldown pins the `@emnapi` WASM packages
  to an older beta. Babel uses prereleases of `gensync` and
  `@jridgewell/gen-mapping`. Recheck when the parent packages accept stable releases.
- `mise install erlang@29.2` timed out while it built from source. Use the prebuilt
  OTP 29.2 build from builds.hex.pm if the build fails again.

## Open audit findings

Last checked 2026-12-10. Hex went from three findings to one: `idna` and `phoenix`
are fixed. pnpm went from nine findings to six moderate ones. Dependabot alerts
are disabled (HTTP 403). `mix deps.audit` is unavailable.

- `assent` `0.2.13` (critical, [GHSA-9fr5-g44g-9526](https://github.com/advisories/GHSA-9fr5-g44g-9526)):
  Ash Authentication `4.15.3` requires Assent below `0.3.0`; the fix is in `0.3.2`.
  The dependency ships in the API, but Atlas does not configure Apple sign-in.
  Recheck when Ash Authentication allows Assent `0.3.2` or later. Decide whether
  to accept the residual risk before deploying.
- `minimatch` `10.2.6` (moderate, [GHSA-g3hv-75wg-m249](https://github.com/advisories/GHSA-g3hv-75wg-m249),
  [GHSA-c859-jr93-m5j4](https://github.com/advisories/GHSA-c859-jr93-m5j4)):
  Stryker `10.1.1` requires `~10.2.4`. Recheck when Stryker accepts `11.0.8` or later.
  Test only.
- `qs` `6.15.1` (moderate, four advisories, fixed in `6.16.1`): `typed-rest-client`
  `2.3.1` pins `qs` exactly. Recheck when it accepts `6.16.1` or later. Test only.

## Verification on 2026-12-10

The update moved Node to `26.15.0`, pnpm to `12.28.0`, Erlang to `29.2`, and
Nginx to `1.30.9`. Elixir `1.20.5` and PostgreSQL `18.7` are current. No
migrations or host settings changed. `cross-spawn` advisories are gone.

- Passed: frozen pnpm and locked Hex installs, `pnpm run precommit`, 145 web
  tests, 5 tooling tests, 26 packaging tests, 677 API tests, 36 migrations.
- Unverified: container builds and Coolify settings. Docker is unavailable.
- Not run: mutation tests and hosted CI. No browser E2E suite exists.
