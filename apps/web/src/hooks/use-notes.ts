import { useSuspenseQuery, type QueryClient } from "@tanstack/react-query";
import {
  archiveNote,
  createNote,
  getNote,
  listNotes,
  renameNote,
  restoreNote,
  setNoteSession,
  setNoteVisibility,
} from "@atlas/api-client";

import { rpcKey, rpcQuery, useRpcMutation } from "../lib/rpc-query.ts";

// Matches every list of one campaign: active, archived, with session notes, and of one session.
const notesKey = (campaignId: string) =>
  rpcKey(listNotes, { input: { campaignId } });

const LIST_FIELDS = [
  "id",
  "title",
  "visibility",
  "characterId",
  "characterName",
  "sessionId",
  "sessionNumber",
  "isOwner",
  "ownerName",
] as const;

/** The lists leave out session notes, unless they ask for them. */
export function notesQueryOptions(
  campaignId: string,
  archived = false,
  includeSessionNotes = false
) {
  return rpcQuery(
    listNotes,
    run =>
      run({
        input: { campaignId, archived, includeSessionNotes },
        fields: [...LIST_FIELDS],
      }),
    { fallback: "Could not load the notes." }
  );
}

export function useNotesList(
  campaignId: string,
  archived: boolean,
  includeSessionNotes = false
) {
  return useSuspenseQuery(
    notesQueryOptions(campaignId, archived, includeSessionNotes)
  );
}

/** The notes of one session that the person may read. */
export function sessionNotesQueryOptions(
  campaignId: string,
  sessionId: string
) {
  return rpcQuery(
    listNotes,
    run =>
      run({
        input: { campaignId, sessionId },
        fields: [...LIST_FIELDS],
      }),
    { fallback: "Could not load the session notes." }
  );
}

export function useSessionNotes(campaignId: string, sessionId: string) {
  return useSuspenseQuery(sessionNotesQueryOptions(campaignId, sessionId));
}

/** Archives or restores a note from the list. Both views refetch. */
export function useNoteArchive(campaignId: string) {
  return useRpcMutation(
    archiveNote,
    (run, id: string) => run({ identity: id, fields: ["id"] }),
    {
      fallback: "Could not update the note.",
      invalidate: [notesKey(campaignId)],
    }
  );
}

export function useNoteRestore(campaignId: string) {
  return useRpcMutation(
    restoreNote,
    (run, id: string) => run({ identity: id, fields: ["id"] }),
    {
      fallback: "Could not update the note.",
      invalidate: [notesKey(campaignId)],
    }
  );
}

export type NoteVisibility = "only_me" | "me_and_gm" | "character" | "everyone";

/** Sets who reads a note. The list and the open note follow. */
export function useNoteVisibility(campaignId: string) {
  return useRpcMutation(
    setNoteVisibility,
    (
      run,
      {
        id,
        visibility,
        characterId,
      }: { id: string; visibility: NoteVisibility; characterId?: string }
    ) =>
      run({
        identity: id,
        input: { visibility, characterId },
        fields: ["id", "visibility", "characterId", "characterName"],
      }),
    {
      fallback: "Could not update the note.",
      // Set the open note directly: a refetch would hand its editor an older body revision.
      onSuccess: ({ id, ...shared }, queryClient) =>
        queryClient.setQueryData(
          noteQueryOptions(id).queryKey,
          note => note && { ...note, ...shared }
        ),
      invalidate: [notesKey(campaignId)],
    }
  );
}

// No list refetch here: the list route reloads on every visit, and a refetch would flash the
// new note in the list before the note page opens.
export function useNoteCreate(
  campaignId: string,
  options: { characterId?: string; sessionId?: string } = {}
) {
  const { characterId, sessionId } = options;
  return useRpcMutation(
    createNote,
    (run, _: void) =>
      run({
        input: {
          campaignId,
          title: "Untitled note",
          // A note made on a character page is shared with that character's player.
          ...(characterId && { visibility: "character", characterId }),
          // A note made on a session page belongs to that session. Only the GM may.
          ...(sessionId && { sessionId }),
        },
        fields: ["id"],
      }),
    { fallback: "Could not create the note." }
  );
}

export function noteQueryOptions(noteId: string) {
  return rpcQuery(
    getNote,
    run =>
      run({
        getBy: { id: noteId },
        fields: [
          "id",
          "campaignId",
          "title",
          "bodyJson",
          "visibility",
          "characterId",
          "characterName",
          "sessionId",
          "sessionNumber",
          "isOwner",
          "ownerName",
        ],
      }),
    {
      fallback: "Note not found.",
      // The editor owns the document after load. A refetch must not replace it.
      staleTime: Infinity,
    }
  );
}

export function useNote(noteId: string) {
  return useSuspenseQuery(noteQueryOptions(noteId));
}

export function useNoteRename(campaignId: string, noteId: string) {
  return useRpcMutation(
    renameNote,
    (run, title: string) =>
      run({ identity: noteId, input: { title }, fields: ["title"] }),
    {
      fallback: "Could not rename the note.",
      // Refetching the note would hand the open editor an older body revision.
      onSuccess: ({ title }, queryClient) =>
        queryClient.setQueryData(
          noteQueryOptions(noteId).queryKey,
          note => note && { ...note, title }
        ),
      invalidate: [notesKey(campaignId)],
    }
  );
}

/** Links a note to a session, moves it to another, or frees it with `null`. GM only. */
export function useNoteSession(campaignId: string, noteId: string) {
  return useRpcMutation(
    setNoteSession,
    (run, sessionId: string | null) =>
      run({
        identity: noteId,
        input: { sessionId },
        fields: ["id", "sessionId", "sessionNumber"],
      }),
    {
      fallback: "Could not move the note.",
      // Set the open note directly: a refetch would hand its editor an older body revision.
      onSuccess: (session, queryClient) =>
        queryClient.setQueryData(
          noteQueryOptions(noteId).queryKey,
          note =>
            note && {
              ...note,
              sessionId: session.sessionId,
              sessionNumber: session.sessionNumber,
            }
        ),
      invalidate: [notesKey(campaignId)],
    }
  );
}
