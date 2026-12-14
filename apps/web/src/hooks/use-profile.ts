import {
  getProfile,
  updateProfile,
  type UpdateProfileInput,
} from "@atlas/api-client";

import { rpcQuery, suspenseHook, useRpcMutation } from "../lib/rpc-query.ts";

const fields = ["id", "email", "displayName", "avatar"] as const;

export function profileQueryOptions(userId: string) {
  return rpcQuery(getProfile)(
    { fields: [...fields] },
    "Could not load your profile.",
    { scope: userId, staleTime: 30_000 }
  );
}

export const useProfile = suspenseHook(profileQueryOptions);

export function useProfileUpdate(userId: string) {
  return useRpcMutation(
    updateProfile,
    (run, input: UpdateProfileInput) =>
      run({ identity: userId, input, fields: [...fields] }),
    "Could not save your profile.",
    {
      onSuccess: (profile, queryClient) =>
        queryClient.setQueryData(profileQueryOptions(userId).queryKey, profile),
    }
  );
}
