defmodule AlnaslWeb.Hall do
  @moduledoc """
  What every page of the site needs before it draws anything: the language,
  the box's name, the connection to the results server - kept current - and
  the answer to "may this browser be here at all".

  ## Who may be here

  The box itself always may: a request from the loopback address is the
  kiosk browser on the box. A browser on another machine in the hall may
  once it has given the PIN (`/unlock`): there is always one
  (`Alnasl.AccessPin`). The plug (`gate/2`) decides for ordinary requests
  and notes in the session how the browser came in; `on_mount/4` reads that
  note for the LiveView socket.

  What the session keeps for a browser that gave the PIN is not "yes" but a
  stamp of the PIN (`pin_stamp/0`). A grant holds only while it matches the
  stamp of the PIN now, so a new PIN turns every earlier one away at once.

  ## The notice of a newer version

  `update` is `Alnasl.Updates.notice/0`: the release the box heard of, or
  `nil`. The frame shows it on every page, and its two buttons that install
  nothing - "Later" and "Don't ask again" - are answered here, once, for
  every page. Installing is Setup's, where there is room to say what it
  costs.
  """

  import Plug.Conn
  import Phoenix.Component, only: [assign: 2]

  import Phoenix.LiveView,
    only: [attach_hook: 4, connected?: 1, get_connect_params: 1, put_flash: 3, redirect: 2]

  use Gettext, backend: AlnaslWeb.Gettext

  alias Alnasl.{Accounts, Boards, Outbox, Seating, Settings, Tournaments, Updates}
  alias Alnasl.Accounts.Scope
  alias AlnaslWeb.UserAuth
  alias AlnaslWeb.Status

  # --- the plug ----------------------------------------------------------------

  @locale_cookie "_alnasl_locale"

  # At most one count of the outbox, and one redraw for it, a second a page.
  @link_every 1_000

  @doc "The cookie that keeps a person's language on a browser without an account."
  def locale_cookie, do: @locale_cookie

  @doc """
  Puts the language in place for a controller request: the account's own
  choice, or - nobody signed in - the one this browser chose (a cookie),
  or else the box's default (Setup). The browser's choice goes into the
  session too, where the LiveView socket finds it (`on_mount/4`). Needs
  `AlnaslWeb.UserAuth.fetch_current_scope/2` before it where there is one.
  """
  def put_locale(conn, _opts) do
    conn = fetch_cookies(conn)
    chosen = valid_locale(conn.cookies[@locale_cookie])
    Gettext.put_locale(AlnaslWeb.Gettext, locale(conn.assigns[:current_scope], chosen))

    if get_session(conn, :person_locale) == chosen,
      do: conn,
      else: put_session(conn, :person_locale, chosen)
  end

  @doc """
  The language a page is read in: the account's choice when someone is
  signed in, the browser's (`chosen`) when nobody is, else the box's.
  """
  def locale(scope, chosen) do
    case scope do
      %Scope{user: %{locale: locale}} -> valid_locale(locale) || box_locale()
      _nobody -> valid_locale(chosen) || box_locale()
    end
  end

  defp valid_locale(locale) when locale in ["en", "nl"], do: locale
  defp valid_locale(_other), do: nil

  @doc """
  With accounts (or on the server): the signed-in, and nobody else - the
  box itself included, because on a server every request arrives from the
  tunnel on the loopback address. Without: the box, and anybody else once
  they have given the PIN. Needs `AlnaslWeb.UserAuth.fetch_current_scope/2`
  before it.
  """
  def gate(conn, _opts) do
    local? = local_request?(conn)
    conn = put_session(conn, :local, local?)

    cond do
      Accounts.login_required?() ->
        case conn.assigns[:current_scope] do
          %Scope{user: %{must_change_password: true}} ->
            conn |> Phoenix.Controller.redirect(to: "/account") |> halt()

          %Scope{user: %{}} ->
            conn

          _nobody ->
            conn
            |> then(
              &if(&1.method == "GET",
                do: put_session(&1, :user_return_to, &1.request_path),
                else: &1
              )
            )
            |> Phoenix.Controller.redirect(to: "/log-in")
            |> halt()
        end

      allowed?(local?, get_session(conn, :unlocked)) or conn.request_path == "/unlock" ->
        conn

      true ->
        conn |> Phoenix.Controller.redirect(to: "/unlock") |> halt()
    end
  end

  @doc "May a browser in on a box without accounts: the box itself, or the PIN given."
  def allowed?(local?, unlocked), do: local? or granted?(unlocked)

  @doc "Whether `grant` (the session's `:unlocked`) is the stamp of the PIN now."
  def granted?(grant) when is_binary(grant), do: Plug.Crypto.secure_compare(grant, pin_stamp())
  def granted?(_grant), do: false

  @doc """
  The stamp a browser that gave the PIN carries in its session: the first
  16 bytes of HMAC-SHA256 of the PIN, keyed with the endpoint's
  `secret_key_base`. Nothing to guess the PIN from, and different the
  moment the PIN is.
  """
  def pin_stamp do
    key = AlnaslWeb.Endpoint.config(:secret_key_base)

    :hmac
    |> :crypto.mac(:sha256, key, "access-pin:" <> Alnasl.AccessPin.current())
    |> binary_part(0, 16)
    |> Base.encode64()
  end

  @doc """
  Whether a request is the box's own browser: from the loopback address, to
  a name only this machine answers to, and not through a proxy.

  The address alone is not enough. A web page open in a browser on this
  machine can point its own name at 127.0.0.1 once it has loaded (DNS
  rebinding); the browser then sends it here from loopback, as the same
  origin, and reads the answers. The `Host` it sends is still the page's
  own name, which it cannot choose, so the exemption only holds for
  `localhost`, the loopback addresses, and this machine's own host name.
  Anything else from loopback is asked for the PIN like any other machine.
  A proxy or tunnel on the box also connects from loopback, and says so
  with a forwarding header; that is not the box's browser either.
  """
  def local_request?(conn) do
    loopback?(conn.remote_ip) and own_host?(conn.host) and not forwarded?(conn)
  end

  @forwarding ~w(x-forwarded-for forwarded x-real-ip cf-connecting-ip x-forwarded-host)
  defp forwarded?(conn), do: Enum.any?(@forwarding, &(get_req_header(conn, &1) != []))

  @doc "Whether `host` (a `Host` header without its port) names this machine and nothing else."
  def own_host?(host) when is_binary(host) do
    host = host |> String.trim_trailing(".") |> String.downcase()

    host in ["localhost", "::1", "[::1]"] or String.ends_with?(host, ".localhost") or
      loopback_literal?(host) or host in machine_names() or
      host in Application.get_env(:alnasl, :local_hosts, [])
  end

  def own_host?(_host), do: false

  defp loopback_literal?(host) do
    case :inet.parse_ipv4strict_address(String.to_charlist(host)) do
      {:ok, address} -> loopback?(address)
      _not_ipv4 -> false
    end
  end

  # `:inet.gethostname/0` always answers `{:ok, name}`.
  defp machine_names do
    {:ok, name} = :inet.gethostname()
    name = name |> to_string() |> String.downcase()
    [name, name <> ".local"]
  end

  defp loopback?({127, _, _, _}), do: true
  defp loopback?({0, 0, 0, 0, 0, 0, 0, 1}), do: true
  defp loopback?({0, 0, 0, 0, 0, 65_535, 32_512, _}), do: true
  defp loopback?(_other), do: false

  @doc "The box's default language (Setup, admins): what a person who chose none reads."
  def box_locale do
    case Settings.get("locale") do
      locale when locale in ["en", "nl"] -> locale
      _other -> "en"
    end
  end

  # --- the LiveView hook -------------------------------------------------------

  def on_mount(:default, _params, session, socket) do
    scoped = mount_scope(session)

    locale =
      case scoped do
        {:ok, scope} -> locale(scope, session["person_locale"])
        _away -> locale(nil, session["person_locale"])
      end

    Gettext.put_locale(AlnaslWeb.Gettext, locale)

    case scoped do
      # An account in no hall yet has one page: the one that says so.
      {:ok, %Scope{hall: nil, open?: false}} when socket.view != AlnaslWeb.HallsLive ->
        {:halt, redirect(socket, to: "/halls")}

      {:ok, scope} ->
        scope = %{AlnaslWeb.Mode.mount(scope) | debug?: Alnasl.BoardLog.enabled?()}

        # Every time on this page is on the hall's wall clock (`Alnasl.Zone`).
        AlnaslWeb.Words.put_zone(hall_zone(scope, socket))

        if connected?(socket) do
          Outbox.subscribe()
          Settings.subscribe()
          Updates.subscribe()
          Tournaments.subscribe()
          Alnasl.Takeover.subscribe()
        end

        socket =
          socket
          |> assign(
            current_scope: AlnaslWeb.Tour.mount(scope),
            # Simple mode or everything (`AlnaslWeb.Mode`), for pages that
            # leave out a link to a page simple mode does not show.
            simple?: AlnaslWeb.Mode.simple?(scope),
            # What this role may do in this hall, for pages to hide the rest
            # (the server refuses it anyway: `AlnaslWeb.Permit`).
            may_arbiter: Scope.can?(scope, :arbiter),
            may_owner: Scope.can?(scope, :owner),
            may_admin: Scope.can?(scope, :admin),
            # The four things an accountless box keeps for its own browser (`AlnaslWeb.Permit.box_only?/2`).
            may_box: AlnaslWeb.Permit.box_owner?(scope, %{local?: session["local"] == true}),
            # The box's own browser: the one that sees and changes the PIN.
            local?: session["local"] == true,
            link: Outbox.status(scope),
            box: Settings.get("box_name") || "Alnasl",
            locale: locale,
            update: Scope.can?(scope, :admin) && not Accounts.server?() && Updates.notice(),
            phone_signin: nil,
            link_held: nil,
            current_path: "/"
          )
          |> refresh()
          # Where the page is: the hall picker and the language come back here.
          |> attach_hook(:hall_path, :handle_params, &path/3)
          # First: nothing below, and no page, sees an event the scope may not send.
          |> attach_hook(:permit, :handle_event, &AlnaslWeb.Permit.check/3)
          |> attach_hook(:hall, :handle_info, &info/2)
          |> attach_hook(:hall_update, :handle_event, &update_event/3)
          |> attach_hook(:hall_seating, :handle_event, &seating_event/3)
          |> attach_hook(:hall_phone, :handle_event, &phone_event/3)
          # The guided tour's start, skip and finish (`AlnaslWeb.Tour`).
          |> attach_hook(:tour, :handle_event, &AlnaslWeb.Tour.event/3)
          # Simple mode and everything (`AlnaslWeb.Mode`).
          |> attach_hook(:mode, :handle_event, &AlnaslWeb.Mode.event/3)

        {:cont, socket}

      {:redirect, to} ->
        {:halt, redirect(socket, to: to)}
    end
  end

  # The hall's zone: told by an owner's browser on connect (`app.js`), kept
  # by `Alnasl.Halls.note_zone/3`, else what the hall has.
  # A hall with no zone of a place (none yet, or the placeless `UTC` a box
  # nobody set up reports) shows the times on the wall clock of the browser
  # looking, when that names a place, rather than on the box's: a Pi keeps
  # UTC, and Brussels was an hour ahead of every line of the debug log.
  defp hall_zone(%Scope{hall: %{} = hall} = scope, socket) do
    reported = browser_zone(socket)
    noted = Alnasl.Halls.note_zone(scope, hall, reported)
    if Alnasl.Zone.place(noted), do: noted, else: Alnasl.Zone.place(reported) || noted
  end

  defp hall_zone(_scope, socket), do: Alnasl.Zone.place(browser_zone(socket))

  defp browser_zone(socket),
    do: if(connected?(socket), do: get_connect_params(socket)["time_zone"])

  defp path(_params, uri, socket) do
    %URI{path: path, query: query} = URI.parse(uri)
    here = if query in [nil, ""], do: path || "/", else: (path || "/") <> "?" <> query
    {:cont, assign(socket, current_path: AlnaslWeb.UserAuth.local_path(here))}
  end

  # Who the page is for: `{:ok, scope}`, or where to send the browser.
  defp mount_scope(session), do: session_scope(session)

  @doc """
  The scope of a LiveView's session: `{:ok, scope}`, or `{:redirect, to}`
  where a page would send the browser (the sign-in, the PIN, the password).
  For sockets outside the site's own pages (`AlnaslWeb.SystemAccess`).
  """
  def session_scope(session) do
    if Accounts.login_required?() do
      case UserAuth.session_user(session) do
        %{must_change_password: true} -> {:redirect, "/account"}
        %{} = user -> {:ok, Accounts.scope(user, session["hall_id"])}
        nil -> {:redirect, "/log-in"}
      end
    else
      if allowed?(session["local"] == true, session["unlocked"]),
        do: {:ok, Accounts.scope(nil, session["hall_id"])},
        else: {:redirect, "/unlock"}
    end
  end

  # "A sign-in code for a phone": a link that signs the phone in as this
  # account, once, within five minutes (`Alnasl.Accounts.create_qr_token/1`).
  defp phone_event("phone_signin", params, socket) do
    case socket.assigns.current_scope do
      %Scope{user: %{} = user} ->
        token = Accounts.create_qr_token(user)
        to = AlnaslWeb.UserAuth.safe(params["to"])

        {:halt,
         assign(socket,
           phone_signin: %{
             path: "/log-in/qr/" <> token <> "?" <> URI.encode_query(%{"to" => to}),
             expires_at:
               DateTime.add(
                 DateTime.utc_now(:second),
                 Alnasl.Accounts.UserToken.qr_minutes() * 60
               )
           }
         )}

      _open ->
        {:halt, socket}
    end
  end

  defp phone_event(_event, _params, socket), do: {:cont, socket}

  # Keeps the connection badge and the box's name current on every page. The
  # message goes on to the page, which may care too.
  # Only the badges move with the queue; the lines about boards wait for a
  # change of tournaments or boards.
  #
  # The queue changes with every move of every board, and every open page
  # used to count it again and redraw itself each time - a dozen times a
  # second in a busy hall, which a small box's browser does not keep up
  # with. The first change is shown at once; the rest of the next second's
  # are one redraw at its end (`@link_every`).
  defp info(:outbox_changed, %{assigns: %{link_held: held}} = socket) when held != nil,
    do: {:cont, assign(socket, link_held: :again)}

  defp info(:outbox_changed, socket), do: {:cont, link_now(socket)}

  defp info(:hall_link_free, %{assigns: %{link_held: :again}} = socket),
    do: {:halt, link_now(socket)}

  defp info(:hall_link_free, socket), do: {:halt, assign(socket, link_held: nil)}

  defp info({:setting, "box_name"}, socket) do
    {:cont,
     assign(socket,
       link: Outbox.status(socket.assigns[:current_scope]),
       box: Settings.get("box_name") || "Alnasl"
     )}
  end

  # Another browser of a box without accounts switched simple mode.
  defp info({:setting, "ui_mode"}, socket), do: {:cont, AlnaslWeb.Mode.follow(socket)}

  # Full debug switched, here or in another browser: the Debug page comes
  # into the menu, or leaves it.
  defp info({:setting, "board_debug_log"}, socket) do
    scope = %{socket.assigns.current_scope | debug?: Alnasl.BoardLog.enabled?()}
    {:cont, assign(socket, current_scope: scope)}
  end

  # A tournament, a code or a board's place changed: which boards are
  # outside, what is asked, what the badges say.
  defp info({:tournament, _id}, socket), do: {:cont, refresh(socket)}

  # The box's line to the cloud changed: its status line, and nothing else.
  # Only the two pages about it hear of it as well.
  defp info({:takeover, _what}, socket) do
    socket =
      case socket.assigns[:hall] do
        %{} = hall ->
          assign(socket, hall: Map.put(hall, :takeover, AlnaslWeb.TakeoverWords.line()))

        _none ->
          socket
      end

    if socket.view in [AlnaslWeb.SpareLive, AlnaslWeb.HallsLive],
      do: {:cont, socket},
      else: {:halt, socket}
  end

  defp info(:update_changed, socket),
    do:
      {:cont,
       assign(socket,
         update:
           Scope.can?(socket.assigns.current_scope, :admin) and not Accounts.server?() and
             Updates.notice()
       )}

  defp info(_other, socket), do: {:cont, socket}

  defp link_now(socket) do
    Process.send_after(self(), :hall_link_free, @link_every)
    link = Outbox.status(socket.assigns[:current_scope])
    hall = socket.assigns[:hall]
    socket = assign(socket, link: link, link_held: :quiet)

    if hall,
      do:
        assign(socket, hall: %{hall | heads: Status.heads(link, socket.assigns[:current_scope])}),
      else: refresh(socket)
  end

  # Both halt: no page has a clause for them, and a second click on a notice
  # that is already gone must not be a page's crash.
  defp update_event(event, _params, socket) when event in ~w(update_later update_never) do
    if Accounts.server?(), do: {:halt, socket}, else: update_event(event, socket)
  end

  defp update_event(_event, _params, socket), do: {:cont, socket}

  defp update_event("update_later", socket) do
    with %{version: version} <- socket.assigns[:update], do: Updates.later(version)
    {:halt, assign(socket, update: nil)}
  end

  defp update_event("update_never", socket) do
    Updates.put_mode("never")
    {:halt, assign(socket, update: nil)}
  end

  @doc "The badges and the lines about boards, drawn again (a page that changed them says so)."
  def refresh(socket),
    do: assign(socket, hall: Status.build(socket.assigns.link, socket.assigns[:current_scope]))

  # --- the answers to the lines about boards and tournaments ---------------------

  # The browser asks "are you there?" every few seconds; the time it takes
  # to be answered is the number in the bar. The answer carries the box's
  # clock, for the clocks that count down in the browser
  # (`AlnaslWeb.CoreComponents.clock/1`).
  defp seating_event("live_ping", _params, socket),
    do: {:halt, %{now: System.os_time(:millisecond)}, socket}

  defp seating_event("seat_put", %{"board" => board, "t" => t} = params, socket) do
    mode = if params["mode"] == "fresh", do: :fresh, else: :adopt

    with %{} = board <- Boards.get(board),
         %{} = tournament <- Tournaments.get(t) do
      {:ok, _board, carried} = Seating.put(board, tournament, carry: mode)
      {:halt, socket |> put_flash(:info, put_words(board, tournament, carried)) |> refresh()}
    else
      _gone -> {:halt, refresh(socket)}
    end
  end

  defp seating_event("seat_tables", %{"seat" => %{"id" => id} = params}, socket) do
    from = int(params["from"])
    to = int(params["to"]) || from

    with %{} = tournament <- Tournaments.get(id),
         true <- from != nil,
         hall_id = Scope.hall_id(socket.assigns[:current_scope]),
         {:ok, tournament, carried} <- Seating.assign_range(tournament, from, to, hall_id) do
      {:halt,
       socket
       |> put_flash(:info, range_words(tournament, from, to, carried, hall_id))
       |> refresh()}
    else
      _bad ->
        {:halt,
         socket
         |> put_flash(:error, gettext("Give the first and the last table: 5 and 8."))
         |> refresh()}
    end
  end

  defp seating_event("seat_decline", %{"t" => id}, socket) do
    with %{} = tournament <- Tournaments.get(id), do: Seating.decline(tournament)
    {:halt, refresh(socket)}
  end

  defp seating_event("seat_undo", _params, socket) do
    flash =
      case Seating.undo_auto() do
        :ok -> gettext("Undone: the boards play where they played before.")
        _nothing -> gettext("There is nothing to undo.")
      end

    {:halt, socket |> put_flash(:info, flash) |> refresh()}
  end

  defp seating_event("seat_dismiss", _params, socket) do
    Seating.dismiss_auto()
    {:halt, refresh(socket)}
  end

  defp seating_event(_event, _params, socket), do: {:cont, socket}

  defp int(text) do
    case Integer.parse(to_string(text)) do
      {n, ""} when n > 0 -> n
      _other -> nil
    end
  end

  @doc "What was done when a board was put in a tournament, in a sentence."
  def put_words(board, tournament, carried) do
    name = Tournaments.title(tournament) || ""
    base = gettext("%{board} now plays in %{tournament}.", board: board.name, tournament: name)
    base <> carried_words(carried)
  end

  @doc "What was done when a range of tables was given to a tournament."
  def range_words(tournament, from, to, carried, hall_id \\ nil) do
    name = Tournaments.title(tournament) || gettext("the hall's own tournament")

    # Board 1, unless the tournament's first boards are played in another hall.
    case Alnasl.Placements.in_hall(tournament, hall_id || Alnasl.Halls.of(tournament)) do
      %{first_board: first} when first > 1 ->
        gettext("Tables %{from}-%{to} play in %{name}: table %{from} is its board %{first}.",
          from: from,
          to: to,
          name: name,
          first: first
        )

      _first ->
        gettext("Tables %{from}-%{to} play in %{name}: table %{from} is its board 1.",
          from: from,
          to: to,
          name: name
        )
    end <> Enum.join(Enum.map(carried, &carried_words/1))
  end

  @doc "A game that was under way on a board that moved, and what became of it."
  def carried_words(nil), do: ""

  def carried_words(%{outcome: :adopted} = c),
    do:
      " " <>
        gettext(
          "The game under way (%{moves} moves) is board %{n} of round %{r} there now, under the pairing's names and sent in full. If it is not that game, set it aside on the board's page.",
          moves: c.moves,
          n: c.board_no,
          r: c.round
        )

  def carried_words(%{outcome: :fresh} = c),
    do:
      " " <>
        gettext(
          "The game under way (%{moves} moves) was closed without a result and kept where it was; the board begins again.",
          moves: c.moves
        )

  def carried_words(%{outcome: :left} = c),
    do:
      " " <>
        gettext(
          "The game under way (%{moves} moves) stays where it was: the board has no board number there.",
          moves: c.moves
        )
end
