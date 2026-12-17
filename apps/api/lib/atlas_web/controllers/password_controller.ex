defmodule AtlasWeb.PasswordController do
  use AtlasWeb, :controller

  alias AshAuthentication.Errors.AuthenticationFailed
  alias AshAuthentication.Info
  alias AshAuthentication.Jwt
  alias AshAuthentication.Strategy.RememberMe.Plug.Helpers, as: RememberMeHelpers
  alias AshAuthentication.Utils
  alias AtlasWeb.SessionController

  plug :require_user

  def update(conn, params) do
    user = conn.assigns.current_user
    input = password_params(params)

    case Ash.update(user, input, action: :change_password, actor: user) do
      {:ok, updated} ->
        {:ok, token, _claims} = Jwt.token_for_user(updated, %{"purpose" => "user"})

        updated
        |> Ash.Resource.put_metadata(:token, token)
        |> then(fn signed_in ->
          conn
          |> RememberMeHelpers.delete_all_remember_me_cookies(:atlas)
          |> reissue_remember_me(signed_in)
          |> AshAuthentication.Plug.Helpers.store_in_session(signed_in)
          |> SessionController.respond(signed_in)
        end)

      {:error, error} ->
        {status, message, fields} = error_response(error, input)

        conn
        |> put_status(status)
        |> put_resp_header("cache-control", "no-store")
        |> json(%{error: message, fields: fields})
    end
  end

  # Keep the browser that changed the password remembered while every other
  # session and remember-me token stays revoked by log_out_everywhere.
  defp reissue_remember_me(conn, user) do
    req_cookies = conn |> fetch_cookies() |> Map.fetch!(:req_cookies)

    with {:ok, strategy} <- Info.strategy(Atlas.Accounts.User, :remember_me),
         true <- Map.has_key?(req_cookies, to_string(strategy.cookie_name)),
         {:ok, token, _claims} <-
           Jwt.token_for_user(user, %{"purpose" => "remember_me"},
             purpose: :remember_me,
             token_lifetime: strategy.token_lifetime
           ) do
      RememberMeHelpers.put_remember_me_cookie(
        conn,
        to_string(strategy.cookie_name),
        %{
          token: token,
          max_age: Utils.lifetime_to_seconds(strategy.token_lifetime)
        }
      )
    else
      _ -> conn
    end
  end

  defp require_user(conn, _opts) do
    if conn.assigns[:current_user] do
      conn
    else
      conn
      |> put_status(:unauthorized)
      |> put_resp_header("cache-control", "no-store")
      |> json(%{error: "Sign in to continue."})
      |> halt()
    end
  end

  defp password_params(%{"user" => user}) when is_map(user) do
    Map.take(user, ["current_password", "password", "password_confirmation"])
  end

  defp password_params(_params), do: %{}

  defp error_response(error, input) do
    fields =
      error
      |> validation_fields()
      |> drop_phony_confirmation_mismatch(input)

    if map_size(fields) > 0 do
      {422, "Check the highlighted fields.", fields}
    else
      {422, "Could not change your password. Please try again.", %{}}
    end
  end

  # Ash clears a password argument that fails its length constraint, so Confirm then
  # reports a mismatch between a matching password and confirmation.
  defp drop_phony_confirmation_mismatch(fields, input) do
    password = input["password"]
    confirmation = input["password_confirmation"]

    if is_binary(password) and password == confirmation and
         fields[:password] == "Use at least 8 characters." do
      Map.delete(fields, :password_confirmation)
    else
      fields
    end
  end

  defp validation_fields(%{errors: errors}) when is_list(errors) and errors != [] do
    Enum.reduce(errors, %{}, fn error, fields ->
      Map.merge(fields, validation_fields(error))
    end)
  end

  defp validation_fields(%AuthenticationFailed{changeset: %Ash.Changeset{errors: errors}})
       when is_list(errors) and errors != [] do
    Enum.reduce(errors, %{}, fn error, fields ->
      Map.merge(fields, validation_fields(error))
    end)
  end

  defp validation_fields(%AuthenticationFailed{} = error) do
    case error.field do
      :current_password -> %{current_password: "Current password is incorrect."}
      _ -> %{}
    end
  end

  defp validation_fields(%Ash.Error.Changes.Required{field: field})
       when field in [:current_password, :password, :password_confirmation] do
    %{field => required_message(field)}
  end

  defp validation_fields(%Ash.Error.Changes.InvalidAttribute{field: field})
       when field in [:current_password, :password, :password_confirmation] do
    %{field => invalid_message(field)}
  end

  defp validation_fields(%Ash.Error.Changes.InvalidArgument{field: field})
       when field in [:current_password, :password, :password_confirmation] do
    %{field => invalid_message(field)}
  end

  defp validation_fields(%Ash.Error.Changes.InvalidChanges{fields: fields})
       when is_list(fields) do
    fields
    |> Enum.filter(&(&1 in [:current_password, :password, :password_confirmation]))
    |> Map.new(&{&1, invalid_message(&1)})
  end

  defp validation_fields(_error), do: %{}

  defp required_message(:current_password), do: "Current password is required."
  defp required_message(:password), do: "Password is required."
  defp required_message(:password_confirmation), do: "Confirm your password."

  defp invalid_message(:current_password), do: "Current password is incorrect."
  defp invalid_message(:password), do: "Use at least 8 characters."
  defp invalid_message(:password_confirmation), do: "Passwords must match."
end
