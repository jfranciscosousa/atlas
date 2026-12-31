import { test } from "vitest";
import assert from "node:assert/strict";

import {
  isForbidden,
  parseCheckpointList,
  parseCheckpointVersion,
  previewText,
} from "./checkpoints.ts";

test("a history keeps the server order and the revision, time and preview of each version", () => {
  const list = parseCheckpointList({
    revision: 3,
    checkpoints: [
      {
        id: "b",
        revision: 2,
        inserted_at: "2026-11-07T10:00:00Z",
        preview: "Two",
      },
      {
        id: "a",
        revision: 1,
        inserted_at: "2026-11-07T09:00:00Z",
        preview: "One",
      },
    ],
  });
  assert.equal(list.revision, 3);
  assert.deepEqual(
    list.checkpoints.map(item => [
      item.id,
      item.revision,
      item.insertedAt,
      item.preview,
    ]),
    [
      ["b", 2, "2026-11-07T10:00:00Z", "Two"],
      ["a", 1, "2026-11-07T09:00:00Z", "One"],
    ]
  );
});

test("a section with no checkpoints has an empty history", () => {
  assert.deepEqual(parseCheckpointList({ revision: 0, checkpoints: [] }), {
    revision: 0,
    checkpoints: [],
  });
  assert.deepEqual(parseCheckpointList({}).checkpoints, []);
});

test("a saved version keeps its blocks for the read-only preview", () => {
  const blocks = [
    { type: "paragraph", content: [{ type: "text", text: "First" }] },
  ];
  const version = parseCheckpointVersion({
    id: "a",
    revision: 1,
    inserted_at: "2026-11-07T09:00:00Z",
    blocks,
    audience: "gm_only",
  });
  assert.equal(version.id, "a");
  assert.equal(version.insertedAt, "2026-11-07T09:00:00Z");
  assert.deepEqual(version.blocks, blocks);
  assert.deepEqual(
    parseCheckpointVersion({ id: "a", revision: 1, inserted_at: "x" }).blocks,
    []
  );
});

test("only the forbidden error of the server means the person may not edit the section", () => {
  // The literal is the text of `@forbidden` in `Atlas.RichText.Checkpoints`.
  assert.equal(
    isForbidden("is not a section that exists and that you may change"),
    true
  );
  assert.equal(isForbidden("a section that you may change"), false);
  assert.equal(isForbidden("Could not load the history."), false);
  assert.equal(isForbidden(undefined), false);
});

test("an empty version has a placeholder preview", () => {
  assert.equal(previewText("  Hello "), "Hello");
  assert.equal(previewText("   "), "(Empty text)");
});
