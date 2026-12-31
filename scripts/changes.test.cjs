const assert = require("node:assert/strict");
const { spawnSync } = require("node:child_process");
const { mkdirSync, mkdtempSync, rmSync, writeFileSync } = require("node:fs");
const { tmpdir } = require("node:os");
const { dirname, join } = require("node:path");
const { test } = require("node:test");

const {
  classifyPath,
  findRepeatedBlocks,
  formatPath,
  parseAddedLines,
  parseNameStatus,
  parseNumstat,
} = require("./changes");

const SCRIPT = join(__dirname, "changes");
const GIT_ENV = {
  ...process.env,
  GIT_CONFIG_NOSYSTEM: "1",
  GIT_CONFIG_GLOBAL: "/dev/null",
};

function git(cwd, ...args) {
  const result = spawnSync("git", args, { cwd, encoding: "utf8", env: GIT_ENV });
  assert.equal(result.status, 0, `git ${args.join(" ")} failed: ${result.stderr}`);
  return result.stdout;
}

function initRepo() {
  const root = mkdtempSync(join(tmpdir(), "atlas-changes-"));
  git(root, "init", "-q", "-b", "main");
  git(root, "config", "user.email", "test@example.com");
  git(root, "config", "user.name", "Test");
  git(root, "config", "commit.gpgsign", "false");
  git(root, "config", "core.autocrlf", "false");
  return root;
}

function write(root, path, content) {
  const absolute = join(root, path);
  mkdirSync(dirname(absolute), { recursive: true });
  writeFileSync(absolute, content);
}

function commit(root, message) {
  git(root, "add", "-A");
  git(root, "commit", "-qm", message);
}

test("line counts are read for binary files, renames and paths with tabs or newlines", () => {
  const output = Buffer.from(
    [
      "-\t-\timage.png\0",
      "2\t1\tsrc/app.ts\0",
      "3\t0\t\0src/old name.ts\0src/new\tname.ts\0",
      "1\t0\tsrc/line\nbreak.ts\0",
    ].join(""),
  );
  assert.deepEqual(parseNumstat(output), [
    { path: "image.png", oldPath: null, additions: null, deletions: null, binary: true },
    { path: "src/app.ts", oldPath: null, additions: 2, deletions: 1, binary: false },
    {
      path: "src/new\tname.ts",
      oldPath: "src/old name.ts",
      additions: 3,
      deletions: 0,
      binary: false,
    },
    { path: "src/line\nbreak.ts", oldPath: null, additions: 1, deletions: 0, binary: false },
  ]);
});

test("modified, deleted, renamed and odd paths keep their status", () => {
  const output = Buffer.from(
    [
      "M\0src/app.ts\0",
      "D\0src/gone.ts\0",
      "R100\0src/old name.ts\0src/new name.ts\0",
      "A\0src/line\nbreak.ts\0",
    ].join(""),
  );
  assert.deepEqual(parseNameStatus(output), [
    { status: "M", score: "", path: "src/app.ts", oldPath: null },
    { status: "D", score: "", path: "src/gone.ts", oldPath: null },
    { status: "R", score: "100", path: "src/new name.ts", oldPath: "src/old name.ts" },
    { status: "A", score: "", path: "src/line\nbreak.ts", oldPath: null },
  ]);
});

test("changed files count as production, tests, generated or other", () => {
  assert.equal(classifyPath("apps/web/src/session.tsx"), "production");
  assert.equal(classifyPath("apps/api/lib/atlas/notes.ex"), "production");
  assert.equal(classifyPath("scripts/changes"), "production");
  assert.equal(classifyPath("scripts/dev"), "production");
  assert.equal(classifyPath("apps/web/src/session.test.ts"), "tests");
  assert.equal(classifyPath("apps/api/test/atlas/note_test.exs"), "tests");
  assert.equal(classifyPath("pnpm-lock.yaml"), "generated");
  assert.equal(classifyPath("packages/api-client/src/ash_types.ts"), "generated");
  assert.equal(classifyPath("apps/web/src/routeTree.gen.ts"), "generated");
  assert.equal(classifyPath("README.md"), "other");
  assert.equal(classifyPath("package.json"), "other");
  assert.equal(classifyPath(".github/workflows/ci.yml"), "other");
});

