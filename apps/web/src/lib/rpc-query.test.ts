import { expectTypeOf, test, vi } from "vitest";
import { renderToStaticMarkup } from "react-dom/server";
import { createElement } from "react";
import assert from "node:assert/strict";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { getNote, listNotes } from "@atlas/api-client";

import { metadataWrite, rpcKey, rpcQuery } from "./rpc-query.ts";
import {
  notesQueryOptions,
  useNoteArchiveChange,
  useNoteCreate,
} from "../hooks/use-notes.ts";

test("the active and archived note lists of one campaign are addressed together", () => {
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
    "Missing"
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
    "Missing"
  );
  const { onSuccess: patch } = metadataWrite(query);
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

test("creating a note leaves lists alone; archiving and restoring refresh only its campaign", async () => {
  const client = new QueryClient({
    defaultOptions: { mutations: { meta: { csrfToken: "csrf" } } },
  });
  const active = notesQueryOptions("a").queryKey;
  const archived = notesQueryOptions("a", true).queryKey;
  const other = notesQueryOptions("b").queryKey;
  const requests: unknown[] = [];
  vi.spyOn(globalThis, "fetch").mockImplementation(async (_, init) => {
    assert.ok(typeof init?.body === "string");
    requests.push(JSON.parse(init.body));
    return Response.json({ success: true, data: { id: "n" } });
  });

  function useActions() {
    const create = useNoteCreate("a", { sessionId: "s" });
    const archive = useNoteArchiveChange("a", false);
    const restore = useNoteArchiveChange("a", true);
    return { create, archive, restore };
  }
  let actions!: ReturnType<typeof useActions>;
  function Probe() {
    actions = useActions();
    return null;
  }
  renderToStaticMarkup(
    createElement(QueryClientProvider, { client }, createElement(Probe))
  );

  const keys = [active, archived, other];
  const invalidated = () =>
    keys.map(key => client.getQueryState(key)?.isInvalidated);
  for (const key of keys) client.setQueryData(key, []);
  const note = await actions.create.mutateAsync();
  assert.deepEqual(invalidated(), [false, false, false]);
  for (const mutation of [actions.archive, actions.restore]) {
    for (const key of keys) client.setQueryData(key, []);
    await mutation.mutateAsync(note.id);
    assert.deepEqual(invalidated(), [true, true, false]);
  }
  assert.deepEqual(requests, [
    {
      action: "create_note",
      input: { campaignId: "a", sessionId: "s", title: "Untitled note" },
      fields: ["id"],
    },
    { action: "archive_note", identity: "n", fields: ["id"] },
    { action: "restore_note", identity: "n", fields: ["id"] },
  ]);
});
