#!/usr/bin/env node
const { execFileSync } = require("node:child_process");
const { lstatSync, readFileSync, readlinkSync } = require("node:fs");
const { extname, join } = require("node:path");

const DEFAULT_BASE = "origin/master";
const DUPLICATE_BLOCK_LINES = 6;
const MAX_DUPLICATE_GROUPS = 10;
const MAX_DUPLICATE_OCCURRENCES = 5;
const MAX_LARGEST_CHANGES = 10;
const MAX_LISTED_FILES = 20;
const MAX_PREVIEW_LINES = 3;
const MAX_PREVIEW_COLUMNS = 120;
const CATEGORY_ORDER = ["production", "tests", "generated", "other"];
const CATEGORY_LABELS = {
  production: "Handwritten production",
  tests: "Tests",
  generated: "Generated",
  other: "Other",
  total: "Total",
};

const USAGE = `Usage: scripts/diff-summary [base]

Print a read-only summary of the changes between the merge base of base and HEAD,
the index, the working tree, and untracked files.

Arguments:
  base                  Ref to compare against. Default: ${DEFAULT_BASE}.

Options:
  --base <ref>          Same as the positional base.
  -h, --help            Show this help.

The summary separates handwritten production, tests, generated, and other files.
It gives added and deleted line counts, the largest changes, and flags repeated
blocks of added lines in files that are not generated.`;

class UsageError extends Error {}

function execGit(cwd, args, { allowFailure = false } = {}) {
  try {
    return execFileSync("git", args, {
      cwd,
      encoding: "buffer",
      maxBuffer: 64 * 1024 * 1024,
      stdio: ["ignore", "pipe", "pipe"],
    });
  } catch (error) {
    if (allowFailure) return null;
    const stderr = error.stderr ? error.stderr.toString("utf8").trim() : "";
    throw new Error(stderr || `git ${args.join(" ")} failed`);
  }
}

function gitText(git, args, options) {
  const output = git(args, options);
  return output === null ? null : output.toString("utf8");
}

function parseNulPaths(buffer) {
  return buffer
    .toString("utf8")
    .split("\0")
    .filter(Boolean);
}

function parseNumstat(buffer) {
  const tokens = buffer.toString("utf8").split("\0");
  const records = [];
  for (let index = 0; index < tokens.length; index++) {
    const token = tokens[index];
    if (token === "") continue;
    const firstTab = token.indexOf("\t");
    const secondTab = firstTab < 0 ? -1 : token.indexOf("\t", firstTab + 1);
    if (firstTab < 0 || secondTab < 0) {
      throw new Error(`Cannot parse git diff --numstat output: ${JSON.stringify(token)}`);
    }
    const added = token.slice(0, firstTab);
    const deleted = token.slice(firstTab + 1, secondTab);
    let path = token.slice(secondTab + 1);
    let oldPath = null;
    if (path === "") {
      oldPath = tokens[++index];
      path = tokens[++index];
      if (oldPath === undefined || path === undefined) {
        throw new Error("Cannot parse git diff --numstat rename output");
      }
    }
    const binary = added === "-" || deleted === "-";
    records.push({
      path,
      oldPath,
      additions: binary ? null : Number(added),
      deletions: binary ? null : Number(deleted),
      binary,
    });
  }
  return records;
}

function parseNameStatus(buffer) {
  const tokens = buffer.toString("utf8").split("\0");
  const records = [];
  for (let index = 0; index < tokens.length; index++) {
    const token = tokens[index];
    if (token === "") continue;
    const status = token[0];
    const firstPath = tokens[++index];
    if (firstPath === undefined) throw new Error("Cannot parse git diff --name-status output");
    let path = firstPath;
    let oldPath = null;
    if (status === "R" || status === "C") {
      oldPath = firstPath;
      path = tokens[++index];
      if (path === undefined) throw new Error("Cannot parse git diff --name-status rename output");
    }
    records.push({ status, score: token.slice(1), path, oldPath });
  }
  return records;
}

