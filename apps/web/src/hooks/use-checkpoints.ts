import { useQuery } from "@tanstack/react-query";
import {
  listCheckpoints,
  readCheckpoint,
  restoreCheckpoint,
  type ListCheckpointsInput,
} from "@atlas/api-client";

import { rpcKey, rpcQuery, useRpcMutation } from "../lib/rpc-query.ts";
import {
  parseCheckpointList,
  parseCheckpointVersion,
} from "../lib/checkpoints.ts";

export type SectionAddress = Pick<
  ListCheckpointsInput,
  "kind" | "id" | "section"
>;

const listKey = (address: SectionAddress) =>
  rpcKey(listCheckpoints, { input: address });

function listOptions(address: SectionAddress) {
  return rpcQuery(
    listCheckpoints,
    run => run({ input: { ...address, limit: 50 } }),
    { fallback: "Could not load the history.", staleTime: 0 }
  );
}

export function useCheckpointList(address: SectionAddress, enabled: boolean) {
  const options = listOptions(address);
  return useQuery({
    ...options,
    enabled,
    select: parseCheckpointList,
  });
}

export function useCheckpointVersion(
  address: SectionAddress,
  checkpointId: string | undefined
) {
  const options = rpcQuery(
    readCheckpoint,
    run => run({ input: { ...address, checkpointId: checkpointId ?? "" } }),
    { fallback: "Could not load this version." }
  );
  return useQuery({
    ...options,
    enabled: !!checkpointId,
    select: parseCheckpointVersion,
  });
}

export function useCheckpointRestore(address: SectionAddress) {
  return useRpcMutation(
    restoreCheckpoint,
    (run, variables: { checkpointId: string; expectedRevision?: number }) =>
      run({ input: { ...address, ...variables } }),
    {
      fallback: "Could not restore this version.",
      invalidate: [listKey(address)],
    }
  );
}
