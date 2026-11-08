import { useMemo, useState } from "react";
import { cn } from "cn";
import { useQueryClient } from "@tanstack/react-query";
import { BlockNoteView } from "@blocknote/shadcn";
import { useCreateBlockNote } from "@blocknote/react";

import { Skeleton } from "./ui/skeleton";
import {
  Sheet,
  SheetContent,
  SheetDescription,
  SheetFooter,
  SheetHeader,
  SheetTitle,
} from "./ui/sheet";
import { Button } from "./ui/button";
import { Alert, AlertDescription } from "./ui/alert";
import { createImageResolver } from "../lib/images";
import { formatExactly, formatWhen } from "../lib/entry-dates";
import { schema } from "../lib/editor-schema";
import { isForbidden, previewText } from "../lib/checkpoints";
import { useTheme } from "../hooks/use-theme";
import {
  useCheckpointList,
  useCheckpointRestore,
  useCheckpointVersion,
  type SectionAddress,
} from "../hooks/use-checkpoints";
import { fetchImageUrl } from "../hooks/use-campaigns";

type Props = {
  address: SectionAddress;
  label: string;
  open: boolean;
  onOpenChange: (open: boolean) => void;
  /** Runs around the restore call, so the editor can reload the text it shows. */
  onRestore: (restore: () => Promise<unknown>) => Promise<void>;
};

function VersionPreview({
  address,
  checkpointId,
}: {
  address: SectionAddress;
  checkpointId: string;
}) {
  const queryClient = useQueryClient();
  const { resolvedTheme } = useTheme();
  const version = useCheckpointVersion(address, checkpointId);
  const resolveFileUrl = useMemo(
    () =>
      createImageResolver({
        fetchUrl: id =>
          fetchImageUrl(queryClient.getDefaultOptions().mutations?.meta, id),
      }),
    [queryClient]
  );

  if (version.isPending)
    return <Skeleton id="history-preview-loading" className="h-32" />;
  if (version.isError)
    return (
      <Alert id="history-preview-error" variant="destructive">
        <AlertDescription>{version.error.message}</AlertDescription>
      </Alert>
    );

  return (
    <PreviewEditor
      key={checkpointId}
      blocks={version.data.blocks}
      theme={resolvedTheme}
      resolveFileUrl={resolveFileUrl}
    />
  );
}

function PreviewEditor({
  blocks,
  theme,
  resolveFileUrl,
}: {
  blocks: Array<Record<string, unknown>>;
  theme: "light" | "dark";
  resolveFileUrl: ReturnType<typeof createImageResolver>;
}) {
  const editor = useCreateBlockNote({
    schema,
    resolveFileUrl,
    initialContent: blocks.length
      ? (blocks as unknown as NonNullable<
          Parameters<typeof useCreateBlockNote>[0]
        >["initialContent"])
      : undefined,
  });
  return (
    <div
      id="history-preview"
      className="rounded-xl border bg-card py-3 [&_.bn-editor]:min-h-24"
    >
      <BlockNoteView editor={editor} theme={theme} editable={false} />
    </div>
  );
}

