# Runtime and dependency maintenance

## Runtime pins and deployment

Keep Node, pnpm, Elixir, Erlang, and PostgreSQL aligned across `mise.toml`, the
Dockerfiles, `docker-compose.yml`, CI, and the `package.json` runtime pins.

Production runs on Coolify in Docker Image mode. After the tests and the image
publish pass on `master`, `.github/workflows/image.yml` pins the image digest and
deploys it with `scripts/coolify-deploy.cjs`. The job needs the
`COOLIFY_API_TOKEN` secret in the `production` GitHub environment, which only
accepts `master`. If Docker is unavailable, report container
builds as unverified.

The deploy job joins the tailnet as `tag:ci`, which can reach only Coolify on
port 443. It uses a Tailscale OpenID Connect credential for the `production`
environment, with the `TS_OAUTH_CLIENT_ID` and `TS_AUDIENCE` environment
variables. Coolify **Allowed IPs** must include `100.64.0.0/10`.

## Workarounds and prereleases

Last checked 2026-12-18.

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
  Atlas.RichText.Document". A `scalar` entry in the manifest `custom_types` does not
  fix it: the type has `storage_type :map`, so 0.20 treats it as map-like and needs
  declared fields, but its value is a block array. Fix: give the type a storage type
  that matches its value, or a field model that 0.20 accepts. Then move to `0.20.x`
  and remove `type_mapping_overrides` and `input_field_formatter` from
  `config/config.exs`. Retested 2026-12-18.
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

Last checked 2026-12-18. pnpm: no findings. Hex: one finding. Dependabot alerts
are disabled (HTTP 403). `mix deps.audit` is unavailable.

- `assent` `0.2.13` (critical, [GHSA-9fr5-g44g-9526](https://github.com/advisories/GHSA-9fr5-g44g-9526)):
  Ash Authentication `4.15.4` requires Assent below `0.3.0`; the fix is in `0.3.2`.
  The dependency ships in the API, but Atlas does not use Apple sign-in, so the
  advisory is not reachable. The owner accepted this on 2026-12-18. Recheck when
  Ash Authentication allows Assent `0.3.2` or later, and when Atlas adds Apple sign-in.

## Verification on 2026-12-18

The update moved pnpm to `12.30.1` and updated `@tanstack/react-query` and
`lucide-react`. Node `26.15.1`, Erlang `29.2`, Elixir `1.20.5`, and PostgreSQL
`18.7` are current for their majors. PostgreSQL 19.0 exists; a major move needs a
data migration plan. CI actions are at the latest majors. No migrations or host
settings changed. The `mise` global config outside this repository must also use
Node `26.15.1`.

- Passed: frozen pnpm install, `pnpm run precommit`, 157 web tests.
- Unverified: container builds and Coolify settings. Docker is unavailable.
- Not run locally: API tests, mutation tests. Hosted CI covers the API tests.
  No browser E2E suite exists.
