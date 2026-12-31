const assert = require("node:assert/strict");
const { execFileSync, spawnSync } = require("node:child_process");
const { chmodSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } = require("node:fs");
const { tmpdir } = require("node:os");
const { dirname, join } = require("node:path");
const { afterEach, test } = require("node:test");

const check = require("./check");

const checkPath = join(__dirname, "check");
const repoRoot = join(__dirname, "..");
const temps = [];

afterEach(() => {
  while (temps.length > 0) rmSync(temps.pop(), { recursive: true, force: true });
});

function tempRepo() {
  const dir = mkdtempSync(join(tmpdir(), "atlas-check-"));
  temps.push(dir);
  execFileSync("git", ["init", "-q", "-b", "main"], { cwd: dir });
  execFileSync("git", ["config", "user.email", "test@example.com"], { cwd: dir });
  execFileSync("git", ["config", "user.name", "Test"], { cwd: dir });
  execFileSync("git", ["config", "commit.gpgsign", "false"], { cwd: dir });
  return dir;
}

function write(dir, path, content = "") {
  const target = join(dir, path);
  mkdirSync(dirname(target), { recursive: true });
  writeFileSync(target, content);
}

function commit(dir, message) {
  execFileSync("git", ["add", "-A"], { cwd: dir });
  execFileSync("git", ["commit", "-qm", message], { cwd: dir });
}

function publishBase(dir) {
  commit(dir, "base");
  execFileSync("git", ["update-ref", "refs/remotes/origin/master", "HEAD"], { cwd: dir });
}

function runCheck(dir, ...args) {
  return spawnSync(process.execPath, [checkPath, ...args], { cwd: dir, encoding: "utf8" });
}

test("changed files keep their status, and a rename keeps both paths", () => {
  assert.deepEqual(check.parseNameStatus("M\0a\0A\0b\0D\0c\0R100\0old\0new\0"), [
    { status: "M", path: "a" },
    { status: "A", path: "b" },
    { status: "D", path: "c" },
    { status: "R", from: "old", to: "new" },
  ]);
});

test("each changed file belongs to a repository surface", () => {
  assert.equal(check.classifyPath("apps/api/lib/atlas/search.ex"), "api");
  assert.equal(check.classifyPath("apps/web/src/lib/rpc.ts"), "web");
  assert.equal(check.classifyPath("packages/api-client/src/ash_rpc.ts"), "api-client");
  assert.equal(check.classifyPath("scripts/check"), "tooling");
  assert.equal(check.classifyPath(".github/workflows/tests.yml"), "ci");
  assert.equal(check.classifyPath("docs/maintenance.md"), "docs");
  assert.equal(check.classifyPath("GLOSSARY.md"), "docs");
  assert.equal(check.classifyPath("Dockerfile"), "unknown");
});

test("API-only changes select the API precommit; anything else falls back to root", () => {
  const api = check.choosePrecommit(new Set(["api"]));
  assert.equal(api.display, "cd apps/api && mix precommit");
  assert.equal(api.cwd, "apps/api");

  for (const surfaces of [
    new Set(["api", "web"]),
    new Set(["web"]),
    new Set(["tooling"]),
    new Set(["docs"]),
    new Set(["unknown"]),
  ]) {
    const plan = check.choosePrecommit(surfaces);
    assert.equal(plan.display, "pnpm run precommit");
    assert.equal(plan.cwd, ".");
  }

  assert.match(check.choosePrecommit(new Set(["unknown"])).reason, /Unknown or mixed/);
  assert.match(check.choosePrecommit(new Set(["api", "web"])).reason, /Unknown or mixed/);
  assert.equal(check.choosePrecommit(new Set()), null);
});

test("each source file maps to its focused test file", () => {
  assert.equal(check.apiTestFor("apps/api/lib/atlas/search.ex"), "apps/api/test/atlas/search_test.exs");
  assert.equal(check.webTestFor("apps/web/src/lib/rpc.ts"), "apps/web/src/lib/rpc.test.ts");
  assert.equal(check.webTestFor("apps/web/src/lib/rpc.tsx"), "apps/web/src/lib/rpc.test.tsx");
  assert.equal(check.scriptTestFor("scripts/check"), "scripts/check.test.cjs");
  assert.equal(check.scriptTestFor("scripts/api-inspect.cjs"), "scripts/api-inspect.test.cjs");
});

test("existing focused tests are recommended, and stale API tests when none matches", () => {
  const { commands, unmatchedWeb } = check.recommendTests(
    [
      { status: "M", path: "apps/api/test/atlas/search/match_test.exs" },
      { status: "M", path: "apps/api/lib/atlas/search.ex" },
      { status: "M", path: "apps/web/src/lib/rpc.ts" },
      { status: "M", path: "apps/web/src/routes/notes.tsx" },
      { status: "M", path: "scripts/api-inspect.cjs" },
    ],
    repoRoot,
  );

  assert.deepEqual(commands, [
    "(cd apps/api && mix test --stale)",
    "(cd apps/api && mix test test/atlas/search/match_test.exs)",
    "node --test scripts/api-inspect.test.cjs",
    "pnpm --filter @atlas/web exec vitest run src/lib/rpc.test.ts",
  ]);
  assert.deepEqual(unmatchedWeb, ["apps/web/src/routes/notes.tsx"]);
});

