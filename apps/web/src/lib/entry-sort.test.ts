import { test } from "vitest";
import assert from "node:assert/strict";

import { entrySortOf } from "./entry-sort.ts";

test("an unknown sort in a URL gives the default", () => {
  assert.equal(entrySortOf("last_created"), "last_created");
  assert.equal(entrySortOf("name"), "name");
  assert.equal(entrySortOf("bogus"), "last_mentioned");
  assert.equal(entrySortOf(1), "last_mentioned");
  assert.equal(entrySortOf(undefined), "last_mentioned");
});
