# Runtime and dependency maintenance

## Runtime pins and deployment

Keep Node, pnpm, Elixir, Erlang, and PostgreSQL aligned across `mise.toml`, the
Dockerfile, `docker-compose.yml`, CI, and the `package.json` runtime pins. The
Dockerfile pins each base image by tag and digest. Change both together.

Production runs on Coolify in Docker Image mode. After the tests and the image
publish pass on `master`, `.github/workflows/image.yml` pins the image digest and
deploys it with `scripts/coolify-deploy.cjs`. The job needs the
`COOLIFY_API_TOKEN` secret in the `production` GitHub environment, which only
accepts `master`. If Docker is unavailable, report container
builds as unverified.

The deploy job connects with Tailscale. It needs the `TS_OAUTH_CLIENT_ID` and `TS_AUDIENCE` secrets in the `production` environment.

## Workarounds and prereleases

Last checked 2026-12-31.

- The Dockerfile uses `curl` to pre-seed the `y_ex` and `vix` NIF caches. This
  bypasses Erlang's HTTP client rejecting large GitHub redirect headers. Both
  packages verify checksums. The `y_ex` 0.16.0 release has NIF 2.15 assets for
  x86_64 and aarch64, and the x86_64 download passed outside Docker. Keep the
  workaround until the container builds from an empty cache without it.
- Keep `tsrs` at `7.1.0` until `7.1.1` passes the release-age policy. Removed all
  nine exclusions for `7.1.0`. Oxlint still needs a type-aware linter executable;
  TypeScript `7.1.2` alone does not provide it.
- BlockNote `0.59.0` still pins `lib0` to `1.0.0-rc.36`. `rc.37` exists, but
  BlockNote must update its pin. Babel still uses prereleases of `gensync` and
  `@jridgewell/gen-mapping`. Recheck when the parent packages accept stable releases.
- Hold `ash_typescript` at exactly `0.19.4` in `apps/api/mix.exs`. Version `0.20.1`
  adds `ash_rpc` and fails codegen: "returns an undeclared custom type,
  Atlas.RichText.Document". A `scalar` entry in the manifest `custom_types` does not
  fix it: the type has `storage_type :map`, so 0.20 treats it as map-like and needs
  declared fields, but its value is a block array. Fix: give the type a storage type
  that matches its value, or a field model that 0.20 accepts. Then move to `0.20.x`
  and remove `type_mapping_overrides` and `input_field_formatter` from
  `config/config.exs`. A codegen dry run reproduced the error on 2026-12-31.
- Hold `bcrypt_elixir` at `3.3.2`. Version `4.0.0` conflicts with the `~> 3.0`
  requirement of `ash_authentication` and `ash_authentication_phoenix`.
- `pnpm-workspace.yaml` overrides `typed-rest-client` to `3.1.3` (Stryker requests
  `~2.3.0`, which resolves to a package that pins vulnerable `qs` `6.15.1`) and
  `minimatch` under Stryker core to `11.0.31` (Stryker requests `~10.2.4`). Both
  are test-only. With Stryker `10.3.0`, removing the overrides restores four `qs`
  and two `minimatch` advisories. A Stryker dry run passes with both overrides.
  Remove them when Stryker accepts patched versions. Do not add release-age
  exclusions for them.
- `mise install erlang@29.2.1` timed out during the source build. The prebuilt
  Ubuntu 24.04 archive from `builds.hex.pm` worked on Debian 13. Use `mise link`
  to register a prebuilt installation if the local build times out again.

## Open audit findings

Last checked 2026-12-31. pnpm: no findings. Hex: one finding. Dependabot alerts
are disabled (HTTP 403). `mix deps.audit` is unavailable.

- `assent` `0.2.13` (critical, [GHSA-9fr5-g44g-9526](https://github.com/advisories/GHSA-9fr5-g44g-9526)):
  Ash Authentication `4.15.4` requires Assent below `0.3.0`; the fix is in `0.3.2`.
  The dependency ships in the API, but Atlas does not use Apple sign-in, so the
  advisory is not reachable. The owner accepted this on 2026-12-18. Recheck when
  Ash Authentication allows Assent `0.3.2` or later, and when Atlas adds Apple sign-in.

## Verification on 2026-12-31

The update moved pnpm to `12.31.0` and Erlang to `29.2.1`, including the Docker
image pins. Node `26.15.1`, Elixir `1.20.5`, and PostgreSQL `18.7` remain current
for their major versions. PostgreSQL 19.0 needs a separate data migration plan.
GitHub Actions are at their latest major versions. No migration files or host
settings changed. The global `mise` config must also use Node `26.15.1`.

- Passed locally: frozen pnpm install, `pnpm run precommit`, 154 web tests, and
  123 focused API tests, and the Stryker dry run (153 tests; no mutations executed).
- PR CI runs the API and web suites, builds the Docker image without publishing
  it, and starts the stack with local PostgreSQL. There is no hosted preview or
  browser E2E suite. The `production` environment and release workflow accept
  `master` only. Coolify uses Docker Image mode, not a branch deploy.
