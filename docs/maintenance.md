# Runtime and dependency maintenance

## Runtime pins and deployment

Keep Node, pnpm, Elixir, Erlang, and PostgreSQL aligned across `mise.toml`, the
Dockerfiles, `docker-compose.yml`, CI, and the `package.json` runtime pins.

The repository documents Coolify with Docker Compose as the production deploy
path. If Docker is unavailable, report container builds as unverified.

## Workarounds and prereleases

Last checked 2026-11-18.

- The root and API Dockerfiles use `curl` to pre-seed the `y_ex` and `vix` NIF
  caches before `mix deps.compile`. This bypasses Erlang's HTTP client rejecting
  large GitHub redirect headers. Both packages still verify checksums. Both
  downloads worked locally with empty caches. Remove the workaround only after
  both container builds work without it.
- Keep `tsrs` `0.25.0-ts7.1.0-beta` until a stable release works with oxlint's type
  checker.
- BlockNote pins `lib0` to an older RC. Rolldown pins the `@emnapi` WASM packages
  to an older beta. Babel uses prereleases of `gensync` and
  `@jridgewell/gen-mapping`. Recheck when the parent packages accept newer releases.

## Open audit findings

Last checked 2026-11-18. Hex went from two findings to one after Plug `1.20.4`
fixed the multipart advisory. pnpm still reported six findings. `deepmerge`
remains installed, but the audit no longer reported its previous advisory.
Dependabot alerts were disabled (HTTP 403). `mix deps.audit` was unavailable.

- `assent` `0.2.13` (critical, [GHSA-9fr5-g44g-9526](https://github.com/advisories/GHSA-9fr5-g44g-9526)):
  Ash Authentication `4.15.3` requires Assent below `0.3.0`; the fix is in `0.3.2`. The dependency ships
  in the API, but Atlas does not configure Apple sign-in. Recheck when Ash
  Authentication allows Assent `0.3.2` or later. Decide whether to accept the
  residual risk before deploying.
- `idna` `7.1.0` (medium, EEF-CVE-2026-117678): the fix is in `8.0.0`. Swoosh and
  another dependency require Idna below `8.0.0`. Recheck when they accept `8.0.0`.
- `minimatch` `10.2.6` (moderate, [GHSA-g3hv-75wg-m249](https://github.com/advisories/GHSA-g3hv-75wg-m249)):
  shadcn and Stryker require `10.x`. Recheck when both accept `11.0.1` or later.
  Build and test only.
- `qs` `6.15.1` (moderate, [GHSA-q8mj-m7cp-5q26](https://github.com/advisories/GHSA-q8mj-m7cp-5q26),
  [GHSA-x5fp-wj9c-mxmx](https://github.com/advisories/GHSA-x5fp-wj9c-mxmx),
  [GHSA-4mjr-xmp4-gh2g](https://github.com/advisories/GHSA-4mjr-xmp4-gh2g),
  [GHSA-6pq8-jhm2-2vcw](https://github.com/advisories/GHSA-6pq8-jhm2-2vcw)):
  Stryker requires `typed-rest-client` `2.3.x`, which pins `qs`. Recheck when that
  chain accepts `6.16.1` or later. Test only.
- `picomatch` `2.3.2` and `4.0.7` (high, [GHSA-fc5q-39xc-vjpf](https://github.com/advisories/GHSA-fc5q-39xc-vjpf)):
  No fixed release. The paths go through shadcn and TanStack/Vite build tools,
  not the deployed SPA. pnpm's production-only audit still sees the TanStack/Vite
  paths. Recheck when a fix ships.

## Verification on 2026-11-18

The update pinned Node `26.13.1`, pnpm `12.21.0`, and PostgreSQL `18.7`. Elixir,
Erlang, and CI action majors were already current. The update moved shadcn to
build dependencies. No migrations or host settings changed.

- Passed: frozen pnpm and locked Hex installs, formatting, lint, type check, web
  build, local API release build, 669 API tests, 142 web tests, 5 tooling tests,
  26 packaging tests, and all 35 migrations. The packaging tests ran with
  `umask 022`. The isolated test databases were dropped.
- Unverified: container builds and PostgreSQL `18.7` server behavior. Docker was
  unavailable, and local checks used the unchanged shared `18.6` server.
- Not run: mutation tests and hosted CI. No browser E2E suite was found.