const GENERATED_BASENAMES = new Set([
  "pnpm-lock.yaml",
  "package-lock.json",
  "yarn.lock",
  "mix.lock",
  "Cargo.lock",
  "go.sum",
  "composer.lock",
  "Gemfile.lock",
  "poetry.lock",
  "uv.lock",
  "skills-lock.json",
]);
const GENERATED_DIRECTORIES = new Set([
  "node_modules",
  "dist",
  "build",
  "_build",
  "deps",
  "coverage",
  "target",
  "__generated__",
  "generated",
]);
const PRODUCTION_EXTENSIONS = new Set([
  ".ts",
  ".tsx",
  ".js",
  ".jsx",
  ".mjs",
  ".cjs",
  ".ex",
  ".exs",
  ".heex",
  ".eex",
  ".css",
  ".scss",
  ".html",
  ".sql",
  ".sh",
  ".bash",
  ".zsh",
]);

function isGenerated(path) {
  const parts = path.split("/");
  const base = parts[parts.length - 1];
  if (GENERATED_BASENAMES.has(base)) return true;
  if (path === "packages/api-client/src" || path.startsWith("packages/api-client/src/")) return true;
  if (parts.some(part => GENERATED_DIRECTORIES.has(part))) return true;
  if (path.startsWith("apps/api/priv/static/")) return true;
  if (/\.(gen|generated)\.[^/]+$/.test(base)) return true;
  if (/\.min\.(js|css)$/.test(base)) return true;
  return false;
}

function isTest(path) {
  const parts = path.split("/");
  if (parts.some(part => ["test", "tests", "__tests__", "spec", "specs"].includes(part))) return true;
  return /\.(test|spec)\.[^/]+$/.test(path);
}

