defmodule AtlasWeb.PasswordControllerTest do
  # The log tests change the global log level.
  use AtlasWeb.ConnCase, async: false

  @password "a-secure-password"
  @new_password "a-new-secure-password"

  setup %{conn: conn} do
    {:ok, conn: put_req_header(conn, "accept", "application/json")}
  end

  test "changes the password, keeps this browser signed in, and signs out other sessions", %{
    conn: conn
  } do
    browser = register_confirmed(conn)
    %{"user" => %{"id" => id}} = json_response(browser, 200)
    other = sign_in(conn, "new@password-controller.example.com", remember_me: false)
    remembered = sign_in(conn, "new@password-controller.example.com", remember_me: true)
    remembered_token = remembered.resp_cookies["remember_me"].value

    changed =
      password_request(browser,
        current_password: @password,
        password: @new_password,
        password_confirmation: @new_password
      )

    assert %{
             "user" => %{"id" => ^id, "email" => "new@password-controller.example.com"},
             "csrfToken" => token
           } =
             json_response(changed, 200)

    assert is_binary(token)
    assert get_resp_header(changed, "cache-control") == ["no-store"]
    refute changed.resp_body =~ @password
    refute changed.resp_body =~ @new_password

    assert %{"user" => %{"id" => ^id}} =
             changed |> recycle() |> get(~p"/api/session") |> json_response(200)

    assert %{"user" => nil} =
             other |> recycle() |> get(~p"/api/session") |> json_response(200)

    assert %{"user" => nil} =
             remembered |> recycle() |> get(~p"/api/session") |> json_response(200)

    replayed_remembered =
      conn
      |> put_req_header("cookie", "remember_me=" <> remembered_token)
      |> get(~p"/api/session")

    assert %{"user" => nil} = json_response(replayed_remembered, 200)

    assert %{"error" => "Incorrect email or password"} =
             sign_in(conn, "new@password-controller.example.com",
               password: @password,
               status: 401
             )

    assert %{"user" => %{"id" => ^id}} =
             json_response(
               sign_in(conn, "new@password-controller.example.com", password: @new_password),
               200
             )
  end

  test "keeps the remembered browser that changes the password signed in", %{conn: conn} do
    register_confirmed(conn)
    browser = sign_in(conn, "new@password-controller.example.com", remember_me: true)
    assert browser.resp_cookies["remember_me"].value != ""

    changed =
      password_request(browser,
        current_password: @password,
        password: @new_password,
        password_confirmation: @new_password
      )

    assert %{"user" => %{"id" => id}, "csrfToken" => token} =
             json_response(changed, 200)

    assert is_binary(token)
    refute changed.resp_body =~ @password
    refute changed.resp_body =~ @new_password

    old_remember_me = browser.resp_cookies["remember_me"].value
    new_remember_me = changed.resp_cookies["remember_me"].value
    assert new_remember_me != ""
    assert new_remember_me != old_remember_me
    assert changed.resp_cookies["remember_me"].max_age > 0

    assert %{"user" => %{"id" => ^id}} =
             changed |> recycle() |> get(~p"/api/session") |> json_response(200)

    assert %{"user" => %{"id" => ^id}} =
             conn
             |> put_req_header("cookie", "remember_me=" <> new_remember_me)
             |> get(~p"/api/session")
             |> json_response(200)
  end

  test "rejects a wrong current password without changing sessions or the password", %{
    conn: conn
  } do
    browser = register_confirmed(conn)
    %{"user" => %{"id" => id}} = json_response(browser, 200)
    other = sign_in(conn, "new@password-controller.example.com", remember_me: false)

    wrong =
      password_request(browser,
        current_password: "wrong-current-password",
        password: @new_password,
        password_confirmation: @new_password
      )

    assert %{
             "error" => "Check the highlighted fields.",
             "fields" => %{"current_password" => "Current password is incorrect."}
           } = json_response(wrong, 422)

    assert get_resp_header(wrong, "cache-control") == ["no-store"]
    refute wrong.resp_body =~ "wrong-current-password"
    refute wrong.resp_body =~ @new_password

    assert %{"user" => %{"id" => ^id}} =
             browser |> recycle() |> get(~p"/api/session") |> json_response(200)

    assert %{"user" => %{"id" => ^id}} =
             other |> recycle() |> get(~p"/api/session") |> json_response(200)

    assert %{"user" => %{"id" => ^id}} =
             json_response(
               sign_in(conn, "new@password-controller.example.com", password: @password),
               200
             )

    assert %{"error" => "Incorrect email or password"} =
             sign_in(conn, "new@password-controller.example.com",
               password: @new_password,
               status: 401
             )
  end

  test "validates the new password and confirmation", %{conn: conn} do
    browser = register_confirmed(conn)

    cases = [
      {%{current_password: "", password: @new_password, password_confirmation: @new_password},
       %{"current_password" => "Current password is required."}},
      {%{current_password: @password, password: "short", password_confirmation: "short"},
       %{"password" => "Use at least 8 characters."}},
      {%{
         current_password: @password,
         password: @new_password,
         password_confirmation: "different-password"
       }, %{"password_confirmation" => "Passwords must match."}},
      {%{},
       %{
         "current_password" => "Current password is required.",
         "password" => "Password is required.",
         "password_confirmation" => "Confirm your password."
       }}
    ]

    for {input, expected} <- cases do
      response = password_request(browser, input)

      assert %{"error" => "Check the highlighted fields.", "fields" => fields} =
               json_response(response, 422)

      assert fields == expected
    end

    assert %{"user" => _} =
             json_response(
               sign_in(conn, "new@password-controller.example.com", password: @password),
               200
             )
  end

  test "changes only the signed-in account and ignores client identity fields", %{conn: conn} do
    browser = register_confirmed(conn)
    %{"user" => %{"id" => id}} = json_response(browser, 200)
    other = register_confirmed(conn, "other@password-controller.example.com")
    %{"user" => %{"id" => other_id}} = json_response(other, 200)

    changed =
      password_request(browser, %{
        "current_password" => @password,
        "password" => @new_password,
        "password_confirmation" => @new_password,
        "id" => other_id,
        "email" => "other@password-controller.example.com"
      })

    assert %{"user" => %{"id" => ^id, "email" => "new@password-controller.example.com"}} =
             json_response(changed, 200)

    assert %{"user" => %{"id" => ^other_id}} =
             json_response(
               sign_in(conn, "other@password-controller.example.com", password: @password),
               200
             )

    actor = Atlas.Fixtures.user_by_email("new@password-controller.example.com")
    other_user = Atlas.Fixtures.user_by_email("other@password-controller.example.com")

    assert {:error, %Ash.Error.Forbidden{}} =
             Ash.update(
               other_user,
               %{
                 current_password: @password,
                 password: @new_password,
                 password_confirmation: @new_password
               },
               action: :change_password,
               actor: actor
             )

    assert %{"user" => %{"id" => ^other_id}} =
             json_response(
               sign_in(conn, "other@password-controller.example.com", password: @password),
               200
             )
  end

  test "requires authentication and CSRF protection", %{conn: conn} do
    {anonymous, token} = csrf(conn)

    assert %{"error" => "Sign in to continue."} =
             anonymous
             |> recycle()
             |> put_private(:plug_skip_csrf_protection, false)
             |> put_req_header("x-csrf-token", token)
             |> post(~p"/api/password", %{})
             |> json_response(401)

    browser = register_confirmed(conn)

    assert_raise Plug.CSRFProtection.InvalidCSRFTokenError, fn ->
      browser
      |> recycle()
      |> put_private(:plug_skip_csrf_protection, false)
      |> post(~p"/api/password",
        user: %{
          current_password: @password,
          password: @new_password,
          password_confirmation: @new_password
        }
      )
    end
  end

  @tag capture_log: true
  test "does not log password values", %{conn: conn} do
    browser = register_confirmed(conn)

    log =
      capture_debug_log(fn ->
        response =
          password_request(browser,
            current_password: "wrong-current-password",
            password: @new_password,
            password_confirmation: "different-password"
          )

        assert response.status == 422
      end)

    assert log =~ "Parameters:"

    refute log =~ "wrong-current-password"
    refute log =~ @new_password
    refute log =~ "different-password"
  end

  @tag capture_log: true
  test "does not log password values on success", %{conn: conn} do
    browser = register_confirmed(conn)

    log =
      capture_debug_log(fn ->
        response =
          password_request(browser,
            current_password: @password,
            password: @new_password,
            password_confirmation: @new_password
          )

        assert response.status == 200
      end)

    assert log =~ "Parameters:"

    refute log =~ @password
    refute log =~ @new_password
  end

  # The test log level hides request parameters, so raise it while capturing.
  defp capture_debug_log(fun) do
    level = Logger.level()
    Logger.configure(level: :debug)

    try do
      ExUnit.CaptureLog.capture_log(fun)
    after
      Logger.configure(level: level)
    end
  end

  defp password_request(conn, input) do
    {session, token} = csrf(conn)

    session
    |> recycle()
    |> put_private(:plug_skip_csrf_protection, false)
    |> put_req_header("x-csrf-token", token)
    |> post(~p"/api/password", %{"user" => input})
  end

  defp csrf(conn) do
    session = conn |> recycle() |> get(~p"/api/session")
    {session, json_response(session, 200)["csrfToken"]}
  end

  defp register_confirmed(conn, email \\ "new@password-controller.example.com") do
    response =
      post(conn, ~p"/auth/user/password/register",
        user: %{
          email: email,
          display_name: "New User",
          password: @password,
          password_confirmation: @password
        }
      )

    assert %{"user" => nil} = json_response(response, 200)
    assert_receive {:email, %Swoosh.Email{subject: "Confirm your email address", html_body: body}}
    [_, token] = Regex.run(~r{href="http://localhost:3000/confirm_new_user/([^"]+)"}, body)

    post(conn, ~p"/auth/user/confirm_new_user", user: %{confirm: URI.decode_www_form(token)})
  end

  defp sign_in(conn, email, opts) do
    status = Keyword.get(opts, :status, 200)
    password = Keyword.get(opts, :password, @password)
    remember_me = Keyword.get(opts, :remember_me)

    response =
      post(conn, ~p"/auth/user/password/sign_in",
        user: %{email: email, password: password, remember_me: remember_me}
      )

    if status == 200 do
      assert %{"user" => %{"id" => _}} = json_response(response, 200)
      response
    else
      json_response(response, status)
    end
  end
end
