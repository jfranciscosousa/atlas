import { onTestFinished, test, vi } from "vitest";
import assert from "node:assert/strict";
import { QueryClient } from "@tanstack/react-query";

import {
  changePassword,
  initialPasswordCardState,
  passwordCardReducer,
  validatePasswordFields,
  type PasswordValues,
} from "./password-change.ts";

const values: PasswordValues = {
  current_password: "current-secret",
  password: "new-secret-password",
  password_confirmation: "new-secret-password",
};

function queryClient() {
  const client = new QueryClient({
    defaultOptions: { mutations: { meta: { csrfToken: "csrf" } } },
  });
  onTestFinished(() => client.clear());
  return client;
}

test("password changes post only the three password fields with CSRF and same-origin cookies", async () => {
  const client = queryClient();
  const request = vi
    .spyOn(globalThis, "fetch")
    .mockImplementation(
      async (_url: RequestInfo | URL, options?: RequestInit) => {
        assert.equal(options?.method, "POST");
        assert.equal(options?.credentials, "same-origin");
        assert.equal(options?.cache, "no-store");
        assert.equal(
          (options?.headers as Record<string, string> | undefined)?.[
            "x-csrf-token"
          ],
          "csrf"
        );
        return Response.json({
          user: { id: "owner", email: "owner@example.com" },
          csrfToken: "next-csrf",
        });
      }
    );

  const session = await changePassword(values, client);
  assert.deepEqual(session, {
    user: { id: "owner", email: "owner@example.com" },
    csrfToken: "next-csrf",
  });
  const [url, options] = request.mock.calls[0];
  assert.equal(url, "/api/password");
  assert.deepEqual(JSON.parse(options?.body as string), { user: values });
  assert.equal(
    client.getDefaultOptions().mutations?.meta?.csrfToken,
    "next-csrf"
  );
});

test("password validation waits for submit before showing empty-field errors", () => {
  assert.deepEqual(
    validatePasswordFields(
      { current_password: "", password: "", password_confirmation: "" },
      false
    ),
    {}
  );
  assert.deepEqual(
    validatePasswordFields(
      {
        current_password: "old",
        password: "short",
        password_confirmation: "other",
      },
      false
    ),
    { password_confirmation: "Passwords must match." }
  );
});

test("password validation reports required and policy errors after submit", () => {
  assert.deepEqual(
    validatePasswordFields(
      { current_password: "", password: "", password_confirmation: "" },
      true
    ),
    {
      current_password: "Current password is required.",
      password: "New password is required.",
      password_confirmation: "Confirm new password is required.",
    }
  );
  assert.deepEqual(
    validatePasswordFields(
      {
        current_password: "old",
        password: "short",
        password_confirmation: "different",
      },
      true
    ),
    {
      password: "Use at least 8 characters.",
      password_confirmation: "Passwords must match.",
    }
  );
});

test("current password is required but has no minimum length rule", () => {
  assert.deepEqual(
    validatePasswordFields(
      {
        current_password: "x",
        password: "longenough",
        password_confirmation: "longenough",
      },
      true
    ),
    {}
  );
});

test("password card UI states expand, cancel, save, and clear older success", () => {
  const opened = passwordCardReducer(initialPasswordCardState, {
    type: "open",
  });
  assert.deepEqual(opened, { open: true, saved: false });

  assert.deepEqual(passwordCardReducer(opened, { type: "cancel" }), {
    open: false,
    saved: false,
  });
  const saved = passwordCardReducer(opened, { type: "saved" });
  assert.deepEqual(saved, { open: false, saved: true });
  assert.deepEqual(passwordCardReducer(saved, { type: "open" }), {
    open: true,
    saved: false,
  });
});
