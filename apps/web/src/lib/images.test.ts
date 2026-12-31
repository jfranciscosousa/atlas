import { test, vi } from "vitest";
import assert from "node:assert/strict";

import { createImageResolver, uploadImage } from "./images.ts";

test("an upload posts multipart with the CSRF token and returns a stable reference", async () => {
  const request = vi.fn(async (_url: RequestInfo | URL, _init?: RequestInit) =>
    Response.json({ id: "img-1" }, { status: 201 })
  );
  const file = new File(["x"], "a.png", { type: "image/png" });

  const reference = await uploadImage({
    file,
    csrfToken: "csrf",
    fetchImpl: request as unknown as typeof fetch,
  });

  assert.equal(reference, "atlas-image:img-1");
  const [url, init] = request.mock.calls[0]!;
  assert.equal(url, "/api/images");
  assert.equal(init?.method, "POST");
  assert.equal(init?.credentials, "same-origin");
  assert.equal(
    (init?.headers as Record<string, string> | undefined)?.["x-csrf-token"],
    "csrf"
  );
  assert.ok(init?.body instanceof FormData);
});

test("an upload shows the server message when it fails", async () => {
  const fetchImpl = (async () =>
    Response.json(
      { error: "Use a JPEG, PNG, WebP, GIF, SVG or AVIF image." },
      { status: 415 }
    )) as unknown as typeof fetch;

  await assert.rejects(
    uploadImage({
      file: new File(["x"], "a.pdf"),
      csrfToken: "csrf",
      fetchImpl,
    }),
    /Use a JPEG/
  );
});

test("an upload over 25 MB is refused before any request", async () => {
  const fetchImpl = (async () => {
    throw new Error("must not be called");
  }) as unknown as typeof fetch;
  const big = new File([new Uint8Array(25 * 1024 * 1024 + 1)], "big.png");

  await assert.rejects(
    uploadImage({
      file: big,
      csrfToken: "csrf",
      fetchImpl,
    }),
    /25 MB/
  );
});

test("a signed URL is cached and requested again after its lifetime", async () => {
  let time = 0;
  let calls = 0;
  const resolve = createImageResolver({
    ttlMs: 1000,
    now: () => time,
    fetchUrl: async id => {
      calls++;
      return `/api/images/${id}-${calls}`;
    },
  });

  assert.equal(await resolve("atlas-image:a"), "/api/images/a-1");
  assert.equal(await resolve("atlas-image:a"), "/api/images/a-1");
  time = 1001;
  assert.equal(await resolve("atlas-image:a"), "/api/images/a-2");
});

test("an address that is not an image reference stays as it is", async () => {
  const resolve = createImageResolver({
    fetchUrl: async () => assert.fail("must not fetch"),
  });
  assert.equal(
    await resolve("https://example.com/x.png"),
    "https://example.com/x.png"
  );
});

test("a failed signed URL request is tried again", async () => {
  let fail = true;
  const resolve = createImageResolver({
    fetchUrl: async id => {
      if (fail) throw new Error("denied");
      return `/api/images/${id}`;
    },
  });

  await assert.rejects(resolve("atlas-image:b"), /denied/);
  fail = false;
  assert.equal(await resolve("atlas-image:b"), "/api/images/b");
});

test("a primed reference resolves to the local URL without a fetch", async () => {
  const resolve = createImageResolver({
    fetchUrl: async () => assert.fail("must not fetch"),
  });
  resolve.prime("atlas-image:p", "blob:local");
  assert.equal(await resolve("atlas-image:p"), "blob:local");
});
