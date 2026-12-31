import { onTestFinished, test, vi } from "vitest";
import assert from "node:assert/strict";
import { QueryClient } from "@tanstack/react-query";

import { readAvatar } from "./avatar.ts";
import { profileQueryOptions } from "../hooks/use-profile.ts";

test("profile queries use cookie authentication, CSRF, and separate user caches", async () => {
  const client = new QueryClient({
    defaultOptions: { queries: { meta: { csrfToken: "profile-csrf" } } },
  });
  onTestFinished(() => client.clear());
  const profile = {
    id: "owner",
    email: "owner@example.com",
    displayName: "Jane",
    avatar: null,
  };
  const request = vi
    .spyOn(globalThis, "fetch")
    .mockImplementation(
      async (_url: RequestInfo | URL, options?: RequestInit) => {
        assert.equal(options?.credentials, "same-origin");
        assert.equal(options?.cache, "no-store");
        assert.equal(
          (options?.headers as Record<string, string> | undefined)?.[
            "x-csrf-token"
          ],
          "profile-csrf"
        );
        assert.equal(JSON.parse(options?.body as string).action, "get_profile");
        return Response.json({ success: true, data: profile });
      }
    );

  const owner = profileQueryOptions("owner");
  assert.deepEqual(await client.ensureQueryData(owner), profile);
  assert.deepEqual(await client.ensureQueryData(owner), profile);
  assert.equal(request.mock.calls.length, 1);
  assert.equal(
    client.getQueryData(profileQueryOptions("other").queryKey),
    undefined
  );
});

test("profile query errors are not stored as profile data", async () => {
  const client = new QueryClient({
    defaultOptions: { queries: { meta: { csrfToken: "csrf" } } },
  });
  onTestFinished(() => client.clear());
  vi.spyOn(globalThis, "fetch").mockImplementation(async () =>
    Response.json({
      success: false,
      errors: [{ message: "Profile unavailable" }],
    })
  );
  const options = profileQueryOptions("owner");
  await assert.rejects(client.fetchQuery(options), /Profile unavailable/);
  assert.equal(client.getQueryData(options.queryKey), undefined);
});

test("avatar uploads reject unsupported types and oversized files before reading", async () => {
  await assert.rejects(
    readAvatar(new File(["<svg/>"], "photo.svg", { type: "image/svg+xml" })),
    /PNG, JPEG, or WebP/
  );
  await assert.rejects(
    readAvatar(
      new File([new Uint8Array(512 * 1024 + 1)], "photo.png", {
        type: "image/png",
      })
    ),
    /512 KB/
  );
});

test("avatar uploads resolve data URLs and report file read errors", async () => {
  const dataUrl = "data:image/png;base64,iVBORw0KGgo=";
  let fail = false;
  class TestFileReader {
    result: string | null = null;
    onload?: () => void;
    onerror?: () => void;
    readAsDataURL() {
      // A failed read of a real FileReader leaves no result.
      if (fail) {
        this.result = null;
        this.onerror?.();
      } else {
        this.result = dataUrl;
        this.onload?.();
      }
    }
  }
  const original = Object.getOwnPropertyDescriptor(globalThis, "FileReader");
  Object.defineProperty(globalThis, "FileReader", {
    value: TestFileReader,
    configurable: true,
  });
  onTestFinished(() => {
    if (original) Object.defineProperty(globalThis, "FileReader", original);
    else Reflect.deleteProperty(globalThis, "FileReader");
  });
  const file = new File(["image"], "photo.png", { type: "image/png" });
  assert.equal(await readAvatar(file), dataUrl);
  fail = true;
  await assert.rejects(readAvatar(file), /Could not read the image/);
});
