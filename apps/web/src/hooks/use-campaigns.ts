import {
  createCampaign,
  getCampaign,
  getImageUrl,
  listCampaigns,
} from "@atlas/api-client";

import { rpcOptions } from "../lib/rpc.ts";
import {
  rpcKey,
  rpcQuery,
  suspenseHook,
  liveDocument,
  useRpcMutation,
} from "../lib/rpc-query.ts";

export type Section = "description" | "progress_rewards";
type Meta = Parameters<typeof rpcOptions>[0];

export const campaignsKey = (userId: string) =>
  rpcKey(listCampaigns, undefined, userId);

export function campaignsQueryOptions(userId: string) {
  return rpcQuery(listCampaigns)(
    { fields: ["id", "name", "isGm"] },
    "Could not load your campaigns.",
    { scope: userId, staleTime: 30_000 }
  );
}

export const useCampaignsList = suspenseHook(campaignsQueryOptions);

export function useCampaignCreate(userId: string) {
  return useRpcMutation(
    createCampaign,
    (run, name: string) => run({ input: { name }, fields: ["id"] }),
    "Could not create the campaign.",
    { invalidate: [campaignsKey(userId)] }
  );
}

export function campaignQueryOptions(campaignId: string) {
  return rpcQuery(getCampaign)(
    {
      getBy: { id: campaignId },
      fields: [
        "id",
        "name",
        "isGm",
        "gmName",
        "descriptionJson",

        "progressRewardsJson",
      ],
    },
    "Campaign not found.",
    liveDocument
  );
}

export const useCampaign = suspenseHook(campaignQueryOptions);

export async function fetchImageUrl(
  meta: Meta,
  imageId: string
): Promise<string> {
  const result = await getImageUrl({
    ...rpcOptions(meta),
    input: { id: imageId },
  });
  if (!result.success)
    throw new Error(result.errors[0]?.message ?? "Could not load the image.");
  return result.data;
}
