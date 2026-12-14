import {
  archiveSkill,
  createSkill,
  getSkill,
  listSkills,
  restoreSkill,
  updateSkill,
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

// Skills belong to an account, so the user scopes every list. It matches the active and the
// archived list.
const skillsKey = (userId: string) => rpcKey(listSkills, undefined, userId);

export function skillsQueryOptions(userId: string, archived = false) {
  return rpcQuery(listSkills)(
    {
      input: { archived },
      fields: ["id", "name", "description"],
    },
    "Could not load the skills.",
    { scope: userId }
  );
}

export const useSkillsList = suspenseHook(skillsQueryOptions);

/** Archives or restores a skill from the list. Both views refetch. */
export function useSkillArchiveChange(userId: string, archived: boolean) {
  return useRpcMutation(
    archived ? restoreSkill : archiveSkill,
    (run, id: string) => run({ identity: id, fields: ["id"] }),
    "Could not update the skill.",
    { invalidate: [skillsKey(userId)] }
  );
}

export function useSkillCreate() {
  return useCreateAndOpen(
    createSkill,
    () => ({ name: "Untitled skill", description: "" }),
    "Could not create the skill."
  );
}

export function skillQueryOptions(skillId: string) {
  return rpcQuery(getSkill)(
    {
      getBy: { id: skillId },
      fields: ["id", "name", "description", "bodyJson"],
    },
    "Skill not found.",
    liveDocument
  );
}

export const useSkill = suspenseHook(skillQueryOptions);

/** Saves the name and the description. The open skill keeps its body. */
export function useSkillUpdate(userId: string, skillId: string) {
  return useRpcMutation(
    updateSkill,
    (run, input: { name: string; description: string }) =>
      run({ identity: skillId, input, fields: ["name", "description"] }),
    "Could not save the skill.",
    metadataWrite(skillQueryOptions(skillId), skillsKey(userId))
  );
}
