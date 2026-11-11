import { test } from "node:test";
import { readdirSync, readFileSync } from "node:fs";
import assert from "node:assert/strict";

import { pageTitle } from "./page-title.ts";

test("a title lists the parts from the most specific to the least specific", () => {
  assert.equal(
    pageTitle(["Session 3: The Sunken Keep", "Curse of Strahd"]),
    "Session 3: The Sunken Keep · Curse of Strahd · Atlas"
  );
  assert.equal(pageTitle(["Settings"]), "Settings · Atlas");
});

test("a title with no parts is the app name", () => {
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

  if (source.includes("notFoundComponent")) {
    test(`${name} renders the shared not found page`, () => {
      assert.match(source, /<NotFound\b/);
    });
  }
}

test("the root route sets the page title of its own pages", () => {
  const root = readFileSync(new URL("__root.tsx", ROUTES), "utf8");
  const uses = root.match(/\busePageTitle\(/g) ?? [];
  // The 404 page and the connection error page.
  assert.equal(uses.length, 2);
});
