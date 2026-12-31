// Mutation testing for the frontend unit tests. Run with `pnpm --filter @atlas/web run mutation`.
// It is not part of `pnpm run precommit`. Reports go outside the checkout.
const reportDir = process.env.MUTATION_REPORT_DIR ?? "/tmp/atlas-mutation/web";

export default {
  testRunner: "vitest",
  // pnpm does not hoist the runner next to @stryker-mutator/core, so Stryker's plugin scan misses it.
  plugins: ["@stryker-mutator/vitest-runner"],
  // A thread cannot change TZ, which the time zone test does.
  vitest: { configFile: "vitest.config.ts", pool: "forks" },
  mutate: ["src/lib/*.ts", "!src/lib/*.test.ts"],
  coverageAnalysis: "perTest",
  // Run every covering test for each mutant, so `killedBy` lists all tests that kill it.
  disableBail: true,
  concurrency: 2,
  timeoutMS: 20000,
  // TypeScript 7 has no JS compiler API; Stryker's tsconfig preprocessor crashes
  // with "ts.parseConfigFileTextToJson is not a function" unless this points at a missing file.
  tsconfigFile: "tsconfig.stryker-absent.json",
  tempDirName: ".stryker-tmp",
  cleanTempDir: "always",
  reporters: ["clear-text", "progress", "html", "json"],
  htmlReporter: { fileName: `${reportDir}/mutation.html` },
  jsonReporter: { fileName: `${reportDir}/mutation.json` },
};
