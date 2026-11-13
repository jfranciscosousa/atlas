import type { BlockNoteDocument } from "./blocknote-schema";

export type Checkpoint = {
  id: string;
  revision: number;
  insertedAt: string;
  preview: string;
};

export type CheckpointList = { revision: number; checkpoints: Checkpoint[] };

export type CheckpointVersion = {
  id: string;
  revision: number;
  insertedAt: string;
  blocks: BlockNoteDocument;
};

type Raw = Record<string, unknown>;

/** The server sends snake_case keys inside a generic result. */
export function parseCheckpointList(data: Raw): CheckpointList {
  const rows = Array.isArray(data.checkpoints)
    ? (data.checkpoints as Raw[])
    : [];
  return {
    revision: Number(data.revision ?? 0),
    checkpoints: rows.map(row => ({
      id: String(row.id),
      revision: Number(row.revision),
      insertedAt: String(row.inserted_at),
      preview: typeof row.preview === "string" ? row.preview : "",
    })),
  };
}

export function parseCheckpointVersion(data: Raw): CheckpointVersion {
  return {
    id: String(data.id),
    revision: Number(data.revision),
    insertedAt: String(data.inserted_at),
    blocks: Array.isArray(data.blocks)
      ? (data.blocks as BlockNoteDocument)
      : [],
  };
}

/** `Atlas.RichText.Checkpoints.forbidden_message/0` must send this exact text. */
export const FORBIDDEN_MESSAGE =
  "is not a section that exists and that you may change";

/** The server gives the same error to a person who may not change the section. */
export const isForbidden = (message: string | undefined) =>
  message === FORBIDDEN_MESSAGE;

export const previewText = (preview: string) =>
  preview.trim() || "(Empty text)";
