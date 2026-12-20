defmodule AlnaslWeb.PhoneController do
  @moduledoc """
  The phone API (`/api/phone/v1`, docs/phone-api.md): what an arbiter's
  phone app (Manubrium) needs to number, link and repair the hall's boards
  without a browser.

  ## Who gets in

  Never a cookie, and never the loopback exemption: every call but the
  first two carries a bearer token. On a box with no accounts the token is
  had with the box's PIN, counted by `Alnasl.DoorGuard` like a PIN typed at
  the door, and it carries a stamp of that PIN: a new PIN voids it. With
  accounts it is had with the one-time sign-in code of the QR on Setup, and
  is a session of that account: signing out, or a new password, ends it.

  The PIN's own business (changing it, the network, updates, the tracker)
  is not here at all.

  A request that changes something has to say it is JSON, so that a web
  page elsewhere cannot send it with a plain form.
  """

  use AlnaslWeb, :controller

  alias Alnasl.{Accounts, DoorGuard, Log, Settings}
  alias Alnasl.Accounts.Scope
  alias AlnaslWeb.{Hall, PhoneActions, PhoneState}

  @api 1
  @salt "phone api"
  @max_age 30 * 86_400

  plug :json_only
  plug :locale
  plug :authenticate when action not in [:info, :create_session]

  @doc "GET /api/phone/v1: that this is an Alnasl, which, and how one gets in."
  def info(conn, _params) do
    json(conn, %{
      api: @api,
      app: "alnasl",
      name: Settings.get("box_name") || "Alnasl",
      version: to_string(Application.spec(:alnasl, :vsn)),
      sign_in: if(Accounts.login_required?(), do: "code", else: "pin")
    })
  end

  def create_session(conn, params) do
    if Accounts.login_required?(),
      do: with_code(conn, params["code"]),
      else: with_pin(conn, params["pin"])
  end

  def delete_session(conn, _params) do
    case conn.assigns.phone_token do
      {:account, session} -> Accounts.delete_session_token(session)
      :pin -> :ok
    end

    send_resp(conn, 204, "")
  end

  def state(conn, _params), do: json(conn, PhoneState.state(conn.assigns.scope))

  def board(conn, %{"id" => id}),
    do: reply(conn, PhoneState.board(conn.assigns.scope, id))

  def alternatives(conn, %{"id" => id, "ply" => ply}),
    do: reply(conn, PhoneActions.alternatives(conn.assigns.scope, id, ply))

  def alternatives(conn, _params), do: reply(conn, {:error, :bad_args})

  def board_action(conn, %{"id" => id, "action" => action}),
    do: reply(conn, PhoneActions.board(conn.assigns.scope, id, action, conn.body_params))

  def tournament_action(conn, %{"id" => id, "action" => action}),
    do: reply(conn, PhoneActions.tournament(conn.assigns.scope, id, action, conn.body_params))

  def hall_action(conn, %{"action" => action}),
    do: reply(conn, PhoneActions.hall(conn.assigns.scope, action, conn.body_params))

  def ports(conn, _params), do: reply(conn, PhoneActions.ports(conn.assigns.scope))

  # --- signing in ----------------------------------------------------------

  defp with_pin(conn, pin) when is_binary(pin) do
    from = conn.remote_ip |> :inet.ntoa() |> to_string()

    case DoorGuard.verify(conn.remote_ip, pin) do
      :ok ->
        Log.add(:info, "door.unlocked", %{from: from})
        token = Phoenix.Token.sign(conn, @salt, {:pin, Hall.pin_stamp()})
        conn |> put_status(201) |> json(%{token: token})

      :wrong ->
        Log.add(:warn, "door.refused", %{from: from})
        error(conn, 401, "wrong_pin", gettext("That is not the PIN."))

      {:wait, seconds} ->
        Log.add(:warn, "door.throttled", %{from: from})

        conn
        |> put_resp_header("retry-after", Integer.to_string(seconds))
        |> error(
          429,
          "wait",
          ngettext(
            "Too many wrong PINs. Try again in %{count} second.",
            "Too many wrong PINs. Try again in %{count} seconds.",
            seconds
          )
        )
    end
  end

  defp with_pin(conn, _none),
    do: error(conn, 401, "pin_needed", gettext("That is not the PIN."))

  # The sign-in code is long, random, good once and for five minutes
  # (`Alnasl.Accounts.create_qr_token/1`).
  defp with_code(conn, code) when is_binary(code) do
    case Accounts.use_qr_token(code) do
      {:ok, user} ->
        session = Accounts.generate_session_token(user)
        token = Phoenix.Token.sign(conn, @salt, {:account, session})
        conn |> put_status(201) |> json(%{token: token})

      :error ->
        error(
          conn,
          401,
          "bad_code",
          gettext("That sign-in code is used or has run out. Make a new one on Setup.")
        )
    end
  end

  defp with_code(conn, _none) do
    error(
      conn,
      401,
      "bad_code",
      gettext("That sign-in code is used or has run out. Make a new one on Setup.")
    )
  end

  # --- the plugs -----------------------------------------------------------

  defp authenticate(conn, _opts) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         {:ok, held} <- Phoenix.Token.verify(conn, @salt, token, max_age: @max_age),
         {:ok, scope, kind} <- scope_of(held) do
      assign(conn, :scope, scope) |> assign(:phone_token, kind)
    else
      _no -> conn |> error(401, "unauthorized", gettext("Sign in again.")) |> halt()
    end
  end

  defp scope_of({:pin, stamp}) do
    if not Accounts.login_required?() and Hall.granted?(stamp),
      do: {:ok, Accounts.scope(nil, nil), :pin},
      else: :error
  end

  defp scope_of({:account, session}) do
    case Accounts.login_required?() && Accounts.get_user_by_session_token(session) do
      %{must_change_password: false} = user ->
        case Accounts.scope(user, nil) do
          %Scope{hall: nil, open?: false} -> :error
          scope -> {:ok, scope, {:account, session}}
        end

      _gone ->
        :error
    end
  end

  defp scope_of(_other), do: :error

  defp json_only(%{method: method} = conn, _opts) when method in ["POST", "DELETE"] do
    case get_req_header(conn, "content-type") do
      ["application/json" <> _] -> conn
      _other -> conn |> error(415, "json_only", "application/json") |> halt()
    end
  end

  defp json_only(conn, _opts), do: conn

  # The sentences the phone shows as they are, in its language where the box
  # speaks it.
  defp locale(conn, _opts) do
    wanted =
      case get_req_header(conn, "accept-language") do
        ["nl" <> _] -> "nl"
        ["en" <> _] -> "en"
        _other -> Hall.box_locale()
      end

    Gettext.put_locale(AlnaslWeb.Gettext, wanted)
    conn
  end

  # --- answers -------------------------------------------------------------

  defp reply(conn, :ok), do: json(conn, %{ok: true})
  defp reply(conn, {:ok, answer}), do: json(conn, answer)
  defp reply(conn, {:error, reason}), do: refuse(conn, reason)

  defp refuse(conn, :forbidden),
    do:
      error(
        conn,
        403,
        "forbidden",
        gettext("Your role in this hall lets you follow the games, not change them.")
      )

  defp refuse(conn, :not_found), do: error(conn, 404, "not_found", "")
  defp refuse(conn, :bad_args), do: error(conn, 422, "bad_args", "")

  defp refuse(conn, {:occupied, name}),
    do:
      conn
      |> put_status(409)
      |> json(%{error: "occupied", message: "", by: name})

  defp refuse(conn, {code, message}) when is_atom(code) and is_binary(message),
    do: error(conn, 409, Atom.to_string(code), message)

  defp refuse(conn, reason) when is_atom(reason),
    do: error(conn, 409, Atom.to_string(reason), "")

  defp error(conn, status, code, message),
    do: conn |> put_status(status) |> json(%{error: code, message: message})
end
