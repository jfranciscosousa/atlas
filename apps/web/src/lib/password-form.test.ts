import { test } from "vitest";
import { renderToStaticMarkup } from "react-dom/server";
import { createElement } from "react";
import assert from "node:assert/strict";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

import {
  PasswordCard,
  PasswordChangeForm,
} from "../components/password-form.tsx";

test("the closed password card shows the trigger and no form", () => {
  const html = renderToStaticMarkup(createElement(PasswordCard));

  assert.match(html, /aria-labelledby="password-heading"/);
  assert.match(html, />Password</);
  assert.match(html, /id="password-change-trigger"/);
  assert.match(html, />Change password</);
  assert.doesNotMatch(html, /id="password-change-form"/);
  assert.doesNotMatch(html, /id="password-saved"/);
});

test("the open password form exposes labelled fields, policy hint, controls, and session warning", () => {
  const client = new QueryClient();
  const html = renderToStaticMarkup(
    createElement(
      QueryClientProvider,
      { client },
      createElement(PasswordChangeForm, {
        onCancel: () => {},
        onSuccess: () => {},
      })
    )
  );

  for (const [name, label] of [
    ["current_password", "Current password"],
    ["password", "New password"],
    ["password_confirmation", "Confirm new password"],
  ] as const) {
    assert.match(
      html,
      new RegExp(`<label[^>]*for="${name}"[^>]*>${label}</label>`)
    );
    assert.match(html, new RegExp(`<input[^>]*id="${name}"`));
    assert.match(html, new RegExp(`<input[^>]*name="${name}"`));
    assert.match(html, new RegExp(`<button[^>]*aria-controls="${name}"`));
  }

  assert.match(
    html,
    /<input[^>]*id="current_password"[^>]*autocomplete="current-password"/i
  );
  assert.equal(
    html.match(/<input[^>]*autocomplete="new-password"/gi)?.length,
    2
  );
  assert.match(html, /<input[^>]*id="current_password"[^>]*autofocus=""/i);
  assert.match(
    html,
    /id="password-hint"[^>]*>Use at least 8 characters for your password\./
  );
  assert.match(html, /aria-label="Show current password"/);
  assert.match(html, /aria-label="Show new password"/);
  assert.match(html, /aria-label="Show confirm new password"/);
  assert.match(html, /aria-pressed="false"/);
  assert.match(
    html,
    /Changing your password signs out every other session\. This browser stays signed in\./
  );
  assert.match(html, /id="password-cancel"/);
  assert.match(html, /id="password-submit"/);
  assert.equal(html.match(/>Cancel</g)?.length, 1);
  assert.equal(html.match(/>Change password</g)?.length, 1);
});
