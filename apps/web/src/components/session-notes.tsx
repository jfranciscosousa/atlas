import { ChevronRightIcon, NotebookTextIcon } from "lucide-react";
import { Link } from "@tanstack/react-router";

import { NoteVisibilityBadge } from "./note-visibility";
import { NewNoteButton } from "./new-note-button";
import { useSessionNotes } from "../hooks/use-notes";

/**
 * The notes of one session, such as encounters and handoffs. The GM creates them, and each
 * stays private to the GM until the GM shares it. A player sees only the notes shared with them.
 */
export function SessionNotes({
  campaignId,
  sessionId,
  isGm,
}: {
  campaignId: string;
  sessionId: string;
  isGm: boolean;
}) {
  const notes = useSessionNotes(campaignId, sessionId).data;

  return (
    <div className="space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <p className="text-sm text-muted-foreground">
          {isGm
            ? "Encounters, handoffs, and other notes for this session. They stay private to you until you share them, and they do not appear in the list of notes."
            : "Notes that the GM shared for this session."}
        </p>
        {isGm && notes.length > 0 && (
          <NewNoteButton campaignId={campaignId} sessionId={sessionId} />
        )}
      </div>
      {notes.length === 0 ? (
        <div
          id="session-notes-empty"
          className="flex flex-col items-start gap-3 rounded-2xl border bg-card p-6"
        >
          <NotebookTextIcon
            aria-hidden="true"
            className="size-5 text-muted-foreground"
          />
          <p className="text-sm text-muted-foreground">
            {isGm
              ? "No notes for this session yet."
              : "The GM has not shared any notes for this session."}
          </p>
          {isGm && (
            <NewNoteButton campaignId={campaignId} sessionId={sessionId} />
          )}
        </div>
      ) : (
        <ul id="session-note-list" className="grid grid-cols-1 gap-3">
          {notes.map(note => (
            <li key={note.id}>
              <Link
                id={`session-note-${note.id}`}
                to="/campaigns/$campaignId/notes/$noteId"
                params={{ campaignId, noteId: note.id }}
                className="group flex items-center gap-3 rounded-2xl border bg-card p-3.5 shadow-xs transition-all hover:-translate-y-0.5 hover:shadow-md sm:p-4"
              >
                <span className="min-w-0 flex-1 truncate font-heading text-lg font-semibold">
                  {note.title}
                </span>
                <NoteVisibilityBadge
                  visibility={note.visibility}
                  characterName={note.characterName}
                />
                <ChevronRightIcon
                  aria-hidden="true"
                  className="size-5 text-muted-foreground transition-transform group-hover:translate-x-0.5 max-sm:hidden"
                />
              </Link>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
