import { expectTypeOf, test, vi } from "vitest";
import assert from "node:assert/strict";
import { QueryClient } from "@tanstack/react-query";
import { getNote, listNotes } from "@atlas/api-client";

import { patchMetadata, rpcKey, rpcQuery } from "./rpc-query.ts";
import { notesQueryOptions } from "../hooks/use-notes.ts";

test("one partial key matches the active and archived lists of a campaign only", () => {
  const client = new QueryClient();
  for (const [campaignId, archived] of [
    ["a", false],
    ["a", true],
    ["b", false],
  ] as const)
    client.setQueryData(notesQueryOptions(campaignId, archived).queryKey, []);

  const matches = (campaignId: string) =>
    client.getQueryCache().findAll({
      queryKey: rpcKey(listNotes, { input: { campaignId } }),
    }).length;
  assert.equal(matches("a"), 2);
  assert.equal(matches("b"), 1);
  assert.equal(matches("c"), 0);
});

test("the selected fields determine both the cache key and the result type", async () => {
  const client = new QueryClient({
    defaultOptions: { queries: { meta: { csrfToken: "csrf" } } },
  });
  const request = vi
    .spyOn(globalThis, "fetch")
    .mockResolvedValue(Response.json({ success: true, data: { id: "n" } }));
  const query = rpcQuery(getNote)(
    { getBy: { id: "n" }, fields: ["id"] },
    { fallback: "Missing" }
  );
  assert.equal(request.mock.calls.length, 0);
  assert.notDeepEqual(
    query.queryKey,
    rpcKey(getNote, { getBy: { id: "n" }, fields: ["title"] })
  );
  const note = await client.fetchQuery(query);
  expectTypeOf(note).toEqualTypeOf<{ id: string }>();
  assert.deepEqual(note, { id: "n" });
  assert.equal(request.mock.calls.length, 1);
  const init = request.mock.calls[0]?.[1];
  assert.ok(typeof init?.body === "string");
  const { action, ...config } = JSON.parse(init.body);
  assert.equal(action, "get_note");
  assert.deepEqual(config, query.queryKey[1]);
  assert.ok(init?.signal);
  assert.equal(new Headers(init.headers).get("x-csrf-token"), "csrf");
});

test("metadata writes preserve live sections and only patch the matching cached record", () => {
  const client = new QueryClient();
  const query = rpcQuery(getNote)(
    { getBy: { id: "n" }, fields: ["id", "title", "bodyJson"] },
    { fallback: "Missing" }
  );
  const patch = patchMetadata(query);
  patch({ title: "Not loaded" }, client);
  assert.equal(client.getQueryData(query.queryKey), undefined);
  const bodyJson = [{ text: "Live" }];
  client.setQueryData(query.queryKey, { id: "n", title: "Old", bodyJson });
  patch({ title: "New", bodyJson: [] }, client);
  patch({ id: "other", title: "Wrong" }, client);
  assert.deepEqual(client.getQueryData(query.queryKey), {
    id: "n",
    title: "New",
    bodyJson,
  });
});
