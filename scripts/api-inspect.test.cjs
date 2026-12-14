const assert = require("node:assert/strict");
const { test } = require("node:test");
const { actions, inspectAction } = require("./api-inspect.cjs");

test("each RPC lookup contains only the requested contract, without its implementation", () => {
  assert.ok(actions.includes("renameNote"));
  for (const action of actions) {
    const contract = inspectAction(action);
    assert.match(contract, new RegExp(`export async function ${action}[<(]`));
    assert.equal(contract.match(/export async function/g).length, 1);
    assert.doesNotMatch(contract, /const payload|executeActionRpcRequest/);
  }
});

test("a note write includes its input, result and selectable fields", () => {
  const contract = inspectAction("renameNote");
  assert.match(contract, /export type RenameNoteInput/);
  assert.match(contract, /export type RenameNoteResult/);
  assert.match(contract, /export type NoteResourceSchema/);
});
