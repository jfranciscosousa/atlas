import { onTestFinished, test, vi } from "vitest";
import { act, createElement } from "react";
import assert from "node:assert/strict";
import {
  createMemoryHistory,
  createRootRoute,
  createRoute,
  createRouter,
  RouterProvider,
} from "@tanstack/react-router";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { getDocument } from "@blocknote/server-util/dom";

import { PreviewContext } from "./preview.ts";
import { keepEditorStill } from "./keep-editor-still.ts";
import { mentionConfig } from "./blocknote-schema.ts";
import { sessionsQueryOptions } from "../hooks/use-sessions.ts";
import { notesQueryOptions } from "../hooks/use-notes.ts";
import { entriesQueryOptions } from "../hooks/use-entries.ts";
import { charactersQueryOptions } from "../hooks/use-characters.ts";
import { MentionChip } from "../components/mention-chip.tsx";

test("a press on a chip cancels the focus change", () => {
  let cancelled = false;
  keepEditorStill({ preventDefault: () => (cancelled = true) });
  assert.ok(cancelled);
});

const campaignId = "campaign";
const kinds = mentionConfig.propSchema.kind.values;

function seededClient(asPlayer: boolean) {
  const client = new QueryClient({
    defaultOptions: { queries: { staleTime: Infinity } },
  });
  const seed = (queryKey: readonly unknown[], rows: object[]) =>
    client.setQueryData(queryKey, rows);
  seed(charactersQueryOptions(campaignId).queryKey, [
    { id: "character", name: "Mira" },
  ]);
  seed(sessionsQueryOptions(campaignId).queryKey, [
    { id: "session", number: 3, title: null },
  ]);
  for (const archived of [false, true]) {
    seed(notesQueryOptions(campaignId, archived).queryKey, []);
    seed(
      notesQueryOptions(campaignId, archived, true).queryKey,
      archived ? [] : [{ id: "note", title: "Plan" }]
    );
    seed(
      entriesQueryOptions(campaignId, { asPlayer, archived }).queryKey,
      archived
        ? []
        : kinds.map(kind => ({
            id: kind,
            kind,
            name: kind,
          }))
    );
  }
  return client;
}

// A chip that takes focus on press can scroll the page away before the release (Firefox). Then the
// click misses the link, and a long note only scrolls. Every link of a chip must cancel the press.
for (const asPlayer of [false, true]) {
  test(`a press on any mention chip link cancels the focus change${asPlayer ? " in Preview as player" : ""}`, async () => {
    const document = getDocument();
    const window = document.defaultView!;
    onTestFinished(() => void vi.unstubAllGlobals());
    vi.stubGlobal("window", window);
    vi.stubGlobal("self", window);
    vi.stubGlobal("document", document);
    vi.stubGlobal("HTMLElement", window.HTMLElement);
    vi.stubGlobal("scrollTo", () => {});
    vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
    const { createRoot } = await import("react-dom/client");

    const root = createRootRoute();
    const campaign = createRoute({
      getParentRoute: () => root,
      path: "/campaigns/$campaignId",
      component: () =>
        createElement(
          PreviewContext.Provider,
          { value: asPlayer },
          ...kinds.map(kind =>
            createElement(MentionChip, {
              key: kind,
              kind,
              id: kind,
            })
          )
        ),
    });
    const router = createRouter({
      routeTree: root.addChildren([campaign]),
      history: createMemoryHistory({
        initialEntries: [`/campaigns/${campaignId}`],
      }),
    });
    await router.load();

    const container = document.body.appendChild(document.createElement("div"));
    const view = createRoot(container);
    await act(async () =>
      view.render(
        createElement(
          QueryClientProvider,
          { client: seededClient(asPlayer) },
          createElement(RouterProvider<typeof router>, { router })
        )
      )
    );

    const links = [...container.querySelectorAll("a")];
    assert.equal(links.length, kinds.length);
    for (const link of links) {
      const press = new window.MouseEvent("mousedown", {
        bubbles: true,
        cancelable: true,
      });
      await act(async () => void link.dispatchEvent(press));
      assert.ok(press.defaultPrevented, link.textContent!);
    }

    await act(async () => view.unmount());
  });
}
