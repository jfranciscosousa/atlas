export const APP_NAME = "Atlas";
export const TITLE_SEPARATOR = " · ";

export type TitlePart = string | null | undefined | false;

/**
 * The browser tab title. List the parts from the most specific to the least specific, for example
 * `["Session 3: The Sunken Keep", "Curse of Strahd"]`. The app name always comes last. A tab shows
 * only the start of a long title, so the first part must tell the person which page it is.
 */
export function pageTitle(parts: readonly TitlePart[]) {
  const named = parts.flatMap(part => {
    const text = part ? part.replace(/\s+/g, " ").trim() : "";
    return text ? [text] : [];
  });
  return [...named, APP_NAME].join(TITLE_SEPARATOR);
}