test("paths that would break one-line output are quoted", () => {
  assert.equal(formatPath("src/app.ts"), "src/app.ts");
  assert.equal(formatPath("src/old name.ts"), '"src/old name.ts"');
  assert.equal(formatPath("src/line\nbreak.ts"), '"src/line\\nbreak.ts"');
  assert.equal(formatPath('src/quote"name.ts'), '"src/quote\\"name.ts"');
});

test("added lines keep their new-file line numbers, without patch headers", () => {
  const patch = [
    "diff --git a/src/app.ts b/src/app.ts",
    "--- a/src/app.ts",
    "+++ b/src/app.ts",
    "@@ -10,0 +10,2 @@",
    "+new",
    "+more",
    "\\ No newline at end of file",
    "@@ -30 +31 @@",
    "+last",
  ].join("\n");
  assert.deepEqual(parseAddedLines(patch), [
    {
      start: 10,
      lines: [
        { number: 10, text: "new" },
        { number: 11, text: "more" },
      ],
    },
    { start: 31, lines: [{ number: 31, text: "last" }] },
  ]);
});

test("repeated added blocks are reported, except in generated files", () => {
  const block = ["const alpha = 1;", "const beta = 2;", "const gamma = 3;", "const delta = 4;", "const epsilon = 5;", "const zeta = 6;"];
  const sources = [
    {
      path: "src/a.ts",
      category: "production",
      hunks: [{ start: 10, lines: block.map((text, index) => ({ number: 10 + index, text })) }],
    },
    {
      path: "src/b.ts",
      category: "tests",
      hunks: [{ start: 20, lines: block.map((text, index) => ({ number: 20 + index, text })) }],
    },
    {
      path: "packages/api-client/src/generated.ts",
      category: "generated",
      hunks: [{ start: 1, lines: block.map((text, index) => ({ number: 1 + index, text })) }],
    },
  ];
  const groups = findRepeatedBlocks(sources);
  assert.equal(groups.length, 1);
  assert.equal(groups[0].totalOccurrences, 2);
  assert.deepEqual(
    groups[0].occurrences.map(occurrence => `${occurrence.path}:${occurrence.start}`),
    ["src/a.ts:10", "src/b.ts:20"],
  );

});

test("short or trivial added blocks are not reported as repeated", () => {
  const sources = [
    {
      path: "src/a.ts",
      category: "production",
      hunks: [{ start: 1, lines: ["a", "b", "c"].map((text, index) => ({ number: index + 1, text })) }],
    },
    {
      path: "src/b.ts",
      category: "production",
      hunks: [{ start: 1, lines: ["a", "b", "c"].map((text, index) => ({ number: index + 1, text })) }],
    },
    {
      path: "src/c.ts",
      category: "production",
      hunks: [{ start: 1, lines: ["}", "}", "}", "}", "}", "}"].map((text, index) => ({ number: index + 1, text })) }],
    },
    {
      path: "src/d.ts",
      category: "production",
      hunks: [{ start: 1, lines: ["}", "}", "}", "}", "}", "}"].map((text, index) => ({ number: index + 1, text })) }],
    },
  ];
  assert.deepEqual(findRepeatedBlocks(sources), []);
});

