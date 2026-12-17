import type { QueryClient } from "@tanstack/react-query";

import type { AuthFieldErrors, AuthFieldSpec } from "./auth-validation.ts";

import { sessionRequest } from "./auth.ts";
import { validateAuthFields } from "./auth-validation.ts";

export type PasswordField =
  | "current_password"
  | "password"
  | "password_confirmation";

export type PasswordValues = Record<PasswordField, string>;

export const passwordFields = [
  { name: "current_password", label: "Current password" },
  { name: "password", label: "New password" },
  { name: "password_confirmation", label: "Confirm new password" },
] as const satisfies readonly AuthFieldSpec[];

export const emptyPasswordValues: PasswordValues = {
  current_password: "",
  password: "",
  password_confirmation: "",
};

export function validatePasswordFields(
  values: PasswordValues,
  attempted: boolean
): AuthFieldErrors {
  return validateAuthFields(passwordFields, values, {
    settingPassword: true,
    attempted,
  });
}

export function changePassword(
  values: PasswordValues,
  queryClient: QueryClient
) {
  return sessionRequest("/api/password", {
    method: "POST",
    queryClient,
    user: values,
  });
}

export type PasswordCardState = { open: boolean; saved: boolean };

export type PasswordCardAction = { type: "open" | "cancel" | "saved" };

export const initialPasswordCardState: PasswordCardState = {
  open: false,
  saved: false,
};

export function passwordCardReducer(
  state: PasswordCardState,
  action: PasswordCardAction
): PasswordCardState {
  switch (action.type) {
    case "open":
      return { open: true, saved: false };
    case "cancel":
      return { open: false, saved: false };
    case "saved":
      return { open: false, saved: true };
  }
}
