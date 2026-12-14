import {
  archiveEntry,
  createEntry,
  getEntry,
  listEntries,
  renameEntry,
  restoreEntry,
  search,
  setEntryHidden,
} from "@atlas/api-client";

import type { EntryKind } from "../lib/entry-kinds.ts";

import {
  metadataWrite,
  rpcKey,
  rpcQuery,
  suspenseHook,
  liveDocument,
  useCreateAndOpen,
  useRpcMutation,
} from "../lib/rpc-query.ts";
import { DEFAULT_ENTRY_SORT, type EntrySort } from "../lib/entry-sort.ts";

function entryWrite(campaignId: string, entryId?: string) {
  // Renames, visibility and archive changes also affect search across campaigns.
  const invalidate = [
    rpcKey(listEntries, { input: { campaignId } }),
    rpcKey(search),
  ];
  return entryId
    ? metadataWrite(entryQueryOptions(entryId), ...invalidate)
    : { invalidate };
}

type ListOptions = {
  kind?: EntryKind;
  archived?: boolean;
  asPlayer?: boolean;
  sort?: EntrySort;
};

export function entriesQueryOptions(
  campaignId: string,
  options: ListOptions = {}
) {
  const {
    kind,
    archived = false,
    asPlayer = false,
    sort = DEFAULT_ENTRY_SORT,
  } = options;
  return rpcQuery(listEntries)(
    {
      input: {
        campaignId,
        archived,
        // The GM lists what a player reads, for Preview as player.
        ...(asPlayer && { asPlayer }),
        ...(kind && { kind }),
        // The default leaves no trace, so other lists keep one cache entry.
        ...(sort !== DEFAULT_ENTRY_SORT && { sort }),
      },
      fields: [
        "id",
        "kind",
        "name",
        "hidden",
        "shown",
        "insertedAt",
        "editedAt",
        "lastSessionNumber",
      ],
    },
    "Could not load the entries."
  );
}

export const useEntriesList = suspenseHook(entriesQueryOptions);

export type EntrySection = "description" | "secret_notes";

const ENTRY_FIELDS = [
  "id",
  "campaignId",
  "kind",
  "name",
  "hidden",
  "shown",
  "archivedAt",
  "descriptionJson",
  "secretNotesJson",
] as const;

export function entryQueryOptions(entryId: string) {
  return rpcQuery(getEntry)(
    { getBy: { id: entryId }, fields: [...ENTRY_FIELDS] },
    "Entry not found.",
    liveDocument
  );
}

export const useEntry = suspenseHook(entryQueryOptions);

const FIELDS_AFTER_WRITE = ["name", "hidden", "shown", "archivedAt"] as const;

export function useEntryCreate(campaignId: string) {
  return useCreateAndOpen(
    createEntry,
    ({ kind, name }: { kind: EntryKind; name: string }) => ({
      campaignId,
      kind,
      name,
    }),
    "Could not create the entry."
  );
}

export function useEntryRename(campaignId: string, entryId: string) {
  return useRpcMutation(
    renameEntry,
    (run, name: string) =>
      run({ identity: entryId, input: { name }, fields: ["name"] }),
    "Could not rename the entry.",
    entryWrite(campaignId, entryId)
  );
}

/** Shows an entry to the players, or hides it again. The list and the open entry follow. */
export function useEntryHidden(campaignId: string, entryId: string) {
  return useRpcMutation(
    setEntryHidden,
    (run, hidden: boolean) =>
      run({
        identity: entryId,
        input: { hidden },
        fields: [...FIELDS_AFTER_WRITE],
      }),
    "Could not update the entry.",
    entryWrite(campaignId, entryId)
  );
}

/**
 * Archives or restores an entry. Every list refetches. Pass the ID of the open entry to update
 * its page too.
 */
export function useEntryArchiveChange(
  campaignId: string,
  archived: boolean,
  openEntryId?: string
) {
  return useRpcMutation(
    archived ? restoreEntry : archiveEntry,
    (run, id: string) =>
      run({ identity: id, fields: ["id", "archivedAt", "shown"] }),
    "Could not update the entry.",
    entryWrite(campaignId, openEntryId)
  );
}
