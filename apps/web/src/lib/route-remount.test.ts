import { test } from "vitest";
import assert from "node:assert/strict";

// A mention links from one record to another of the same kind, for example note to note. The router
// keeps the page component then, and its form state, such as a title field, shows the old record. A
// blur then renames the new record. `remountDeps` makes the page start over when its ID changes.
const routes = import.meta.glob<{
  Route: {
    options: {
      remountDeps?: (args: { params: Record<string, string> }) => unknown;
    };
  };
}>("../routes/*.tsx", { eager: true });

// A link from one of these pages never leads to another page of the same route.
const NO_RECORD_LINKS = [
  "_authenticated.join.$token.tsx",
  "_public.claim.$token.tsx",
  "_public.confirm_new_user.$token.tsx",
  "_public.password-reset.$token.tsx",
];

const detailRoutes = Object.entries(routes)
  .map(([path, { Route }]) => ({
    name: path.slice("../routes/".length),
    options: Route.options,
  }))
  // A detail route ends in the ID of one record: `notes.$noteId.tsx`.
  .filter(({ name }) => /\.\$\w+\.tsx$/.test(name))
  .filter(({ name }) => !name.endsWith(".campaigns.$campaignId.tsx"))
  .filter(({ name }) => !NO_RECORD_LINKS.includes(name));

test("the remount test finds the detail routes", () => {
  assert.ok(detailRoutes.length >= 6);
  for (const kind of ["notes", "sessions", "characters", "entries", "skills"])
    assert.ok(
      detailRoutes.some(({ name }) => name.includes(`.${kind}.$`)),
      kind
    );
});

for (const { name, options } of detailRoutes) {
  test(`${name} starts over when its ID changes`, () => {
    const param = /\.\$(\w+)\.tsx$/.exec(name)![1]!;
    // The router compares the JSON of these values to decide whether to start over.
    const depsFor = (id: string) =>
      JSON.stringify(
        options.remountDeps?.({
          params: { campaignId: "campaign", [param]: id },
        })
      );
    assert.notEqual(depsFor("first"), depsFor("second"));
  });
}
