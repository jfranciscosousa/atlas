import { test } from "node:test";
import assert from "node:assert/strict";

import {
  FORBIDDEN_MESSAGE,
  isForbidden,
  parseCheckpointList,
  parseCheckpointVersion,
  previewText,
} from "./checkpoints.ts";

test("parseCheckpointList maps the server keys, newest first", () => {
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

test("parseCheckpointList accepts an empty history", () => {
  assert.deepEqual(parseCheckpointList({ revision: 0, checkpoints: [] }), {
    revision: 0,
    checkpoints: [],
  });
  assert.deepEqual(parseCheckpointList({}).checkpoints, []);
});

test("parseCheckpointVersion keeps the blocks for the read-only preview", () => {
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

test("isForbidden detects the error for a person who may not edit the section", () => {
  // The server test for `Checkpoints.forbidden_message/0` pins the same text.
  assert.equal(
    FORBIDDEN_MESSAGE,
    "is not a section that exists and that you may change"
  );
  assert.equal(isForbidden(FORBIDDEN_MESSAGE), true);
  assert.equal(isForbidden("a section that you may change"), false);
  assert.equal(isForbidden("Could not load the history."), false);
  assert.equal(isForbidden(undefined), false);
});

test("previewText names an empty version", () => {
  assert.equal(previewText("  Hello "), "  Hello ".trim() || "");
  assert.equal(previewText("   "), "(Empty text)");
});
