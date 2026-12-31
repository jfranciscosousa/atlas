import { test, vi } from "vitest";
import assert from "node:assert/strict";
import { createCampaign, listCampaigns } from "@atlas/api-client";

import { rpcOptions } from "./rpc.ts";

test("generated campaign actions send same-origin cookies, CSRF, and typed RPC payloads", async () => {
  const request = vi
    .spyOn(globalThis, "fetch")
    .mockImplementation(
      async (_url: RequestInfo | URL, options?: RequestInit) => {
        const { action } = JSON.parse(options?.body as string);
        // A list action answers with rows, a create action with the new record.
        const data = action === "list_campaigns" ? [] : { id: "c1" };
        return Response.json({ success: true, data });
      }
    );
  const config = rpcOptions({ csrfToken: "session-csrf" });

  await listCampaigns({ ...config, fields: ["id", "name"] });
  await createCampaign({ ...config, input: { name: "Ember" }, fields: ["id"] });

  const payloads = [
    { action: "list_campaigns", fields: ["id", "name"] },
    { action: "create_campaign", input: { name: "Ember" }, fields: ["id"] },
  ];

  assert.equal(request.mock.calls.length, payloads.length);
  request.mock.calls.forEach(([url, options], index) => {
    assert.equal(url, "/rpc/run");
    assert.equal(options?.method, "POST");
    assert.equal(options?.credentials, "same-origin");
    assert.equal(options?.cache, "no-store");
    assert.deepEqual(options?.headers, {
      "Content-Type": "application/json",
      "x-csrf-token": "session-csrf",
    });
    assert.deepEqual(JSON.parse(options?.body as string), payloads[index]);
  });
});
