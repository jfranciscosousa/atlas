import { useEffect } from "react";

import { APP_NAME, pageTitle, type TitlePart } from "../lib/page-title";

/**
 * Sets the browser tab title while the page is mounted. Call it in the component that shows the
 * page, with data read from the query cache, so a rename changes the tab at once. A route `head`
 * would not: it runs when the route loads and never again.
 *
 * Leaving the page resets the title, so a page that forgets this call shows "Atlas" and not the
 * title of the previous page.
 */
export function usePageTitle(...parts: TitlePart[]) {
  const title = pageTitle(parts);
  useEffect(() => {
    document.title = title;
    return () => {
      document.title = APP_NAME;
    };
  }, [title]);
}
