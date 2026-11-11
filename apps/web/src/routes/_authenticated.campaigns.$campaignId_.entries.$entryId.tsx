import { createFileRoute } from "@tanstack/react-router";

import { loadEntryPage } from "../lib/entry-route";
import { loadEditor } from "../components/rich-text-editor-loader";
import { NotFound } from "../components/not-found";
import { EntryPage } from "../components/entry-page";

export const Route = createFileRoute(
  "/_authenticated/campaigns/$campaignId_/entries/$entryId"
)({
  // Saving does not update the cached entry, so a kept route would show old text.
  gcTime: 0,
  staleTime: 0,
  loader: async ({ context, params }) => {
    const editor = loadEditor();
    await loadEntryPage(context.queryClient, params, false);
    await editor;
  },
  notFoundComponent: () => <NotFound title="Entry not found" />,
  component: EntryRoute,
});

function EntryRoute() {
  const { campaignId, entryId } = Route.useParams();
  return <EntryPage campaignId={campaignId} entryId={entryId} />;
}
