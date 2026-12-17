import {
  useEffect,
  useReducer,
  useRef,
  useState,
  type ChangeEventHandler,
  type FocusEventHandler,
} from "react";
import { EyeIcon, EyeOffIcon } from "lucide-react";
import { useQueryClient } from "@tanstack/react-query";
import { useForm } from "@tanstack/react-form";

import { Input } from "./ui/input";
import { Field, FieldLabel, FieldDescription, FieldError } from "./ui/field";
import { Button } from "./ui/button";
import { Alert, AlertDescription } from "./ui/alert";
import {
  changePassword,
  emptyPasswordValues,
  initialPasswordCardState,
  passwordCardReducer,
  passwordFields,
  validatePasswordFields,
} from "../lib/password-change";
import { shouldValidate } from "../lib/auth-validation";
import { AuthError } from "../lib/auth";

const TRIGGER_ID = "password-change-trigger";

export function PasswordCard() {
  const [state, dispatch] = useReducer(
    passwordCardReducer,
    initialPasswordCardState
  );
  const restoreFocus = useRef(false);

  useEffect(() => {
    if (!state.open && restoreFocus.current) {
      restoreFocus.current = false;
      document.getElementById(TRIGGER_ID)?.focus();
    }
  }, [state.open]);

  const close = (action: "cancel" | "saved") => {
    restoreFocus.current = true;
    dispatch({ type: action });
  };

  return (
    <section
      aria-labelledby="password-heading"
      className="rounded-2xl border bg-card p-6 shadow-xs sm:p-8"
    >
      <div className="flex flex-col gap-4 sm:flex-row sm:items-start sm:justify-between">
        <div>
          <h2 id="password-heading" className="text-lg font-semibold">
            Password
          </h2>
          <p className="mt-1 text-sm text-muted-foreground">
            Choose a new password when you need to.
          </p>
        </div>
        {!state.open && (
          <Button
            id={TRIGGER_ID}
            type="button"
            variant="outline"
            className="w-full sm:w-auto"
            onClick={() => dispatch({ type: "open" })}
          >
            Change password
          </Button>
        )}
      </div>
      {state.saved && (
        <p
          id="password-saved"
          role="status"
          className="mt-4 text-sm text-muted-foreground"
        >
          Password changed. Other sessions have been signed out.
        </p>
      )}
      {state.open && (
        <PasswordChangeForm
          onCancel={() => close("cancel")}
          onSuccess={() => close("saved")}
        />
      )}
    </section>
  );
}

