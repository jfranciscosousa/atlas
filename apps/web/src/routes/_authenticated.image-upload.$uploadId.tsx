import { createFileRoute } from "@tanstack/react-router";
import { useMutation, useQuery } from "@tanstack/react-query";

import { rpcOptions } from "../lib/rpc";
import { MAX_IMAGE_BYTES } from "../lib/images";
import { usePageTitle } from "../hooks/use-page-title";
import { Input } from "../components/ui/input";
import { Button } from "../components/ui/button";
import { Alert, AlertDescription } from "../components/ui/alert";
import { NotFound } from "../components/not-found";

export const Route = createFileRoute("/_authenticated/image-upload/$uploadId")({
  remountDeps: ({ params }) => params.uploadId,
  component: ImageUpload,
});

function ImageUpload() {
  const { uploadId } = Route.useParams();
  const url = `/api/image-uploads/${encodeURIComponent(uploadId)}`;
  const status = useQuery({
    queryKey: ["image-upload", uploadId],
    retry: false,
    queryFn: async () => {
      const response = await fetch(url, {
        headers: { Accept: "application/json" },
        cache: "no-store",
      });
      if (response.status === 404) return null;
      if (!response.ok)
        throw new Error(
          "Could not check the upload request. Reload to try again."
        );
      const data: { complete: boolean } = await response.json();
      return data;
    },
  });
  if (status.isSuccess && !status.data)
    return (
      <NotFound
        title="Image upload not found"
        description="The link may have expired. Ask the connected app for a new one."
      />
    );

  return (
    <UploadForm
      url={url}
      status={{
        pending: status.isPending,
        complete: status.data?.complete,
        error: status.error,
      }}
    />
  );
}

function UploadForm({
  url,
  status,
}: {
  url: string;
  status: {
    pending: boolean;
    complete: boolean | undefined;
    error: Error | null;
  };
}) {
  const upload = useMutation({
    mutationFn: async (file: File, { meta }) => {
      if (file.size > MAX_IMAGE_BYTES)
        throw new Error("The image is larger than 25 MiB.");
      const { headers, fetchOptions } = rpcOptions(meta);
      const body = new FormData();
      body.append("file", file);
      const response = await fetch(url, {
        ...fetchOptions,
        headers: { ...headers, Accept: "application/json" },
        method: "POST",
        body,
      });
      if (!response.ok) {
        const data = await response.json().catch(() => ({}));
        throw new Error(data.error ?? "Could not upload the image. Try again.");
      }
    },
  });
  const complete = upload.isSuccess || status.complete;
  const error = status.error ?? upload.error;
  usePageTitle(status.error ? "Connection error" : "Upload image");

  return (
    <section className="mx-auto flex max-w-md flex-col gap-4 py-10">
      <h1 className="text-3xl font-semibold">Upload image</h1>
      {status.pending && <p>Checking the upload request…</p>}
      {complete && (
        <p role="status">
          Image uploaded. Return to the connected app to insert it.
        </p>
      )}
      {error && (
        <Alert variant="destructive">
          <AlertDescription>{error.message}</AlertDescription>
        </Alert>
      )}
      {!status.pending && !status.error && !complete && (
        <form
          className="flex flex-col items-start gap-4"
          onSubmit={event => {
            event.preventDefault();
            const file = new FormData(event.currentTarget).get("file");
            if (file instanceof File) upload.mutate(file);
          }}
        >
          <label htmlFor="image-upload-file">
            Choose an image up to 25 MiB
          </label>
          <Input
            id="image-upload-file"
            name="file"
            type="file"
            accept="image/jpeg,image/png,image/webp,image/gif,image/svg+xml,image/avif"
            required
            disabled={upload.isPending}
          />
          <Button type="submit" isLoading={upload.isPending}>
            Upload
          </Button>
        </form>
      )}
    </section>
  );
}
