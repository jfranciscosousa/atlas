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

import {
  metadataWrite,
  rpcKey,
  rpcQuery,
  suspenseHook,
  liveDocument,
  useCreateAndOpen,
  useRpcMutation,
} from "../lib/rpc-query.ts";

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
  return rpcQuery(listNotes)(
    {
      input: { campaignId, archived, includeSessionNotes },
      fields: [...LIST_FIELDS],
    },
    "Could not load the notes."
  );
}

export const useNotesList = suspenseHook(notesQueryOptions);

/** The notes of one session that the person may read. */
export function sessionNotesQueryOptions(
  campaignId: string,
  sessionId: string
) {
  return rpcQuery(listNotes)(
    {
      input: { campaignId, sessionId },
      fields: [...LIST_FIELDS],
    },
    "Could not load the session notes."
  );
}

export const useSessionNotes = suspenseHook(sessionNotesQueryOptions);

/** Archives or restores a note from the list. Both views refetch. */
export function useNoteArchiveChange(campaignId: string, archived: boolean) {
  return useRpcMutation(
    archived ? restoreNote : archiveNote,
    (run, id: string) => run({ identity: id, fields: ["id"] }),
    "Could not update the note.",
    { invalidate: [notesKey(campaignId)] }
  );
}

export type NoteVisibility = "only_me" | "me_and_gm" | "character" | "everyone";

function noteWrite(campaignId: string, noteId: string) {
  return metadataWrite(noteQueryOptions(noteId), notesKey(campaignId));
}

export function useNoteVisibility(campaignId: string, noteId: string) {
  return useRpcMutation(
    setNoteVisibility,
    (run, input: { visibility: NoteVisibility; characterId?: string }) =>
      run({
        identity: noteId,
        input,
        fields: ["visibility", "characterId", "characterName"],
      }),
    "Could not update the note.",
    noteWrite(campaignId, noteId)
  );
}

export function useNoteCreate(
  campaignId: string,
  options: { characterId?: string; sessionId?: string } = {}
) {
  const { characterId, sessionId } = options;
  return useCreateAndOpen(
    createNote,
    () => ({
      campaignId,
      title: "Untitled note",
      // A note made on a character page is shared with that character's player.
      ...(characterId && { visibility: "character", characterId }),
      // A note made on a session page belongs to that session. Only the GM may.
      ...(sessionId && { sessionId }),
    }),
    "Could not create the note."
  );
}

export function noteQueryOptions(noteId: string) {
  return rpcQuery(getNote)(
    {
      getBy: { id: noteId },
      fields: [...LIST_FIELDS, "campaignId", "bodyJson"],
    },
    "Note not found.",
    liveDocument
  );
}

export const useNote = suspenseHook(noteQueryOptions);

export function useNoteRename(campaignId: string, noteId: string) {
  return useRpcMutation(
    renameNote,
    (run, title: string) =>
      run({ identity: noteId, input: { title }, fields: ["title"] }),
    "Could not rename the note.",
    noteWrite(campaignId, noteId)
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
    "Could not move the note.",
    noteWrite(campaignId, noteId)
  );
}
