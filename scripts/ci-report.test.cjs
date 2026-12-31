const assert = require("node:assert/strict");
const { test } = require("node:test");
const {
  parseArgs,
  parseExUnitSeconds,
  parseCache,
  parseCompileFiles,
  summarizeRun,
  formatSeconds,
  formatSignedSeconds,
  formatRatioDelta,
  formatReport,
} = require("./ci-report");

function step(name, startedAt, completedAt, conclusion = "success") {
  return {
    name,
    conclusion,
    started_at: startedAt,
    completed_at: completedAt,
  };
}

function apiJob(name, startedAt, completedAt, steps) {
  const ids = {
    "API 1": 1,
    "API 2": 2,
    "API 3": 3,
    "API 4": 4,
    "API checks": 5,
    Web: 6,
  };
  return {
    id: ids[name],
    name,
    status: "completed",
    conclusion: "success",
    started_at: startedAt,
    completed_at: completedAt,
    steps,
  };
}

function fixture() {
  const run = {
    id: 49362446028,
    name: "Tests",
    event: "push",
    head_branch: "master",
    head_sha: "c20af7c13ffcb7448b7f31ea77d7921e5c843569",
    status: "completed",
    conclusion: "success",
    created_at: "2026-12-14T18:37:27Z",
    run_started_at: "2026-12-14T18:37:27Z",
    updated_at: "2026-12-14T18:38:33Z",
  };

  const jobs = [
    apiJob("API 1", "2026-12-14T18:37:29Z", "2026-12-14T18:38:21Z", [
      step("Restore Mix cache", "2026-12-14T18:37:43Z", "2026-12-14T18:37:46Z"),
      step(
        "Compile with warnings as errors",
        "2026-12-14T18:37:48Z",
        "2026-12-14T18:37:55Z",
      ),
      step("Save Mix cache", "2026-12-14T18:37:55Z", "2026-12-14T18:37:55Z", "skipped"),
      step("Run tests", "2026-12-14T18:37:55Z", "2026-12-14T18:38:21Z"),
    ]),
    apiJob("API 2", "2026-12-14T18:37:30Z", "2026-12-14T18:38:28Z", [
      step("Restore Mix cache", "2026-12-14T18:37:45Z", "2026-12-14T18:37:48Z"),
      step(
        "Compile with warnings as errors",
        "2026-12-14T18:37:51Z",
        "2026-12-14T18:37:58Z",
      ),
      step("Save Mix cache", "2026-12-14T18:37:58Z", "2026-12-14T18:37:58Z", "skipped"),
      step("Run tests", "2026-12-14T18:37:59Z", "2026-12-14T18:38:26Z"),
    ]),
    apiJob("API 3", "2026-12-14T18:37:29Z", "2026-12-14T18:38:15Z", [
      step("Restore Mix cache", "2026-12-14T18:37:52Z", "2026-12-14T18:37:54Z"),
      step(
        "Compile with warnings as errors",
        "2026-12-14T18:37:56Z",
        "2026-12-14T18:38:01Z",
      ),
      step("Save Mix cache", "2026-12-14T18:38:01Z", "2026-12-14T18:38:01Z", "skipped"),
      step("Run tests", "2026-12-14T18:38:01Z", "2026-12-14T18:38:12Z"),
    ]),
    apiJob("API 4", "2026-12-14T18:37:29Z", "2026-12-14T18:38:25Z", [
      step("Restore Mix cache", "2026-12-14T18:37:45Z", "2026-12-14T18:37:47Z"),
      step(
        "Compile with warnings as errors",
        "2026-12-14T18:37:49Z",
        "2026-12-14T18:37:56Z",
      ),
      step("Save Mix cache", "2026-12-14T18:37:56Z", "2026-12-14T18:37:56Z", "skipped"),
      step("Run tests", "2026-12-14T18:37:56Z", "2026-12-14T18:38:23Z"),
    ]),
    apiJob("API checks", "2026-12-14T18:37:30Z", "2026-12-14T18:38:20Z", [
      step("Restore Mix cache", "2026-12-14T18:37:54Z", "2026-12-14T18:37:57Z"),
      step(
        "Compile with warnings as errors",
        "2026-12-14T18:38:00Z",
        "2026-12-14T18:38:06Z",
      ),
      step("Save Mix cache", "2026-12-14T18:38:06Z", "2026-12-14T18:38:06Z", "skipped"),
    ]),
    apiJob("Web", "2026-12-14T18:37:29Z", "2026-12-14T18:38:10Z", [
      step("Build", "2026-12-14T18:37:59Z", "2026-12-14T18:38:04Z"),
      step("Unit tests", "2026-12-14T18:38:04Z", "2026-12-14T18:38:08Z"),
    ]),
  ];

  const logs = {
    1: "\u001b[32mCache restored from key: mix-key\u001b[0m\nFinished in 21.6 seconds (21.3s async, 0.2s sync)\nSECRET-LOG-LINE\n",
    2: "Cache hit for: mix-key\nFinished in 22.2 seconds\n",
    3: "Cache restored from key: mix-key\nFinished in 7.6 seconds\n",
    4: "Cache restored from key: mix-key\nFinished in 22.3 seconds\n",
    5: "Compiling 31 files (.ex)\nCompiling 1 file (.ex)\nCache restored from key: mix-key\n",
  };

  return { run, jobs, logs };
}

