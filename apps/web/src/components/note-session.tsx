import { NativeSelect } from "./ui/native-select";
import { Label } from "./ui/label";
import { Alert, AlertDescription } from "./ui/alert";
import { useSessionsList } from "../hooks/use-sessions";
import { useNoteSession } from "../hooks/use-notes";

/** Links a note to a session, moves it to another, or frees it. Only the GM, for their own note. */
export function NoteSessionSelect({
  campaignId,
  noteId,
  sessionId,
}: {
  campaignId: string;
  noteId: string;
  sessionId: string | null;
}) {
  const sessions = useSessionsList(campaignId).data;
  const setSession = useNoteSession(campaignId, noteId);

  return (
    <div className="space-y-2">
      <Label htmlFor="note-session-select">Session</Label>
      <NativeSelect
        id="note-session-select"
        value={sessionId ?? ""}
        disabled={setSession.isPending}
        onChange={event => setSession.mutate(event.target.value || null)}
      >
        <option value="">None: a note of the campaign</option>
        {sessions.map(session => (
          <option key={session.id} value={session.id}>
            Session {session.number}
            {session.title ? `: ${session.title}` : ""}
          </option>
        ))}
      </NativeSelect>
      {setSession.error && (
        <Alert id="note-session-error" variant="destructive">
          <AlertDescription>{setSession.error.message}</AlertDescription>
        </Alert>
      )}
    </div>
  );
}
