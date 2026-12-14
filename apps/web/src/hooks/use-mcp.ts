import {
  getMcpClient,
  listMcpConnections,
  revokeMcpConnection,
} from "@atlas/api-client";

import { rpcQuery, suspenseHook, useRpcMutation } from "../lib/rpc-query.ts";

const fields = ["id", "clientName", "insertedAt", "lastUsedAt"] as const;

export function mcpConnectionsQueryOptions(userId: string) {
  return rpcQuery(listMcpConnections)(
    { fields: [...fields] },
    "Could not load your MCP connections.",
    { scope: userId }
  );
}

export const useMcpConnections = suspenseHook(mcpConnectionsQueryOptions);

export function useMcpConnectionRevoke(userId: string) {
  return useRpcMutation(
    revokeMcpConnection,
    (run, id: string) => run({ identity: id }),
    "Could not revoke the connection.",
    { invalidate: [mcpConnectionsQueryOptions(userId).queryKey] }
  );
}

export function mcpClientQueryOptions(clientId: string) {
  return rpcQuery(getMcpClient)(
    { getBy: { id: clientId }, fields: ["name"] },
    "This app is not known to Atlas."
  );
}
