import { useSuspenseQuery } from "@tanstack/react-query";
import {
  archiveSkill,
  createSkill,
  getSkill,
  listSkills,
  restoreSkill,
  updateSkill,
} from "@atlas/api-client";

import {
  patchMetadata,
  rpcKey,
  rpcQuery,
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
    { fallback: "Could not load the skills.", scope: userId }
  );
}

export function useSkillsList(userId: string, archived: boolean) {
  return useSuspenseQuery(skillsQueryOptions(userId, archived));
}

/** Archives or restores a skill from the list. Both views refetch. */
function useSkillArchiveChange(
  action: typeof archiveSkill | typeof restoreSkill,
  userId: string
) {
  return useRpcMutation(
    action,
    (run, id: string) => run({ identity: id, fields: ["id"] }),
    {
      fallback: "Could not update the skill.",
      invalidate: [skillsKey(userId)],
    }
  );
}

export function useSkillArchive(userId: string) {
  return useSkillArchiveChange(archiveSkill, userId);
}

export function useSkillRestore(userId: string) {
  return useSkillArchiveChange(restoreSkill, userId);
}

// No list refetch here: the list route reloads on every visit, and a refetch would flash the
// new skill in the list before its page opens.
export function useSkillCreate() {
  return useRpcMutation(
    createSkill,
    (run, _: void) =>
      run({
        input: { name: "Untitled skill", description: "" },
        fields: ["id"],
      }),
    { fallback: "Could not create the skill." }
  );
}

export function skillQueryOptions(skillId: string) {
  return rpcQuery(getSkill)(
    {
      getBy: { id: skillId },
      fields: ["id", "name", "description", "bodyJson"],
    },
    {
      fallback: "Skill not found.",
      // The editor owns the document after load. A refetch must not replace it.
      staleTime: Infinity,
    }
  );
}

export function useSkill(skillId: string) {
  return useSuspenseQuery(skillQueryOptions(skillId));
}

/** Saves the name and the description. The open skill keeps its body. */
export function useSkillUpdate(userId: string, skillId: string) {
  return useRpcMutation(
    updateSkill,
    (run, input: { name: string; description: string }) =>
      run({ identity: skillId, input, fields: ["name", "description"] }),
    {
      fallback: "Could not save the skill.",
      onSuccess: patchMetadata(skillQueryOptions(skillId)),
      invalidate: [skillsKey(userId)],
    }
  );
}
