import { useSuspenseQuery } from "@tanstack/react-query";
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
  patchMetadata,
  rpcKey,
  rpcQuery,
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
  return rpcQuery(listNotes)(
    {
      input: { campaignId, sessionId },
      fields: [...LIST_FIELDS],
    },
    { fallback: "Could not load the session notes." }
  );
}

export function useSessionNotes(campaignId: string, sessionId: string) {
  return useSuspenseQuery(sessionNotesQueryOptions(campaignId, sessionId));
}

/** Archives or restores a note from the list. Both views refetch. */
function useNoteArchiveChange(
  action: typeof archiveNote | typeof restoreNote,
  campaignId: string
) {
  return useRpcMutation(
    action,
    (run, id: string) => run({ identity: id, fields: ["id"] }),
    {
      fallback: "Could not update the note.",
      invalidate: [notesKey(campaignId)],
    }
  );
}

export function useNoteArchive(campaignId: string) {
  return useNoteArchiveChange(archiveNote, campaignId);
}

export function useNoteRestore(campaignId: string) {
  return useNoteArchiveChange(restoreNote, campaignId);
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
      onSuccess: (data, client) =>
        patchMetadata(noteQueryOptions(data.id))(data, client),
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
  return rpcQuery(getNote)(
    {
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
    },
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
      onSuccess: patchMetadata(noteQueryOptions(noteId)),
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
      onSuccess: patchMetadata(noteQueryOptions(noteId)),
      invalidate: [notesKey(campaignId)],
    }
  );
}