export function PasswordChangeForm({
  onCancel,
  onSuccess,
}: {
  onCancel: () => void;
  onSuccess: () => void;
}) {
  const queryClient = useQueryClient();
  const [error, setError] = useState("");
  const [serverErrors, setServerErrors] = useState<
    ReturnType<typeof validatePasswordFields>
  >({});

  const form = useForm({
    defaultValues: emptyPasswordValues,
    // Show no errors until the first submit, except a filled confirmation field that
    // does not match. After a submit attempt, re-validate on every change.
    validationLogic: ({ form: formApi, validators, event, runValidation }) =>
      runValidation({
        form: formApi,
        validators: shouldValidate({
          event: event.type,
          attempted: formApi.state.submissionAttempts > 0,
          confirmationLeft:
            !!formApi.state.fieldMeta.password_confirmation?.isBlurred,
        })
          ? [{ fn: validators?.onDynamic, cause: "dynamic" }]
          : [],
      }),
    validators: {
      onDynamic: ({ value, formApi }) => ({
        fields: validatePasswordFields(
          value,
          formApi.state.submissionAttempts > 0
        ),
      }),
    },
    onSubmitInvalid: ({ formApi }) => {
      const first = passwordFields.find(
        ({ name }) => !formApi.getFieldMeta(name)?.isValid
      );
      if (first) document.getElementById(first.name)?.focus();
    },
    onSubmit: async ({ value }) => {
      setError("");
      setServerErrors({});
      try {
        await changePassword(value, queryClient);
        onSuccess();
      } catch (reason) {
        if (reason instanceof AuthError) {
          setServerErrors(reason.fields);
          const firstField = passwordFields.find(
            ({ name }) => reason.fields[name]
          )?.name;
          if (firstField) {
            document.getElementById(firstField)?.focus();
          } else {
            setError(reason.message);
          }
        } else {
          setError("Could not connect. Please try again.");
        }
      }
    },
  });

  return (
    <form
      id="password-change-form"
      className="mt-6 space-y-5"
      noValidate
      onSubmit={event => {
        event.preventDefault();
        void form.handleSubmit();
      }}
    >
      <form.Subscribe selector={state => state.isSubmitting}>
        {submitting => (
          <>
            {passwordFields.map(({ name, label }) => (
              <form.Field key={name} name={name}>
                {field => {
                  const serverError = serverErrors[name];
                  const invalid = !!serverError || !field.state.meta.isValid;
                  const describedBy = [
                    invalid ? `${name}-error` : null,
                    name === "password" ? "password-hint" : null,
                  ]
                    .filter(Boolean)
                    .join(" ");

                  return (
                    <Field data-invalid={invalid}>
                      <FieldLabel htmlFor={name}>{label}</FieldLabel>
                      <PasswordInput
                        id={name}
                        label={label}
                        autoComplete={
                          name === "current_password"
                            ? "current-password"
                            : "new-password"
                        }
                        autoFocus={name === "current_password"}
                        disabled={submitting}
                        invalid={invalid}
                        describedBy={describedBy || undefined}
                        value={field.state.value}
                        onChange={event => {
                          field.handleChange(event.target.value);
                          setServerErrors(errors => ({
                            ...errors,
                            [name]: undefined,
                          }));
                        }}
                        onBlur={field.handleBlur}
                      />
                      {name === "password" && (
                        <FieldDescription id="password-hint">
                          Use at least 8 characters for your password.
                        </FieldDescription>
                      )}
                      {invalid && (
                        <FieldError id={`${name}-error`}>
                          {serverError ?? field.state.meta.errors.join(" ")}
                        </FieldError>
                      )}
                    </Field>
                  );
                }}
              </form.Field>
            ))}
            {error && (
              <Alert id="password-error" variant="destructive">
                <AlertDescription>{error}</AlertDescription>
              </Alert>
            )}
            <p className="text-sm text-muted-foreground">
              Changing your password signs out every other session. This browser
              stays signed in.
            </p>
            <div className="flex flex-col-reverse gap-2 sm:flex-row sm:justify-end">
              <Button
                id="password-cancel"
                type="button"
                variant="ghost"
                disabled={submitting}
                onClick={onCancel}
              >
                Cancel
              </Button>
              <Button
                id="password-submit"
                type="submit"
                isLoading={submitting}
                className="w-full sm:w-auto"
              >
                Change password
              </Button>
            </div>
          </>
        )}
      </form.Subscribe>
    </form>
  );
}

function PasswordInput({
  id,
  label,
  autoComplete,
  autoFocus,
  disabled,
  invalid,
  describedBy,
  value,
  onChange,
  onBlur,
}: {
  id: string;
  label: string;
  autoComplete: "current-password" | "new-password";
  autoFocus?: boolean;
  disabled?: boolean;
  invalid: boolean;
  describedBy?: string;
  value: string;
  onChange: ChangeEventHandler<HTMLInputElement>;
  onBlur: FocusEventHandler<HTMLInputElement>;
}) {
  const [visible, setVisible] = useState(false);

  return (
    <div className="relative">
      <Input
        id={id}
        name={id}
        type={visible ? "text" : "password"}
        autoComplete={autoComplete}
        autoCapitalize="none"
        spellCheck={false}
        autoFocus={autoFocus}
        disabled={disabled}
        required
        value={value}
        onChange={onChange}
        onBlur={onBlur}
        aria-invalid={invalid}
        aria-describedby={describedBy}
        className="pr-11"
      />
      <Button
        type="button"
        variant="ghost"
        size="icon-sm"
        className="absolute top-1/2 right-1 -translate-y-1/2"
        aria-label={
          visible
            ? `Hide ${label.toLowerCase()}`
            : `Show ${label.toLowerCase()}`
        }
        aria-pressed={visible}
        aria-controls={id}
        disabled={disabled}
        onClick={() => setVisible(current => !current)}
      >
        {visible ? (
          <EyeOffIcon aria-hidden="true" />
        ) : (
          <EyeIcon aria-hidden="true" />
        )}
      </Button>
    </div>
  );
}
