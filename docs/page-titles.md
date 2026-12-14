# Page titles

Read this before you add a page or change a page title.

The browser tab title tells a person which page a tab shows. A person may have many Atlas tabs open
and reads only the start of each title. Every page must set its title.

## Format

`{Page} · {Container} · Atlas`, from the most specific part to the least specific. The separator is
` · `. `pageTitle()` in `apps/web/src/lib/page-title.ts` builds the string and always adds `Atlas`
last. Do not build a title by hand.

- **Page**: the name of the thing the page shows. A list page uses its heading ("Sessions", "Notes",
  "World", "Archived notes"). A detail page uses the name of the item: a session uses
  `sessionLabel()` ("Session 3: The Sunken Keep"), a character uses its name or "Unnamed
  character", a note, entry, or skill uses its name. The campaign page uses the campaign name.
- **Container**: the campaign name for every page inside a campaign. A skill page uses "Skills",
  because a skill belongs to no campaign. A page outside a campaign has no container
  ("Campaigns", "Settings", "Your profile", "Sign in").
- **Preview as player**: put "Player preview" between the page and the campaign name, for example
  `Count Strahd · Player preview · Curse of Strahd · Atlas`. Use `PREVIEW_TITLE`.
- Do not put filters, search queries, sort order, page numbers, counts, or the active tab in a
  title. Only a change of page changes the title. The archived view is a page of its own.
- Error and empty states have titles too: "Session not found", "Invalid invitation", "Page not
  found", "Connection error". Use the `NotFound` component for a missing resource. It sets the
  title. Do not copy its markup into a route.

## Implementation

- Call `usePageTitle(...parts)` from `apps/web/src/hooks/use-page-title.ts` in the component that
  renders the page. Pass names that the component reads from the query cache, not from the route
  loader, so a rename changes the tab at once.
- Do not use the route `head`: it runs once when the route loads. The root route keeps `Atlas` as
  the fallback for the first load.
- A route that only renders a shared component, such as `AuthForm` or `EntryPage`, leaves the call
  to that component. Add the route to `DELEGATES` in `apps/web/src/lib/page-title.test.ts`.
- `page-title.test.ts` fails for a route file that never calls `usePageTitle`. Fix the page, not
  the test.

## Check

Check a new page in the browser with `scripts/browser get title`, including a rename on the page
and the not-found case.
