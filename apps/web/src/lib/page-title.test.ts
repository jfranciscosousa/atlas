import { onTestFinished, test, vi } from "vitest";
import { act, createElement, type ComponentType } from "react";
import { readdirSync, readFileSync } from "node:fs";
import assert from "node:assert/strict";
import {
  createMemoryHistory,
  createRootRoute,
  createRouter,
  RouterProvider,
} from "@tanstack/react-router";
import { getDocument } from "@blocknote/server-util/dom";

import { pageTitle } from "./page-title.ts";

test("a title lists the parts from the most specific to the least specific", () => {
  assert.equal(
    pageTitle(["Session 3: The Sunken Keep", "Curse of Strahd"]),
    "Session 3: The Sunken Keep · Curse of Strahd · Atlas"
  );
  assert.equal(pageTitle(["Settings"]), "Settings · Atlas");
  assert.equal(pageTitle([]), "Atlas");
});

test("a title skips empty parts and cleans whitespace", () => {
  assert.equal(
    pageTitle([
      false,
      null,
      undefined,
      "",
      "   ",
      "  Bandit\n camp ",
      "Strahd",
    ]),
    "Bandit camp · Strahd · Atlas"
  );
});

// A page that sets no title would show "Atlas" in the tab. This test fails until it sets one.
// It reads source text: to render every page needs a router, seeded query data, and an editor for
// each route. Without that harness, only this guard fails when a new route forgets its title.
const ROUTES = new URL("../routes/", import.meta.url);
const COMPONENTS = new URL("../components/", import.meta.url);

// A route that only renders a shared component. That component sets the title.
const DELEGATES: Record<string, string> = {
  "_guest.sign-in.tsx": "auth-form.tsx",
  "_guest.register.tsx": "auth-form.tsx",
  "_guest.reset.tsx": "auth-form.tsx",
  "_public.password-reset.$token.tsx": "auth-form.tsx",
  "_authenticated.campaigns.$campaignId_.entries.$entryId.tsx":
    "entry-page.tsx",
  "_authenticated.campaigns.$campaignId_.preview_.entries.$entryId.tsx":
    "entry-page.tsx",
};

const pageRoutes = readdirSync(ROUTES)
  .filter(name => name.endsWith(".tsx"))
  .map(name => ({ name, source: readFileSync(new URL(name, ROUTES), "utf8") }))
  // A layout route renders an Outlet and no page of its own.
  .filter(({ source }) => !source.includes("<Outlet"));

test("the route test finds the pages", () => {
  assert.ok(pageRoutes.length > 20);
});

for (const { name, source } of pageRoutes) {
  test(`${name} sets the page title`, () => {
    const delegate = DELEGATES[name];
    const owner = delegate
      ? readFileSync(new URL(delegate, COMPONENTS), "utf8")
      : source;
    assert.match(owner, /\busePageTitle\(/);
  });
}

const routes = import.meta.glob<{
  Route: {
    options: {
      notFoundComponent?: ComponentType;
      errorComponent?: unknown;
    };
  };
}>("../routes/*.tsx", { eager: true });

// Titles are set in an effect, so the page must mount in a DOM. The server render runs none.
async function tabTitleOf(page: ComponentType) {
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

  const router = createRouter({
    routeTree: createRootRoute({ component: () => createElement(page) }),
    history: createMemoryHistory(),
  });
  await router.load();
  const view = createRoot(document.body);
  await act(async () =>
    view.render(createElement(RouterProvider<typeof router>, { router }))
  );
  const title = document.title;
  await act(async () => view.unmount());
  return title;
}

const NOT_FOUND_TITLES: Record<string, string> = {
  __root: "Page not found · Atlas",
  "_authenticated.campaigns.$campaignId": "Campaign not found · Atlas",
  "_authenticated.campaigns.$campaignId_.characters.$characterId":
    "Character not found · Atlas",
  "_authenticated.campaigns.$campaignId_.entries.$entryId":
    "Entry not found · Atlas",
  "_authenticated.campaigns.$campaignId_.notes.$noteId":
    "Note not found · Atlas",
  "_authenticated.campaigns.$campaignId_.preview_.entries.$entryId":
    "Entry not found · Atlas",
  "_authenticated.campaigns.$campaignId_.sessions.$sessionId":
    "Session not found · Atlas",
  "_authenticated.skills.$skillId": "Skill not found · Atlas",
};

test("every not found page is covered", () => {
  const withNotFound = Object.entries(routes)
    .filter(([, route]) => route.Route.options.notFoundComponent)
    .map(([path]) => path.slice("../routes/".length, -".tsx".length));
  assert.deepEqual(withNotFound.sort(), Object.keys(NOT_FOUND_TITLES).sort());
});

for (const [name, title] of Object.entries(NOT_FOUND_TITLES)) {
  test(`the not found page of ${name} sets the tab title`, async () => {
    const { options } = routes[`../routes/${name}.tsx`]!.Route;
    assert.equal(await tabTitleOf(options.notFoundComponent!), title);
  });
}

test("the connection error page sets the tab title", async () => {
  const { options } = routes["../routes/__root.tsx"]!.Route;
  assert.equal(
    await tabTitleOf(options.errorComponent as ComponentType),
    "Connection error · Atlas"
  );
});