test("renames use the destination path and deletions fall back to stale tests", () => {
  const renamed = check.recommendTests(
    [{ status: "R", from: "apps/web/src/lib/old.ts", to: "apps/web/src/lib/rpc.ts" }],
    repoRoot,
  );
  assert.deepEqual(renamed.commands, [
    "pnpm --filter @atlas/web exec vitest run src/lib/rpc.test.ts",
  ]);

  const deleted = check.recommendTests(
    [{ status: "D", path: "apps/api/lib/atlas/search.ex" }],
    repoRoot,
  );
  assert.deepEqual(deleted.commands, ["(cd apps/api && mix test --stale)"]);
});

test("a test path with a route parameter is quoted for the shell", () => {
  const dir = tempRepo();
  write(dir, "README.md");
  publishBase(dir);
  write(dir, "apps/web/src/routes/$id.test.tsx");
  const result = runCheck(dir, "--dry-run");
  assert.ok(result.stdout.includes("vitest run 'src/routes/$id.test.tsx'"));
});

test("API files that stale tests cannot see are listed for a manual choice", () => {
  const dir = tempRepo();
  write(dir, "README.md");
  publishBase(dir);
  write(dir, "apps/api/config/test.exs");
  const result = runCheck(dir, "--dry-run");
  assert.match(result.stdout, /Choose API tests manually.*\n  apps\/api\/config\/test.exs/);
});

test("the exit status of a check command is passed on", () => {
  assert.equal(check.runCommand(process.execPath, ["-e", "process.exit(0)"], process.cwd()), 0);
  assert.equal(check.runCommand(process.execPath, ["-e", "process.exit(7)"], process.cwd()), 7);
});

test("help works outside a Git repository", () => {
  const dir = mkdtempSync(join(tmpdir(), "atlas-check-help-"));
  temps.push(dir);
  const result = runCheck(dir, "--help");
  assert.equal(result.status, 0);
  assert.match(result.stdout, /Usage: scripts\/check/);
});

test("unknown options fail", () => {
  const result = runCheck(repoRoot, "--nope");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /Unknown option: --nope/);
});

test("dry run detects API-only changes and selects mix precommit", () => {
  const dir = tempRepo();
  write(dir, "apps/api/lib/a.ex", "defmodule A do\nend\n");
  publishBase(dir);
  write(dir, "apps/api/lib/a.ex", "defmodule A do\n  def a, do: 1\nend\n");

  const result = runCheck(dir, "--dry-run");
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /Surfaces: api/);
  assert.match(result.stdout, /Precommit: cd apps\/api && mix precommit/);
  assert.match(result.stdout, /mix test --stale/);
  assert.match(result.stdout, /Dry run: precommit not run/);
});

test("dry run detects untracked, deleted and renamed files and falls back to root", () => {
  const dir = tempRepo();
  write(dir, "apps/api/lib/a.ex", "defmodule A do\nend\n");
  write(dir, "apps/web/src/lib/b.ts", "export const b = 1;\n");
  write(dir, "scripts/foo.cjs", "module.exports = 1;\n");
  write(dir, "docs/readme.md", "readme\n");
  publishBase(dir);

  write(dir, "apps/api/lib/a.ex", "defmodule A do\n  def a, do: 1\nend\n");
  write(dir, "apps/web/src/lib/new.ts", "export const fresh = 1;\n");
  execFileSync("git", ["mv", "scripts/foo.cjs", "scripts/bar.cjs"], { cwd: dir });
  rmSync(join(dir, "docs/readme.md"));

  const result = runCheck(dir, "--dry-run");
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /Surfaces: api, docs, tooling, web/);
  assert.match(result.stdout, /A apps\/web\/src\/lib\/new\.ts/);
  assert.match(result.stdout, /D docs\/readme\.md/);
  assert.match(result.stdout, /R scripts\/foo\.cjs -> scripts\/bar\.cjs/);
  assert.match(result.stdout, /Precommit: pnpm run precommit/);
  assert.match(result.stdout, /No direct web test for:[\s\S]*apps\/web\/src\/lib\/new\.ts/);
});

test("dry run reports when the branch has no changes", () => {
  const dir = tempRepo();
  write(dir, "apps/api/lib/a.ex", "defmodule A do\nend\n");
  publishBase(dir);

  const result = runCheck(dir, "--dry-run");
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /No changes since/);
});

test("dry run explains a missing origin/master", () => {
  const dir = tempRepo();
  write(dir, "README.md", "readme\n");
  commit(dir, "base");

  const result = runCheck(dir, "--dry-run");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /Cannot find origin\/master/);
});

test("the precommit does not run in the main checkout", () => {
  const dir = tempRepo();
  write(dir, "README.md", "base\n");
  publishBase(dir);
  write(dir, "README.md", "changed\n");
  assert.match(runCheck(dir).stderr, /linked worktree/);
});

test("the script returns the precommit exit status", () => {
  const dir = tempRepo();
  write(dir, "README.md", "base\n");
  publishBase(dir);
  const worktree = join(dir, "linked");
  execFileSync("git", ["worktree", "add", "-q", "--detach", worktree], { cwd: dir });
  write(worktree, "README.md", "changed\n");

  const bin = join(dir, "bin");
  write(dir, "bin/pnpm", "#!/usr/bin/env node\nprocess.exit(9);\n");
  chmodSync(join(bin, "pnpm"), 0o755);

  const result = spawnSync(process.execPath, [checkPath], {
    cwd: worktree,
    encoding: "utf8",
    env: { ...process.env, PATH: `${bin}:${process.env.PATH}` },
  });
  assert.equal(result.status, 9, result.stderr);
});
