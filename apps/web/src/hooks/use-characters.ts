import {
  claimCharacter,
  createCharacter,
  createUnclaimedCharacter,
  getCharacter,
  listCharacters,
  renameCharacter,
  setCharacterStatus,
} from "@atlas/api-client";

import { campaignsKey } from "./use-campaigns.ts";
import {
  metadataWrite,
  rpcKey,
  rpcQuery,
  suspenseHook,
  liveDocument,
  useCreateAndOpen,
  useRpcMutation,
} from "../lib/rpc-query.ts";

const charactersKey = (campaignId: string) =>
  rpcKey(listCharacters, { input: { campaignId } });

export function charactersQueryOptions(campaignId: string) {
  return rpcQuery(listCharacters)(
    {
      input: { campaignId },
      fields: ["id", "name", "status", "playerName", "isMine", "claimed"],
    },
    "Could not load the characters."
  );
}

export const useCharactersList = suspenseHook(charactersQueryOptions);

export function useCharacterCreate(campaignId: string) {
  return useCreateAndOpen(
    createCharacter,
    () => ({ campaignId }),
    "Could not create the character."
  );
}

// The GM prepares a character for a person who has no account yet.
export function useUnclaimedCharacterCreate(campaignId: string) {
  return useCreateAndOpen(
    createUnclaimedCharacter,
    (playerLabel: string) => ({ campaignId, playerLabel }),
    "Could not create the character."
  );
}

export function useClaimCharacter(userId: string) {
  return useRpcMutation(
    claimCharacter,
    (run, token: string) =>
      run({ input: { token }, fields: ["id", "campaignId"] }),
    "Could not claim the character.",
    { invalidate: [campaignsKey(userId)] }
  );
}

export type CharacterSection = "description" | "secret_notes";

// A player's request for the secret notes comes back empty. Only the GM's page reads them.
export function characterQueryOptions(characterId: string) {
  return rpcQuery(getCharacter)(
    {
      getBy: { id: characterId },
      fields: [
        "id",
        "campaignId",
        "name",
        "status",
        "playerName",
        "isMine",
        "claimed",
        "claimPath",
        "descriptionJson",
        "secretNotesJson",
      ],
    },
    "Character not found.",
    liveDocument
  );
}

export const useCharacter = suspenseHook(characterQueryOptions);

export function useCharacterSetStatus(campaignId: string, characterId: string) {
  return useRpcMutation(
    setCharacterStatus,
    (run, status: "active" | "retired" | "dead") =>
      run({ identity: characterId, input: { status }, fields: ["status"] }),
    "Could not change the status.",
    metadataWrite(characterQueryOptions(characterId), charactersKey(campaignId))
  );
}

export function useCharacterRename(campaignId: string, characterId: string) {
  return useRpcMutation(
    renameCharacter,
    (run, name: string | null) =>
      run({ identity: characterId, input: { name }, fields: ["name"] }),
    "Could not rename the character.",
    metadataWrite(characterQueryOptions(characterId), charactersKey(campaignId))
  );
}
