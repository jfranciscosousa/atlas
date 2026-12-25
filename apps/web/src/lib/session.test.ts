import { onTestFinished, test, vi } from "vitest";
import assert from "node:assert/strict";

import { formatPlayedOn, sessionLabel } from "./session.ts";

test("a session label shows the number and the title when there is one", () => {
  assert.equal(sessionLabel({ number: 3, title: null }), "Session 3");
  assert.equal(
    sessionLabel({ number: 3, title: "The Sunken Keep" }),
    "Session 3: The Sunken Keep"
  );
});

test("a played date keeps its day in every time zone", () => {
  assert.equal(formatPlayedOn(null), null);
  // UTC midnight is still the day before here.
  vi.stubEnv("TZ", "America/Los_Angeles");
  onTestFinished(() => void vi.unstubAllEnvs());
  assert.equal(new Date("2026-10-07").getDate(), 6);
  assert.match(formatPlayedOn("2026-10-07")!, /\b0?7\b/);
});
