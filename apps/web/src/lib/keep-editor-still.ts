/**
 * A press on a chip must not focus the editor. Firefox scrolls the caret into view on focus, so the
 * chip moves away from the pointer and the release misses it: the click never reaches the link.
 * The click still fires; only the focus and caret change are cancelled.
 */
export const keepEditorStill = (event: { preventDefault: () => void }) =>
  event.preventDefault();