test("scripts/changes summarizes staged, unstaged and untracked changes with odd files", t => {
  const root = initRepo();
  t.after(() => rmSync(root, { recursive: true, force: true }));

  const block = [
    "const alpha = 1;",
    "const beta = 2;",
    "const gamma = 3;",
    "const delta = 4;",
    "const epsilon = 5;",
    "const zeta = 6;",
  ].join("\n");
  const initialOldName = Array.from({ length: 10 }, (_, index) => `old line ${index + 1}`).join("\n") + "\n";

  write(root, "src/app.ts", "line 1\nline 2\nline 3\n");
  write(root, "src/old name.ts", initialOldName);
  write(root, "src/delete.ts", "gone 1\ngone 2\n");
  write(root, "src/other.ts", "other 1\nother 2\n");
  write(root, "src/binary.bin", "bin\0ary");
  write(root, "apps/web/src/app.test.ts", "test 1\ntest 2\n");
  write(root, "pnpm-lock.yaml", "lock 1\nlock 2\n");
  write(root, "packages/api-client/src/ash_types.ts", "generated 1\ngenerated 2\n");
  write(root, "README.md", "readme 1\nreadme 2\n");
  commit(root, "base");

  write(root, "src/app.ts", "line 1\nline 2\nline 3\n" + block + "\n");
  git(root, "mv", "src/old name.ts", "src/renamed name.ts");
  write(root, "src/renamed name.ts", "changed line 1\n" + initialOldName.split("\n").slice(1).join("\n"));
  rmSync(join(root, "src/delete.ts"));
  write(root, "src/binary.bin", "bin\0ary2");
  write(root, "apps/web/src/app.test.ts", "test 1\ntest 2\ntest 3\ntest 4\ntest 5\ntest 6\n");
  write(root, "pnpm-lock.yaml", "lock 1\nlock 2\nlock 3\n");
  write(root, "packages/api-client/src/ash_types.ts", "generated 1\ngenerated 2\n" + block + "\n");
  write(root, "README.md", "readme 1\nreadme 2\nreadme 3\n");
  git(root, "add", "-A");

  write(root, "src/other.ts", "other 1\nother 2\nother 3\n");
  write(root, "src/new feature.ts", block + "\n");
  write(root, "src/odd\nname.ts", "odd 1\nodd 2\n");
  write(root, "src/untracked.bin", "untracked\0binary");

  const result = spawnSync(process.execPath, [SCRIPT, "HEAD"], { cwd: root, encoding: "utf8" });
  assert.equal(result.status, 0, result.stderr);
  const output = result.stdout;

  assert.match(output, /^Diff summary against HEAD$/m);
  assert.match(output, /Working tree: 8 staged, 1 unstaged, 3 untracked/);
  assert.match(output, /^Handwritten production\s+6\s+/m);
  assert.match(output, /^Tests\s+1\s+/m);
  assert.match(output, /^Generated\s+2\s+/m);
  assert.match(output, /^Other\s+3\s+/m);
  assert.match(output, /^Total\s+12\s+/m);
  assert.match(output, /Largest changes/);
  assert.match(output, /src\/app\.ts \[production\]/);
  assert.match(output, /Binary files \(2\)/);
  assert.match(output, /src\/binary\.bin \[other\]/);
  assert.match(output, /src\/untracked\.bin \[other\]/);
  assert.match(output, /Renames \(1\)/);
  assert.match(output, /"src\/old name\.ts" -> "src\/renamed name\.ts" \[production\]/);
  assert.match(output, /Deleted \(1\)/);
  assert.match(output, /src\/delete\.ts \[production\]/);
  assert.ok(output.includes(JSON.stringify("src/odd\nname.ts")));
  assert.ok(output.includes(JSON.stringify("src/new feature.ts")));

  const duplication = output.slice(output.indexOf("Likely duplication"));
  assert.match(duplication, /2 occurrences:/);
  assert.match(duplication, /src\/app\.ts:4/);
  assert.ok(duplication.includes(`${JSON.stringify("src/new feature.ts")}:1`));
  assert.doesNotMatch(duplication, /ash_types|const alpha/);
});

test("scripts/changes compares with --base, and fails when the default base is missing", t => {
  const root = initRepo();
  t.after(() => rmSync(root, { recursive: true, force: true }));
  write(root, "src/app.ts", "line 1\n");
  commit(root, "base");

  const explicitBase = spawnSync(process.execPath, [SCRIPT, "--base", "HEAD"], { cwd: root, encoding: "utf8" });
  assert.equal(explicitBase.status, 0, explicitBase.stderr);
  assert.match(explicitBase.stdout, /^Diff summary against HEAD$/m);

  const defaultBase = spawnSync(process.execPath, [SCRIPT], { cwd: root, encoding: "utf8" });
  assert.equal(defaultBase.status, 1);
  assert.match(defaultBase.stderr, /cannot resolve base "origin\/master"/);
});

test("scripts/changes --help shows the usage", () => {
  const help = spawnSync(process.execPath, [SCRIPT, "--help"], { encoding: "utf8" });
  assert.equal(help.status, 0);
  assert.match(help.stdout, /Usage: scripts\/changes/);
});
