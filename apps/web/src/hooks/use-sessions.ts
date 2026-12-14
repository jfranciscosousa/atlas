import {
  createSession,
  draftSessionLog,
  getSession,
  listSessions,
  updateSessionDetails,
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

export type SessionSection = "log" | "prep";

const sessionsKey = (campaignId: string) =>
  rpcKey(listSessions, { input: { campaignId } });

export function sessionsQueryOptions(campaignId: string) {
  return rpcQuery(listSessions)(
    {
      input: { campaignId },
      fields: ["id", "number", "title", "playedOn", "status"],
    },
    "Could not load the sessions."
  );
}

export const useSessionsList = suspenseHook(sessionsQueryOptions);

export function useSessionCreate(campaignId: string) {
  return useCreateAndOpen(
    createSession,
    () => ({ campaignId }),
    "Could not create the session."
  );
}

// A player's request for the prep fields comes back empty. Only the GM's page reads them.
export function sessionQueryOptions(sessionId: string) {
  return rpcQuery(getSession)(
    {
      getBy: { id: sessionId },
      fields: [
        "id",
        "campaignId",
        "number",
        "title",
        "playedOn",
        "status",
        "logJson",
        "prepJson",
      ],
    },
    "Session not found.",
    liveDocument
  );
}

export const useSession = suspenseHook(sessionQueryOptions);

export function useSessionDetails(campaignId: string, sessionId: string) {
  return useRpcMutation(
    updateSessionDetails,
    (
      run,
      input: {
        title?: string | null;
        playedOn?: string | null;
        status?: "in_prep" | "done";
      }
    ) =>
      run({
        identity: sessionId,
        input,
        fields: ["title", "playedOn", "status"],
      }),
    "Could not update the session.",
    metadataWrite(sessionQueryOptions(sessionId), sessionsKey(campaignId))
  );
}

// The draft is Markdown. The conflicts are contradictions between the logs. The GM reviews both. Nothing is saved until the GM accepts it.
export function useSessionDraftLog(sessionId: string) {
  return useRpcMutation(
    draftSessionLog,
    (run, _: void) =>
      run({
        input: { id: sessionId },
        fields: ["draft", "conflicts"],
      }),
    "Could not draft the log."
  );
}
