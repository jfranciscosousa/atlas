import { createFileRoute } from "@tanstack/react-router";

import { PreviewContext } from "../lib/preview";
import { loadEntryPage } from "../lib/entry-route";
import { loadEditor } from "../components/rich-text-editor-loader";
import { NotFound } from "../components/not-found";
import { EntryPage } from "../components/entry-page";

// An entry as a player reads it. The page is read-only and shows only what players see.
export const Route = createFileRoute(
  "/_authenticated/campaigns/$campaignId_/preview_/entries/$entryId"
)({
  gcTime: 0,
  staleTime: 0,
  loader: async ({ context, params }) => {
    const editor = loadEditor();
    await loadEntryPage(context.queryClient, params, true);
    await editor;
  },
  notFoundComponent: () => (
    <NotFound
      title="Entry not found"
      description="Players cannot read this entry."
    />
  ),
  component: PreviewEntryRoute,
});

function PreviewEntryRoute() {
  const { campaignId, entryId } = Route.useParams();
  return (
    <PreviewContext.Provider value>
      <EntryPage campaignId={campaignId} entryId={entryId} preview />
    </PreviewContext.Provider>
  );
}