test("run arguments need two numeric IDs and an optional owner/name repository", () => {
  assert.deepEqual(parseArgs(["1", "2"]), {
    help: false,
    runIds: ["1", "2"],
    repo: null,
  });
  assert.deepEqual(parseArgs(["1", "2", "--repo", "owner/repo"]), {
    help: false,
    runIds: ["1", "2"],
    repo: "owner/repo",
  });
  assert.deepEqual(parseArgs(["--repo=owner/repo", "1", "2"]), {
    help: false,
    runIds: ["1", "2"],
    repo: "owner/repo",
  });
  assert.equal(parseArgs(["--help"]).help, true);
  assert.throws(() => parseArgs(["1"]), /exactly two/);
  assert.throws(() => parseArgs(["1", "abc"]), /Invalid run ID/);
  assert.throws(() => parseArgs(["1", "2", "--repo", "bad"]), /owner\/name/);
  assert.throws(() => parseArgs(["1", "2", "--unknown"]), /Unknown option/);
});

test("ExUnit time uses the last finished line and tolerates ANSI output", () => {
  assert.equal(
    parseExUnitSeconds("\u001b[32mFinished in 21.6 seconds (21.3s async)\u001b[0m"),
    21.6,
  );
  assert.equal(
    parseExUnitSeconds("Finished in 1.0 seconds\nFinished in 2.5 seconds"),
    2.5,
  );
  assert.equal(parseExUnitSeconds("No summary here"), null);
  assert.equal(parseExUnitSeconds(null), null);
});

test("cache state comes from restore and save evidence", () => {
  assert.deepEqual(
    parseCache("Cache restored from key: mix-key\nCache saved with key: mix-key"),
    { state: "hit", saved: true },
  );
  assert.deepEqual(parseCache("Cache hit for: mix-key"), {
    state: "hit",
    saved: null,
  });
  assert.deepEqual(parseCache("Cache not found for input keys: mix-key"), {
    state: "miss",
    saved: null,
  });
  assert.deepEqual(parseCache("Cache not found for input keys: mix-key\nCache saved successfully"), {
    state: "miss",
    saved: true,
  });
  // Only the Mix cache counts.
  assert.equal(parseCache("Cache hit for: other-key").state, "unknown");
  assert.deepEqual(parseCache("No cache line"), {
    state: "unknown",
    saved: null,
  });
  assert.deepEqual(parseCache(null), {
    state: "unavailable",
    saved: null,
  });
});

test("compile file count sums plural and singular Mix lines", () => {
  assert.equal(
    parseCompileFiles("Compiling 31 files (.ex)\nCompiling 1 file (.ex)"),
    32,
  );
  assert.equal(parseCompileFiles("No compile line"), null);
  assert.equal(parseCompileFiles(null), null);
});

