import { test } from "vitest";
import { renderToStaticMarkup } from "react-dom/server";
import { createElement } from "react";
import assert from "node:assert/strict";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

import { PreviewContext } from "./preview.ts";
import { sessionsQueryOptions } from "../hooks/use-sessions.ts";
import { notesQueryOptions } from "../hooks/use-notes.ts";
import { useMentionEntries } from "../hooks/use-mentions.ts";
import { entriesQueryOptions } from "../hooks/use-entries.ts";
import { charactersQueryOptions } from "../hooks/use-characters.ts";

const campaignId = "campaign";
type Note = Awaited<
  ReturnType<NonNullable<ReturnType<typeof notesQueryOptions>["queryFn"]>>
>[number];

const scene: Note = {
  id: "scene",
  title: "Private scene",
  sessionId: "session",
  sessionNumber: 1,
  visibility: "me_and_gm",
  characterId: null,
  characterName: null,
  isOwner: true,
  ownerName: "GM",
};
const handout: Note = {
  ...scene,
  id: "handout",
  title: "Handout",
  visibility: "everyone",
};
const archivedScene: Note = {
  ...scene,
  id: "archived-scene",
  title: "Old scene",
};

function renderMention(
  note: Note,
  {
    active,
    archived = [],
    asPlayer = false,
  }: { active: Note[]; archived?: Note[]; asPlayer?: boolean }
) {
  const client = new QueryClient();
  client.setQueryData(charactersQueryOptions(campaignId).queryKey, []);
  client.setQueryData(sessionsQueryOptions(campaignId).queryKey, []);
  client.setQueryData(
    entriesQueryOptions(campaignId, { asPlayer }).queryKey,
    []
  );
  client.setQueryData(
    entriesQueryOptions(campaignId, { asPlayer, archived: true }).queryKey,
    []
  );

  // These cache entries represent the lists returned by list_notes for this reader.
  client.setQueryData(notesQueryOptions(campaignId).queryKey, []);
  client.setQueryData(notesQueryOptions(campaignId, true).queryKey, []);
  client.setQueryData(
    notesQueryOptions(campaignId, false, true).queryKey,
    active
  );
  client.setQueryData(
    notesQueryOptions(campaignId, true, true).queryKey,
    archived
  );

  function MentionLabel() {
    const { loading, describe } = useMentionEntries(campaignId);
    assert.equal(loading, false);
    return describe("note", note.id).label;
  }

  return renderToStaticMarkup(
    createElement(
      QueryClientProvider,
      { client },
      createElement(
        PreviewContext.Provider,
        { value: asPlayer },
        createElement(MentionLabel)
      )
    )
  );
}

test("the GM sees the names of active and archived session notes in mentions", () => {
  const lists = { active: [scene, handout], archived: [archivedScene] };
  for (const note of [scene, handout, archivedScene]) {
    assert.equal(renderMention(note, lists), note.title);
  }
});

test("a player sees the shared handout but not the GM's private scene", () => {
  const lists = { active: [handout] };
  assert.equal(renderMention(scene, lists), "Restricted entry");
  assert.equal(renderMention(handout, lists), handout.title);
});

test("Preview as player does not add GM-only session notes to mentions", () => {
  assert.equal(
    renderMention(scene, { active: [scene, handout], asPlayer: true }),
    "Restricted entry"
  );
});
