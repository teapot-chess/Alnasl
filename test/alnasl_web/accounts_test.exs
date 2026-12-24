defmodule AlnaslWeb.AccountsTest do
  @moduledoc """
  The door, once there is one: a box without accounts as open as it was,
  the first account closing it for every page (the box's own screen too),
  the phone's sign-in code good once and briefly, the server shut to
  everybody not signed in, and the two ways in there - an admin named by
  the deployment, or an invitation - with 02cloud answered by a stub.
  """

  use AlnaslWeb.SiteCase, async: false

  import AlnaslWeb.AccountHelpers

  alias Alnasl.{Accounts, Halls}
  alias Alnasl.Accounts.{User, UserToken}

  describe "a box without accounts" do
    test "is open as before: pages, Setup's first-account form, no sign-in page", %{conn: conn} do
      refute Accounts.login_required?()
      {:ok, view, _html} = live(conn, ~p"/boards")
      refute has_element?(view, "#account-link")

      {:ok, view, _html} = live(conn, ~p"/setup/access")
      assert has_element?(view, "#first-account-form")
      refute has_element?(view, "#setup-bridges")

      assert redirected_to(get(build_conn(), ~p"/log-in")) == "/"
    end

    test "the first account switches the sign-in on for every page", %{conn: conn} do
      conn =
        post(conn, ~p"/accounts/first", %{
          "user" => %{"email" => "owner@example.org", "password" => password()}
        })

      assert redirected_to(conn) == "/halls"

      [user] = Accounts.list_users()
      assert user.admin
      assert Halls.roles(user) == %{Halls.own_id() => "owner"}

      # Signed in: in. The box's own screen, not signed in: out.
      {:ok, _view, _html} = live(recycle(conn), ~p"/boards")
      assert {:error, {:redirect, %{to: "/log-in"}}} = live(build_conn(), ~p"/boards")
      assert redirected_to(get(build_conn(), ~p"/files/labels")) == "/log-in"
      assert html_response(get(build_conn(), ~p"/log-in"), 200) =~ "log-in-form"
    end

    test "a second first account is refused", %{conn: conn} do
      first_owner()

      conn =
        post(conn, ~p"/accounts/first", %{
          "user" => %{"email" => "late@example.org", "password" => password()}
        })

      assert response(conn, 403)
      assert length(Accounts.list_users()) == 1
    end

    test "signing in with the password, and a wrong one", %{conn: conn} do
      first_owner()

      wrong =
        post(conn, ~p"/log-in", %{
          "user" => %{"email" => "owner@example.org", "password" => "nope"}
        })

      assert html_response(wrong, 401) =~ "log-in-error"

      right =
        post(build_conn(), ~p"/log-in", %{
          "user" => %{"email" => "owner@example.org", "password" => password()}
        })

      assert redirected_to(right) == "/"
      assert get_session(right, :user_token)
    end

    test "ten wrong passwords and the address waits, the right one included" do
      Alnasl.Takeover.RateLimit.reset()
      on_exit(&Alnasl.Takeover.RateLimit.reset/0)
      first_owner()

      sign_in = fn ip, email, pass ->
        post(%{build_conn() | remote_ip: ip}, ~p"/log-in", %{
          "user" => %{"email" => email, "password" => pass}
        })
      end

      far = {192, 0, 2, 50}
      for n <- 1..10, do: assert(sign_in.(far, "x#{n}@example.org", "nope").status == 401)

      held = sign_in.(far, "owner@example.org", password())
      assert html_response(held, 429) =~ "Too many wrong passwords"
      assert [_seconds] = get_resp_header(held, "retry-after")
      refute get_session(held, :user_token)

      # Another address may still sign in.
      assert redirected_to(sign_in.({192, 0, 2, 51}, "owner@example.org", password())) == "/"

      # And one account is not guessed at from many addresses.
      for n <- 1..10,
          do: assert(sign_in.({198, 51, 100, n}, "owner@example.org", "nope").status == 401)

      assert sign_in.({198, 51, 100, 99}, " OWNER@example.org", password()).status == 429
    end
  end

  describe "the phone's sign-in code" do
    test "Setup makes one, and it signs a phone in once", %{conn: conn} do
      put_app_env(:lan_addresses, ["192.0.2.10"])
      owner = first_owner()
      {:ok, view, _html} = live(log_in(conn, owner), ~p"/setup/access")

      refute has_element?(view, "#setup-phone-access-qr")
      view |> element("#setup-phone-access-signin") |> render_click()
      assert has_element?(view, "#setup-phone-access-signin-expiry")
      assert has_element?(view, "#setup-phone-access-qr svg")

      [row] = Alnasl.Repo.all(from t in UserToken, where: t.context == "qr")
      assert row.user_id == owner.id

      # The token itself is only in the link: take it from a fresh one.
      token = Accounts.create_qr_token(owner)
      # Opening the link (a previewer does) uses nothing up; the button does.
      page = get(build_conn(), ~p"/log-in/qr/#{token}?to=/boards/number")
      assert html_response(page, 200) =~ "log-in-qr-form"
      refute get_session(page, :user_token)

      phone = post(build_conn(), ~p"/log-in/qr/#{token}", %{"to" => "/boards/number"})
      assert redirected_to(phone) == "/boards/number"
      assert get_session(phone, :user_token)

      again = post(build_conn(), ~p"/log-in/qr/#{token}")
      assert redirected_to(again) == "/log-in"
      refute get_session(again, :user_token)
    end

    test "runs out after five minutes" do
      owner = first_owner()
      token = Accounts.create_qr_token(owner)
      old = DateTime.add(DateTime.utc_now(:second), -6 * 60)

      Alnasl.Repo.update_all(from(t in UserToken, where: t.context == "qr"),
        set: [inserted_at: old]
      )

      assert Accounts.use_qr_token(token) == :error
      assert redirected_to(post(build_conn(), ~p"/log-in/qr/#{token}")) == "/log-in"
    end
  end

  describe "the server" do
    setup do
      server_mode()
      :ok
    end

    test "turns away everything not signed in, the loopback address included", %{conn: conn} do
      assert Accounts.login_required?()

      for path <- [
            "/",
            "/boards",
            "/setup",
            "/halls",
            "/log",
            "/files/labels",
            "/round/1/board/1"
          ] do
        assert redirected_to(get(conn, path)) == "/log-in", path
      end

      assert {:error, {:redirect, %{to: "/log-in"}}} = live(conn, ~p"/outbox")
      assert html_response(get(conn, ~p"/log-in"), 200) =~ "log-in-invitation-only"

      assert response(
               post(conn, ~p"/accounts/first", %{
                 "user" => %{"email" => "x@example.org", "password" => password()}
               }),
               403
             )
    end

    test "an admin named by the deployment gets an account at the first 02cloud sign-in", %{
      conn: conn
    } do
      admin_emails(["admin@example.org"])
      keycloak_on()

      keycloak_says(%{
        "sub" => "kc-admin",
        "email" => "Admin@example.org",
        "email_verified" => true
      })

      conn = get(conn, ~p"/auth/keycloak")

      assert redirected_to(conn) =~
               "https://auth.example.org/realms/zerotwo/protocol/openid-connect/auth?"

      state = get_session(conn, :keycloak_state)

      back = get(recycle(conn), ~p"/auth/keycloak/callback?code=c-1&state=#{state}")
      assert redirected_to(back) == "/"

      user = Accounts.get_user_by_email("admin@example.org")
      assert %User{keycloak_sub: "kc-admin"} = user
      assert Accounts.admin?(user)

      {:ok, view, _html} = live(recycle(back), ~p"/halls")
      assert has_element?(view, "#hall-new-form")
    end

    test "an address of 02cloud's domain signs in there, any other with its password", %{
      conn: conn
    } do
      # Not set up: no word of it on the page, and no address goes there.
      html = conn |> get(~p"/log-in") |> html_response(200)
      refute html =~ "02cloud</span>"
      refute html =~ "CloudAddress"
      refute Alnasl.Keycloak.address?("someone@cloud.example.org")

      keycloak_on()
      doc = conn |> get(~p"/log-in") |> html_response(200) |> LazyHTML.from_document()
      form = LazyHTML.query(doc, "#log-in-form[phx-hook='AlnaslWeb.SessionHTML.CloudAddress']")
      assert LazyHTML.attribute(form, "data-domains") == ["cloud.example.org"]

      assert form |> LazyHTML.query("#log-in-submit .when-cloud") |> LazyHTML.text() ==
               "Sign in with 02cloud"

      for address <- ["someone@cloud.example.org", " Someone@Cloud.Example.org "] do
        to = post(conn, ~p"/log-in", %{"user" => %{"email" => address}})
        assert redirected_to(to) == "/auth/keycloak"
      end

      for address <- [
            "someone@example.org",
            "someone@sub.cloud.example.org",
            "cloud.example.org",
            "a@b@cloud.example.org",
            ""
          ] do
        to = post(conn, ~p"/log-in", %{"user" => %{"email" => address}})
        assert redirected_to(to) == "/log-in", address
      end

      to = post(conn, ~p"/log-in", %{"user" => %{"email" => %{"a" => "b"}}})
      assert redirected_to(to) == "/log-in"

      # A page without its script sends the password along, and that still counts.
      user = user_fixture("known@cloud.example.org")

      to =
        post(conn, ~p"/log-in", %{"user" => %{"email" => user.email, "password" => password()}})

      assert redirected_to(to) == "/"
      assert get_session(to, :user_token)
    end

    test "when 02cloud does not answer, an address of its domain types a password", %{conn: conn} do
      # Not set up: nothing to leave out.
      html = conn |> get(~p"/log-in?with=password") |> html_response(200)
      refute html =~ "log-in-password-only"

      keycloak_on()
      html = conn |> get(~p"/log-in") |> html_response(200)
      assert html =~ ~s(id="log-in-without-cloud")

      html = conn |> get(~p"/log-in?with=password") |> html_response(200)
      assert html =~ "log-in-password-only"
      refute html =~ "CloudAddress"
      refute html =~ "when-cloud"

      user = user_fixture("known@cloud.example.org")
      form = &%{"user" => %{"email" => user.email, "password" => &1}}

      # A wrong password stays on this page, or the next try could not be typed.
      wrong = post(conn, ~p"/log-in?with=password", form.("not this one, no"))
      assert html_response(wrong, 401) =~ ~s(action="/log-in?with=password")

      right = post(conn, ~p"/log-in?with=password", form.(password()))
      assert redirected_to(right) == "/"
      assert get_session(right, :user_token)
    end

    test "the server gives an admin without a password a temporary one", %{conn: conn} do
      keycloak_on()
      admin_emails(["admin@cloud.example.org"])
      import ExUnit.CaptureIO

      said = capture_io(fn -> Accounts.emergency("Admin@cloud.example.org") end)
      [_, temporary] = Regex.run(~r/example\.org: (\S+)/, said)

      signed_in =
        post(conn, ~p"/log-in?with=password", %{
          "user" => %{"email" => "admin@cloud.example.org", "password" => temporary}
        })

      # In, and asked for a password of its own first.
      assert redirected_to(signed_in) == "/account"
      assert Accounts.admin?(Accounts.get_user_by_email("admin@cloud.example.org"))

      # Nobody else, and nobody new.
      said = capture_io(fn -> Accounts.emergency("someone@cloud.example.org") end)
      assert said =~ "not in ALNASL_ADMIN_EMAILS"
      refute Accounts.get_user_by_email("someone@cloud.example.org")
    end

    test "02cloud alone gets nobody else in", %{conn: conn} do
      admin_emails(["admin@example.org"])
      keycloak_on()

      keycloak_says(%{
        "sub" => "kc-other",
        "email" => "someone@example.org",
        "email_verified" => true
      })

      conn = get(conn, ~p"/auth/keycloak")
      state = get_session(conn, :keycloak_state)
      back = get(recycle(conn), ~p"/auth/keycloak/callback?code=c-1&state=#{state}")

      assert redirected_to(back) == "/log-in"
      refute get_session(back, :user_token)
      assert Accounts.list_users() == []
    end

    test "an unverified address does not link, even an admin's", %{conn: conn} do
      admin_emails(["admin@example.org"])
      keycloak_on()

      keycloak_says(%{
        "sub" => "kc-admin",
        "email" => "admin@example.org",
        "email_verified" => false
      })

      conn = get(conn, ~p"/auth/keycloak")
      state = get_session(conn, :keycloak_state)
      back = get(recycle(conn), ~p"/auth/keycloak/callback?code=c-1&state=#{state}")

      assert redirected_to(back) == "/log-in"
      assert Accounts.list_users() == []
    end

    test "a callback with someone else's state is refused", %{conn: conn} do
      keycloak_on()
      conn = get(conn, ~p"/auth/keycloak")
      back = get(recycle(conn), ~p"/auth/keycloak/callback?code=c-1&state=forged")
      assert redirected_to(back) == "/log-in"
    end

    test "an invitation is good once, by password", %{conn: conn} do
      admin = user_fixture("admin@example.org")
      admin_emails(["admin@example.org"])
      hall = hall_fixture("Annex")
      {:ok, token} = Accounts.invite(Accounts.scope(admin), hall, "new@example.org", "arbiter")

      assert html_response(get(conn, ~p"/invite/#{token}"), 200) =~ "invitation-form"

      made =
        post(build_conn(), ~p"/invite/#{token}", %{
          "user" => %{"email" => "ignored@example.org", "password" => password()}
        })

      assert redirected_to(made) == "/halls/#{hall.id}/enter"
      user = Accounts.get_user_by_email("new@example.org")
      assert Halls.roles(user) == %{hall.id => "arbiter"}

      assert response(get(build_conn(), ~p"/invite/#{token}"), 410)

      assert response(
               post(build_conn(), ~p"/invite/#{token}", %{"user" => %{"password" => password()}}),
               410
             )

      assert length(Accounts.list_users()) == 2
    end

    test "an invitation is good once, by 02cloud", %{conn: conn} do
      admin = user_fixture("admin@example.org")
      admin_emails(["admin@example.org"])
      keycloak_on()
      hall = hall_fixture("Annex")
      {:ok, token} = Accounts.invite(Accounts.scope(admin), hall, "guest@example.org", "viewer")

      keycloak_says(%{
        "sub" => "kc-guest",
        "email" => "guest@example.org",
        "email_verified" => true
      })

      conn = get(conn, ~p"/invite/#{token}")
      conn = get(recycle(conn), ~p"/auth/keycloak")
      state = get_session(conn, :keycloak_state)
      back = get(recycle(conn), ~p"/auth/keycloak/callback?code=c-1&state=#{state}")

      refute redirected_to(back) == "/log-in"
      user = Accounts.get_user_by_email("guest@example.org")
      assert Halls.roles(user) == %{hall.id => "viewer"}
      assert Accounts.get_invitation(token) == nil
    end

    test "on the server only an admin invites an address with no account", %{conn: _conn} do
      admin_emails(["admin@example.org"])
      owner = user_fixture("owner@example.org")
      hall = hall_fixture("Annex")
      member(hall, owner, "owner")
      existing = user_fixture("arbiter@example.org")

      scope = Accounts.scope(owner, hall.id)

      assert Accounts.invite(scope, hall, "stranger@example.org", "viewer") ==
               {:error, :admin_only}

      assert {:ok, _token} = Accounts.invite(scope, hall, existing.email, "arbiter")
    end

    test "a temporary password from an admin asks for a new one at sign-in", %{conn: conn} do
      admin = user_fixture("admin@example.org")
      admin_emails(["admin@example.org"])
      hall = hall_fixture("Annex")
      someone = member(hall, user_fixture("someone@example.org"), "arbiter")

      {:ok, view, _html} = live(log_in(conn, admin, hall), ~p"/halls/#{hall.id}")
      [m] = Halls.members(hall)
      view |> element("#member-#{m.id}-temporary") |> render_click()

      password =
        view
        |> element("#hall-temporary b")
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.text()

      signed =
        post(build_conn(), ~p"/log-in", %{
          "user" => %{"email" => someone.email, "password" => password}
        })

      assert redirected_to(signed) == "/account"
      assert redirected_to(get(recycle(signed), ~p"/boards")) == "/account"
    end

    test "changing the password asks for the current one", %{conn: conn} do
      user = user_fixture("keeper@example.org")
      conn = log_in(conn, user, hall_fixture("Annex"))

      new = %{
        "password" => "a-brand-new-password",
        "password_confirmation" => "a-brand-new-password"
      }

      refused = put(conn, ~p"/account/password", %{"user" => new})
      assert refused.status == 422

      wrong =
        put(conn, ~p"/account/password", %{"user" => Map.put(new, "current_password", "nope")})

      assert html_response(wrong, 422) =~ "is not your current password"
      assert Alnasl.Accounts.get_user_by_email_and_password(user.email, password())

      ok =
        put(conn, ~p"/account/password", %{"user" => Map.put(new, "current_password", password())})

      assert redirected_to(ok) == "/account"
      assert Alnasl.Accounts.get_user_by_email_and_password(user.email, "a-brand-new-password")
    end
  end
end