function isProduction(path) {
  if (/(^|\/)config\//.test(path)) return false;
  const extension = extname(path).toLowerCase();
  if (PRODUCTION_EXTENSIONS.has(extension)) return true;
  if (path.startsWith("scripts/") && extension === "") return true;
  return false;
}

function classifyPath(path) {
  if (isGenerated(path)) return "generated";
  if (isTest(path)) return "tests";
  if (isProduction(path)) return "production";
  return "other";
}

function formatPath(path) {
  return /[\s"\\\u0000-\u001f]/.test(path) ? JSON.stringify(path) : path;
}

function formatChangePath(change) {
  const path = formatPath(change.path);
  return change.oldPath ? `${path} (from ${formatPath(change.oldPath)})` : path;
}

function isBinaryBuffer(buffer) {
  const length = Math.min(buffer.length, 8000);
  for (let index = 0; index < length; index++) {
    if (buffer[index] === 0) return true;
  }
  return false;
}

function splitLines(text) {
  if (text === "") return [];
  const lines = text.split("\n");
  if (lines[lines.length - 1] === "") lines.pop();
  return lines;
}

function readUntrackedFile(root, path) {
  const absolute = join(root, path);
  const stat = lstatSync(absolute);
  if (stat.isSymbolicLink()) {
    const target = readlinkSync(absolute);
    return { additions: 1, deletions: 0, binary: false, lines: [target] };
  }
  if (!stat.isFile()) return null;
  const buffer = readFileSync(absolute);
  if (isBinaryBuffer(buffer)) return { additions: null, deletions: null, binary: true, lines: null };
  const lines = splitLines(buffer.toString("utf8"));
  return { additions: lines.length, deletions: 0, binary: false, lines };
}

function parseAddedLines(patch) {
  const hunks = [];
  let current = null;
  let nextLine = 0;
  let inHunk = false;
  for (const line of patch.split("\n")) {
    if (line.startsWith("@@")) {
      const match = line.match(/^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@/);
      if (!match) continue;
      current = { start: Number(match[1]), lines: [] };
      hunks.push(current);
      nextLine = current.start;
      inHunk = true;
      continue;
    }
    if (!inHunk || current === null) continue;
    const marker = line[0];
    if (marker === "+") {
      current.lines.push({ number: nextLine, text: line.slice(1) });
      nextLine++;
    } else if (marker === " ") {
      nextLine++;
    } else if (marker === "-" || marker === "\\") {
      // Deleted line or no-newline marker: it has no line number in the new file.
    } else {
      inHunk = false;
      current = null;
    }
  }
  return hunks;
}

function normalizeLine(line) {
  return line.trim().replace(/\s+/g, " ");
}

function isTrivialLine(line) {
  const trimmed = line.trim();
  return trimmed === "" || /^[{}()\[\];,]+$/.test(trimmed);
}

function overlapsReported(reported, path, start, end) {
  const spans = reported.get(path);
  return spans ? spans.some(([spanStart, spanEnd]) => start <= spanEnd && end >= spanStart) : false;
}

function markReported(reported, path, start, end) {
  const spans = reported.get(path);
  if (spans) spans.push([start, end]);
  else reported.set(path, [[start, end]]);
}

function findRepeatedBlocks(sources, options = {}) {
  const blockLines = options.blockLines ?? DUPLICATE_BLOCK_LINES;
  const maxGroups = options.maxGroups ?? MAX_DUPLICATE_GROUPS;
  const windows = [];
  for (const source of sources) {
    if (source.category === "generated") continue;
    for (const hunk of source.hunks) {
      const lines = hunk.lines;
      for (let index = 0; index + blockLines <= lines.length; index++) {
        const window = lines.slice(index, index + blockLines);
        const meaningful = window.filter(line => !isTrivialLine(line.text)).length;
        if (meaningful < blockLines - 1) continue;
        windows.push({
          hash: window.map(line => normalizeLine(line.text)).join("\n"),
          path: source.path,
          category: source.category,
          start: window[0].number,
          end: window[window.length - 1].number,
          text: window.map(line => line.text),
        });
      }
    }
  }
  const byHash = new Map();
  for (const window of windows) {
    const occurrences = byHash.get(window.hash);
    if (occurrences) occurrences.push(window);
    else byHash.set(window.hash, [window]);
  }
  const reported = new Map();
  const groups = [];
  for (const occurrences of byHash.values()) {
    if (occurrences.length < 2) continue;
    const distinct = [];
    const seen = new Set();
    for (const occurrence of occurrences) {
      const key = `${occurrence.path}\0${occurrence.start}\0${occurrence.end}`;
      if (seen.has(key)) continue;
      seen.add(key);
      distinct.push(occurrence);
    }
    if (distinct.length < 2) continue;
    if (distinct.some(occurrence => overlapsReported(reported, occurrence.path, occurrence.start, occurrence.end))) {
      continue;
    }
    groups.push({
      occurrences: distinct.slice(0, MAX_DUPLICATE_OCCURRENCES),
      totalOccurrences: distinct.length,
      lines: distinct[0].text,
    });
    for (const occurrence of distinct) {
      markReported(reported, occurrence.path, occurrence.start, occurrence.end);
    }
    if (groups.length >= maxGroups) break;
  }
  return groups;
}

function comparePaths(left, right) {
  if (left < right) return -1;
  if (left > right) return 1;
  return 0;
}

function truncate(text, maximum) {
  return text.length > maximum ? `${text.slice(0, maximum - 3)}...` : text;
}

function summarize(changes) {
  const categories = new Map(
    CATEGORY_ORDER.map(category => [
      category,
      { category, files: 0, additions: 0, deletions: 0, binary: 0 },
    ]),
  );
  const total = { category: "total", files: 0, additions: 0, deletions: 0, binary: 0 };
  for (const change of changes) {
    const bucket = categories.get(change.category);
    bucket.files++;
    total.files++;
    if (change.binary) {
      bucket.binary++;
      total.binary++;
    } else {
      bucket.additions += change.additions ?? 0;
      bucket.deletions += change.deletions ?? 0;
      total.additions += change.additions ?? 0;
      total.deletions += change.deletions ?? 0;
    }
  }
  return { categories: [...categories.values()], total };
}

function formatTable(rows) {
  const headers = ["Category", "Files", "+", "-", "Binary"];
  const body = rows.map(row => [
    CATEGORY_LABELS[row.category] ?? row.category,
    String(row.files),
    String(row.additions),
    String(row.deletions),
    String(row.binary),
  ]);
  const all = [headers, ...body];
  const widths = headers.map((_, column) => Math.max(...all.map(row => row[column].length)));
  return all
    .map((row, index) =>
      row
        .map((cell, column) => (column === 0 ? cell.padEnd(widths[column]) : cell.padStart(widths[column])))
        .join("  ")
        .trimEnd(),
    )
    .join("\n");
}

function shortHash(hash) {
  return hash.slice(0, 12);
}

function formatSummary({
  baseRef,
  baseCommit,
  mergeBase,
  headRef,
  headCommit,
  staged,
  unstaged,
  untrackedCount,
  changes,
  duplicateGroups,
}) {
  const lines = [];
  lines.push(`Diff summary against ${baseRef}`);
  lines.push(`  Base:         ${baseRef} (${shortHash(baseCommit)})`);
  lines.push(`  Merge base:   ${shortHash(mergeBase)}`);
  lines.push(`  Head:         ${headRef} (${shortHash(headCommit)})`);
  lines.push(`  Working tree: ${staged} staged, ${unstaged} unstaged, ${untrackedCount} untracked`);
  lines.push("");

  const { categories, total } = summarize(changes);
  lines.push(formatTable([...categories, total]));
  lines.push("");

  if (changes.length === 0) {
    lines.push("No changes.");
    return lines.join("\n");
  }

  lines.push("Largest changes");
  const largest = changes
    .filter(change => !change.binary && (change.additions ?? 0) + (change.deletions ?? 0) > 0)
    .sort((left, right) => {
      const difference =
        (right.additions ?? 0) +
        (right.deletions ?? 0) -
        ((left.additions ?? 0) + (left.deletions ?? 0));
      return difference !== 0 ? difference : comparePaths(left.path, right.path);
    });
  const shownLargest = largest.slice(0, MAX_LARGEST_CHANGES);
  if (shownLargest.length === 0) lines.push("  None.");
  for (const change of shownLargest) {
    lines.push(`  +${change.additions} -${change.deletions}  ${formatChangePath(change)} [${change.category}]`);
  }
  if (largest.length > shownLargest.length) {
    lines.push(`  ... and ${largest.length - shownLargest.length} more`);
  }
  lines.push("");

  const binary = changes.filter(change => change.binary);
  if (binary.length > 0) {
    lines.push(`Binary files (${binary.length})`);
    for (const change of binary.slice(0, MAX_LISTED_FILES)) {
      lines.push(`  ${change.status} ${formatChangePath(change)} [${change.category}]`);
    }
    if (binary.length > MAX_LISTED_FILES) {
      lines.push(`  ... and ${binary.length - MAX_LISTED_FILES} more`);
    }
    lines.push("");
  }

  const renames = changes.filter(change => change.status === "R" || change.status === "C");
  if (renames.length > 0) {
    const heading = renames.some(change => change.status === "C") ? "Renames and copies" : "Renames";
    lines.push(`${heading} (${renames.length})`);
    for (const change of renames.slice(0, MAX_LISTED_FILES)) {
      const oldPath = change.oldPath ? formatPath(change.oldPath) : "?";
      lines.push(`  ${oldPath} -> ${formatPath(change.path)} [${change.category}]`);
    }
    if (renames.length > MAX_LISTED_FILES) {
      lines.push(`  ... and ${renames.length - MAX_LISTED_FILES} more`);
    }
    lines.push("");
  }

  const deleted = changes.filter(change => change.status === "D");
  if (deleted.length > 0) {
    lines.push(`Deleted (${deleted.length})`);
    for (const change of deleted.slice(0, MAX_LISTED_FILES)) {
      lines.push(`  ${formatPath(change.path)} [${change.category}]`);
    }
    if (deleted.length > MAX_LISTED_FILES) {
      lines.push(`  ... and ${deleted.length - MAX_LISTED_FILES} more`);
    }
    lines.push("");
  }

  lines.push(`Likely duplication (repeated ${DUPLICATE_BLOCK_LINES}-line blocks; generated files excluded)`);
  if (duplicateGroups.length === 0) {
    lines.push("  None found.");
  } else {
    for (const group of duplicateGroups) {
      const locations = group.occurrences.map(occurrence => `${formatPath(occurrence.path)}:${occurrence.start}`);
      const suffix = group.totalOccurrences > group.occurrences.length ? ", ..." : "";
      lines.push(`  ${group.totalOccurrences} occurrences: ${locations.join(", ")}${suffix}`);
      for (const line of group.lines.slice(0, MAX_PREVIEW_LINES)) {
        lines.push(`    | ${truncate(line, MAX_PREVIEW_COLUMNS)}`);
      }
      if (group.lines.length > MAX_PREVIEW_LINES) lines.push("    | ...");
    }
  }

  return lines.join("\n");
}

function collectDuplicateSources(changes, mergeBase, git) {
  const sources = [];
  for (const change of changes) {
    if (change.binary || change.category === "generated") continue;
    if (change.source === "untracked") {
      if (change.lines && change.lines.length >= DUPLICATE_BLOCK_LINES) {
        sources.push({
          path: change.path,
          category: change.category,
          hunks: [
            {
              start: 1,
              lines: change.lines.map((text, index) => ({ number: index + 1, text })),
            },
          ],
        });
      }
      continue;
    }
    if ((change.additions ?? 0) < DUPLICATE_BLOCK_LINES) continue;
    const paths = change.oldPath ? [change.oldPath, change.path] : [change.path];
    const patch = gitText(git, [
      "diff",
      "--unified=0",
      "--no-color",
      "--no-ext-diff",
      "--no-textconv",
      "--find-renames",
      mergeBase,
      "--",
      ...paths,
    ]);
    const hunks = parseAddedLines(patch);
    if (hunks.some(hunk => hunk.lines.length >= DUPLICATE_BLOCK_LINES)) {
      sources.push({ path: change.path, category: change.category, hunks });
    }
  }
  return sources;
}

function resolveCommit(git, ref) {
  const output = git(["rev-parse", "--verify", "--quiet", `${ref}^{commit}`], { allowFailure: true });
  if (output === null) return null;
  const commit = output.toString("utf8").trim();
  return commit || null;
}

function parseArgs(argv) {
  let base = null;
  let help = false;
  for (let index = 0; index < argv.length; index++) {
    const argument = argv[index];
    if (argument === "-h" || argument === "--help") {
      help = true;
    } else if (argument === "--base") {
      const value = argv[++index];
      if (!value) throw new UsageError("--base needs a ref");
      if (base !== null) throw new UsageError("pass only one base ref");
      base = value;
    } else if (argument.startsWith("--base=")) {
      const value = argument.slice("--base=".length);
      if (!value) throw new UsageError("--base needs a ref");
      if (base !== null) throw new UsageError("pass only one base ref");
      base = value;
    } else if (argument.startsWith("-")) {
      throw new UsageError(`unknown option: ${argument}`);
    } else {
      if (base !== null) throw new UsageError("pass only one base ref");
      base = argument;
    }
  }
  return { base: base ?? DEFAULT_BASE, help };
}

function main(argv = process.argv.slice(2), cwd = process.cwd()) {
  const options = parseArgs(argv);
  if (options.help) {
    console.log(USAGE);
    return 0;
  }

  const root = execGit(cwd, ["rev-parse", "--show-toplevel"]).toString("utf8").replace(/\n$/, "");
  const git = (args, gitOptions) => execGit(root, args, gitOptions);

  const head = gitText(git, ["rev-parse", "--verify", "--quiet", "HEAD"], { allowFailure: true });
  if (head === null) throw new Error("HEAD has no commits");

  const baseCommit = resolveCommit(git, options.base);
  if (baseCommit === null) {
    throw new Error(`cannot resolve base "${options.base}". Pass a base ref, for example: scripts/diff-summary origin/main`);
  }
  const mergeBaseOutput = git(["merge-base", baseCommit, "HEAD"], { allowFailure: true });
  if (mergeBaseOutput === null) throw new Error(`no merge base between "${options.base}" and HEAD`);
  const mergeBase = mergeBaseOutput.toString("utf8").replace(/\n$/, "");
  if (!mergeBase) throw new Error(`no merge base between "${options.base}" and HEAD`);

  const headCommit = gitText(git, ["rev-parse", "HEAD"]).replace(/\n$/, "");
  const headRef = gitText(git, ["rev-parse", "--abbrev-ref", "HEAD"]).replace(/\n$/, "");

  const numstat = parseNumstat(
    git(["diff", "--numstat", "-z", "--find-renames", "--no-ext-diff", "--no-textconv", mergeBase]),
  );
  const statuses = parseNameStatus(
    git(["diff", "--name-status", "-z", "--find-renames", "--no-ext-diff", mergeBase]),
  );
  const statusByPath = new Map();
  for (const status of statuses) {
    statusByPath.set(status.path, status);
    if (status.oldPath) statusByPath.set(status.oldPath, status);
  }

  const trackedChanges = numstat.map(record => {
    const status = statusByPath.get(record.path) ?? statusByPath.get(record.oldPath);
    const statusCode = status?.status ?? (record.oldPath ? "R" : "M");
    return {
      ...record,
      status: statusCode,
      oldPath: record.oldPath ?? status?.oldPath ?? null,
      category: classifyPath(record.path),
      source: "tracked",
    };
  });

  const untrackedPaths = parseNulPaths(git(["ls-files", "--others", "--exclude-standard", "-z"]));
  const untrackedChanges = [];
  for (const path of untrackedPaths) {
    const content = readUntrackedFile(root, path);
    if (content === null) continue;
    untrackedChanges.push({
      path,
      oldPath: null,
      status: "A",
      category: classifyPath(path),
      source: "untracked",
      ...content,
    });
  }

  const changes = [...trackedChanges, ...untrackedChanges].sort((left, right) =>
    comparePaths(left.path, right.path),
  );

  const staged = parseNameStatus(
    git(["diff", "--cached", "--name-status", "-z", "--no-ext-diff", "HEAD"]),
  ).length;
  const unstaged = parseNameStatus(git(["diff", "--name-status", "-z", "--no-ext-diff"])).length;

  const duplicateSources = collectDuplicateSources(changes, mergeBase, git);
  const duplicateGroups = findRepeatedBlocks(duplicateSources);

  const summary = {
    baseRef: options.base,
    baseCommit,
    mergeBase,
    headRef,
    headCommit,
    staged,
    unstaged,
    untrackedCount: untrackedChanges.length,
    changes,
    duplicateGroups,
  };
  console.log(formatSummary(summary));
  return 0;
}

if (require.main === module) {
  try {
    process.exitCode = main();
  } catch (error) {
    if (error instanceof UsageError) {
      console.error(`diff-summary: ${error.message}\n\n${USAGE}`);
    } else {
      console.error(`diff-summary: ${error.message}`);
    }
    process.exitCode = 1;
  }
}

module.exports = {
  classifyPath,
  findRepeatedBlocks,
  formatPath,
  isBinaryBuffer,
  parseAddedLines,
  parseArgs,
  parseNameStatus,
  parseNumstat,
  splitLines,
  summarize,
};
