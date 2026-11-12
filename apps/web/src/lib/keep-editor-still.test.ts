import { test } from "node:test";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

import { keepEditorStill } from "./keep-editor-still.ts";

test("a press on a chip cancels the focus change", () => {
  let cancelled = false;
  keepEditorStill({ preventDefault: () => (cancelled = true) });
  assert.ok(cancelled);
});

// A chip that takes focus on press can scroll the page away before the release (Firefox). Then the
// click misses the link, and a long note only scrolls. Every link of a chip must cancel the press.
test("every link of a mention chip cancels the press", () => {
  const source = readFileSync(
    new URL("../components/mention-chip.tsx", import.meta.url),
    "utf8"
  );
  const links = source.match(/<Link\b/g)?.length ?? 0;
  const guarded = source.match(/onMouseDown=\{keepEditorStill\}/g)?.length ?? 0;
  assert.ok(links >= 5);
  assert.equal(guarded, links);
});
