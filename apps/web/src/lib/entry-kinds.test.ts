import { test } from "vitest";
import assert from "node:assert/strict";

import { isEntryKind } from "./entry-kinds.ts";

test("a note is not a world entry", () => {
  assert.ok(isEntryKind("npc"));
  assert.ok(!isEntryKind("note"));
});