export function HistoryPanel({
  address,
  label,
  open,
  onOpenChange,
  onRestore,
}: Props) {
  const history = useCheckpointList(address, open);
  const restore = useCheckpointRestore(address);
  const [selected, setSelected] = useState<string>();
  const [confirming, setConfirming] = useState(false);
  const [restored, setRestored] = useState(false);
  // Errors that happen before the restore call: unsaved edits, or a failed read of the revision.
  const [failure, setFailure] = useState<string>();

  const list = history.data;
  const checkpoint = list?.checkpoints.find(item => item.id === selected);

  const choose = (id: string) => {
    setSelected(id);
    setConfirming(false);
    setRestored(false);
    setFailure(undefined);
    restore.reset();
  };

  const confirm = async () => {
    if (!checkpoint || !list) return;
    setFailure(undefined);
    let called = false;
    try {
      await onRestore(async () => {
        // The editor has sent its local edits by now, so the revision includes them.
        const current = await history.refetch();
        if (!current.data) throw current.error;
        called = true;
        return restore.mutateAsync({
          checkpointId: checkpoint.id,
          expectedRevision: current.data.revision,
        });
      });
    } catch (error) {
      // The mutation state shows a failed restore call. Other errors show here.
      if (!called)
        setFailure(
          error instanceof Error ? error.message : "Could not restore."
        );
      return;
    }
    setConfirming(false);
    setRestored(true);
  };

  const forbidden = isForbidden(history.error?.message);

  return (
    <Sheet open={open} onOpenChange={onOpenChange}>
      <SheetContent className="data-[side=right]:w-full data-[side=right]:sm:max-w-xl">
        <SheetHeader>
          <SheetTitle>History: {label}</SheetTitle>
          <SheetDescription>
            Earlier versions of this text. Atlas saves one after a pause in
            editing, and every few minutes of editing.
          </SheetDescription>
        </SheetHeader>
        <div className="flex min-h-0 flex-1 flex-col gap-4 overflow-y-auto px-4">
          {history.isPending && (
            <div id="history-loading" className="space-y-2">
              <Skeleton className="h-12" />
              <Skeleton className="h-12" />
              <Skeleton className="h-12" />
            </div>
          )}
          {history.isError && (
            <Alert id="history-error" variant="destructive">
              <AlertDescription>
                {forbidden
                  ? "You may not change this text, so you cannot see its history."
                  : history.error.message}
              </AlertDescription>
              {!forbidden && (
                <Button variant="outline" onClick={() => history.refetch()}>
                  Try again
                </Button>
              )}
            </Alert>
          )}
          {list && list.checkpoints.length === 0 && (
            <p id="history-empty" className="text-sm text-muted-foreground">
              No earlier versions yet. They appear after you edit this text.
            </p>
          )}
          {list && list.checkpoints.length > 0 && (
            <ul id="history-list" className="space-y-1">
              {list.checkpoints.map(item => (
                <li key={item.id}>
                  <button
                    type="button"
                    aria-pressed={item.id === selected}
                    onClick={() => choose(item.id)}
                    className={cn(
                      "w-full rounded-lg border px-3 py-2 text-left text-sm transition-colors hover:bg-muted",
                      item.id === selected && "border-primary bg-muted"
                    )}
                  >
                    <span className="flex items-baseline justify-between gap-3 text-xs text-muted-foreground">
                      <time
                        dateTime={item.insertedAt}
                        title={formatExactly(item.insertedAt)}
                      >
                        {formatWhen(item.insertedAt)}
                      </time>
                      <span>Revision {item.revision}</span>
                    </span>
                    <span className="mt-0.5 line-clamp-2 break-words">
                      {previewText(item.preview)}
                    </span>
                  </button>
                </li>
              ))}
            </ul>
          )}
          {checkpoint && (
            <VersionPreview address={address} checkpointId={checkpoint.id} />
          )}
        </div>
        {checkpoint && (
          <SheetFooter>
            {restored && (
              <p id="history-restored" role="status" className="text-sm">
                Restored. The text now shows this version.
              </p>
            )}
            {(failure || restore.isError) && (
              <Alert id="history-restore-error" variant="destructive">
                <AlertDescription>
                  {failure ?? restore.error?.message}
                </AlertDescription>
              </Alert>
            )}
            {confirming ? (
              <div className="space-y-2">
                <p className="text-sm">
                  Restore this version? Atlas saves the current text to the
                  history first.
                </p>
                <div className="flex gap-2">
                  <Button
                    id="history-restore-confirm"
                    disabled={restore.isPending}
                    onClick={confirm}
                  >
                    {restore.isPending ? "Restoring…" : "Restore"}
                  </Button>
                  <Button
                    variant="outline"
                    disabled={restore.isPending}
                    onClick={() => setConfirming(false)}
                  >
                    Cancel
                  </Button>
                </div>
              </div>
            ) : (
              <Button id="history-restore" onClick={() => setConfirming(true)}>
                Restore this version
              </Button>
            )}
          </SheetFooter>
        )}
      </SheetContent>
    </Sheet>
  );
}