test("summary reads wall time, partition overlap, ExUnit, compile and cache from evidence", () => {
  const summary = summarizeRun(fixture());

  assert.equal(summary.wallSeconds, 66);
  assert.equal(summary.apiWindowSeconds, 59);
  assert.equal(summary.apiSumSeconds, 212);
  assert.equal(summary.apiParallelism.toFixed(1), "3.6");


  assert.equal(summary.partitions.length, 4);
  assert.equal(summary.partitions[0].name, "API 1");
  assert.equal(summary.partitions[0].startSeconds, 2);
  assert.equal(summary.partitions[0].jobSeconds, 52);
  assert.equal(summary.partitions[0].testSeconds, 26);
  assert.equal(summary.partitions[0].exunitSeconds, 21.6);
  assert.equal(summary.partitions[0].exunitOverheadSeconds, 4.4);
  assert.equal(summary.partitions[0].cache.state, "hit");

  assert.equal(summary.checks.compileSeconds, 6);
  assert.equal(summary.checks.compileFiles, 32);
  assert.equal(summary.checks.cache.state, "hit");
  assert.equal(summary.checks.saveConclusion, "skipped");

  assert.equal(summary.web.jobSeconds, 41);
  assert.equal(summary.web.buildSeconds, 5);
  assert.equal(summary.web.unitTestsSeconds, 4);

  assert.deepEqual(summary.cacheCounts, {
    hit: 5,
    miss: 0,
    unknown: 0,
    unavailable: 0,
    total: 5,
  });
});

test("missing logs leave ExUnit and cache unavailable instead of guessing", () => {
  const { run, jobs } = fixture();
  const summary = summarizeRun({ run, jobs, logs: {} });
  const report = formatReport(summary, summary);

  assert.equal(summary.partitions[0].exunitSeconds, null);
  assert.equal(summary.partitions[0].cache.state, "unavailable");
  assert.equal(summary.checks.compileFiles, null);
  assert.equal(summary.cacheCounts.unavailable, 5);
  assert.match(report, /ExUnit unavailable/);
  assert.match(report, /cache unavailable \(log missing\)/);
});

test("incomplete partitions cannot produce misleading comparisons", () => {
  const data = fixture();
  data.jobs.find(job => job.name === "API 1").completed_at = null;
  const summary = summarizeRun(data);
  assert.equal(summary.apiWindowSeconds, null);
  assert.equal(summary.apiSumSeconds, null);
  assert.equal(summary.apiParallelism, null);
});

test("an in-progress run has no workflow wall time", () => {
  const { run, jobs, logs } = fixture();
  const summary = summarizeRun({
    run: { ...run, status: "in_progress", conclusion: null },
    jobs,
    logs,
  });
  const report = formatReport(summary, summary);

  assert.equal(summary.wallSeconds, null);
  assert.match(report, /workflow wall\s+unavailable/);
});

test("a log without a cache line is unknown, not a hit or a miss", () => {
  const { run, jobs, logs } = fixture();
  logs[1] = "Finished in 21.6 seconds\n";
  const summary = summarizeRun({ run, jobs, logs });
  const report = formatReport(summary, summary);

  assert.equal(summary.partitions[0].cache.state, "unknown");
  assert.match(report, /cache unknown \(no cache line in log\)/);
});

test("durations and ratios keep unavailable values explicit", () => {
  assert.equal(formatSeconds(null), "unavailable");
  assert.equal(formatSeconds(21.6), "21.6s");
  assert.equal(formatSeconds(66), "1m 6s");
  assert.equal(formatSeconds(119.9), "1m 59.9s");
  assert.equal(formatSignedSeconds(-4.4), "-4.4s");
  assert.equal(formatSignedSeconds(-0.04), "0s");
  assert.equal(formatRatioDelta(3.6, 3.7), "+0.1x");
  assert.equal(formatRatioDelta(3.6, 3.62), "0.0x");
  assert.equal(formatRatioDelta(null, 3.7), "unavailable");
});

test("report compares both runs and never prints raw log content", () => {
  const first = summarizeRun(fixture());
  const second = summarizeRun(fixture());
  const report = formatReport(first, second);

  assert.match(report, /Atlas CI comparison/);
  assert.match(report, /A: 49362446028/);
  assert.match(report, /B: 49362446028/);
  assert.match(report, /workflow wall/);
  assert.match(report, /API partition window/);
  assert.match(report, /API parallelism/);
  assert.match(report, /API partitions/);
  assert.match(report, /ExUnit 21.6s/);
  assert.match(report, /cache hit/);
  assert.match(report, /save skipped/);
  assert.doesNotMatch(report, /SECRET-LOG-LINE/);
});
