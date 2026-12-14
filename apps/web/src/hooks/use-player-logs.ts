import { createPlayerLog, listPlayerLogs } from "@atlas/api-client";

import {
  rpcQuery,
  suspenseHook,
  liveDocument,
  useRpcMutation,
} from "../lib/rpc-query.ts";

const fields = ["id", "isMine", "authorName", "bodyJson"] as const;

export function playerLogsQueryOptions(sessionId: string) {
  return rpcQuery(listPlayerLogs)(
    { input: { sessionId }, fields: [...fields] },
    "Could not load the player logs.",
    liveDocument
  );
}

export const usePlayerLogs = suspenseHook(playerLogsQueryOptions);

// The new log joins the cached list at once, so its editor opens without a refetch.
export function usePlayerLogCreate(sessionId: string) {
  return useRpcMutation(
    createPlayerLog,
    (run, _: void) => run({ input: { sessionId }, fields: [...fields] }),
    "Could not start your log.",
    {
      onSuccess: (log, queryClient) =>
        queryClient.setQueryData(
          playerLogsQueryOptions(sessionId).queryKey,
          logs => logs && [...logs.filter(({ id }) => id !== log.id), log]
        ),
    }
  );
}
