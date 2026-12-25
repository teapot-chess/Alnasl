defmodule AlnaslWeb.Router do
  use AlnaslWeb, :router

  import AlnaslWeb.Hall, only: [gate: 2, put_locale: 2]
  import AlnaslWeb.UserAuth, only: [fetch_current_scope: 2]
  import Phoenix.LiveDashboard.Router

  # Every page of the site. Who may be here is `AlnaslWeb.Hall.gate/2`'s:
  # on a box without accounts, where the request comes from and the PIN;
  # once there is an account (and always on the server), signed in or not.
  # sobelow_skip ["Config.CSP"]
  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {AlnaslWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_scope
    plug :put_locale
    plug :gate
  end

  # The pages before the site: signing in, 02cloud, an invitation, the
  # sign-in link of a QR code, the account's password. Not behind the gate,
  # or nobody could get past it; each says itself whom it serves.
  # sobelow_skip ["Config.CSP"]
  pipeline :door do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {AlnaslWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_scope
    plug :put_locale
  end

  # Liveness for monitors and the deploy script (`Alnasl.Ops.Health`). No
  # pipeline at all - no session, no CSRF, no locale, no PIN, no sign-in -
  # and no log line per poll. Public by design, and says almost nothing.
  get "/healthz", AlnaslWeb.HealthController, :show, log: false

  # Standard HTTP-pollable delayed PGN broadcast feed (`live.pgn`). Public
  # by design and always filtered by the tournament's `broadcast_delay_seconds`.
  scope "/broadcast", AlnaslWeb do
    get "/round/:round/live.pgn", BroadcastController, :round
    get "/:tournament_id/round/:round/live.pgn", BroadcastController, :round
  end

  scope "/", AlnaslWeb do
    pipe_through :door

    get "/log-in", SessionController, :new
    post "/log-in", SessionController, :create
    delete "/log-out", SessionController, :delete
    get "/log-in/qr/:token", SessionController, :qr_page
    post "/log-in/qr/:token", SessionController, :qr

    get "/auth/keycloak", KeycloakAuthController, :new
    get "/auth/keycloak/callback", KeycloakAuthController, :callback
    get "/invite/:token", InvitationController, :show
    post "/invite/:token", InvitationController, :accept

    post "/accounts/first", AccountController, :first
    get "/account", AccountController, :show
    put "/account/password", AccountController, :update_password
  end

  # A join link opened in a browser: a page that says what it is for. Not
  # behind the PIN - the link is shown so that a bridge can reach it from
  # elsewhere, and the page holds nothing a code does not already give.
  # sobelow_skip ["Config.CSP", "Config.CSRF"]
  pipeline :join_page do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {AlnaslWeb.Layouts, :root}
    plug :put_secure_browser_headers
    plug :put_locale
  end

  scope "/join", AlnaslWeb do
    pipe_through :join_page
    get "/:code", JoinController, :show
  end

  # The bridge redeeming a code (`Alnasl.Bridges.redeem/2`). JSON from a
  # program, not a form from a browser: no session, no CSRF token, no PIN.
  # The code is the credential, good once and for fifteen minutes.
  scope "/join", AlnaslWeb do
    post "/:code", JoinController, :redeem
  end

  # Hall boxes and their spares (`Alnasl.Takeover`, docs/takeover.md): a
  # program with no session, no CSRF token and no PIN. Pairing takes a code;
  # everything else the box's own key. The controller answers 404 on an
  # Alnasl that is not a cloud.
  pipeline :takeover_api do
    plug :accepts, ["json"]
  end

  # The phone API (`AlnaslWeb.PhoneController`, docs/phone-api.md): no
  # cookie, no CSRF, no PIN page. The controller asks for a bearer token.
  pipeline :phone do
    plug :accepts, ["json"]
  end

  scope "/api/phone/v1", AlnaslWeb do
    pipe_through :phone

    get "/", PhoneController, :info
    post "/session", PhoneController, :create_session
    delete "/session", PhoneController, :delete_session
    get "/state", PhoneController, :state
    get "/ports", PhoneController, :ports
    get "/boards/:id", PhoneController, :board
    get "/boards/:id/alternatives", PhoneController, :alternatives
    post "/boards/:id/:action", PhoneController, :board_action
    post "/tournaments/:id/:action", PhoneController, :tournament_action
    post "/hall/:action", PhoneController, :hall_action
  end

  scope "/takeover", AlnaslWeb do
    pipe_through :takeover_api

    post "/join/:code", TakeoverController, :join
    post "/lease", TakeoverController, :lease
    post "/events", TakeoverController, :events
    put "/state", TakeoverController, :state
    get "/restore", TakeoverController, :restore
  end

  # Installed theme packs' stylesheets and fonts (`Alnasl.ThemePacks`). No
  # pipeline and no PIN: the PIN page wears the theme as well, and the
  # controller answers 404 to everything that is not a file of an accepted
  # pack.
  scope "/themes", AlnaslWeb do
    get "/:id/theme.css", ThemePackController, :css
    get "/:id/fonts/:file", ThemePackController, :font
  end

  # Support uploads (`Alnasl.Support`). A box sending its diagnostics is a
  # program with no session, no CSRF token and no account: no pipeline, and
  # the controller refuses everything while support is off.
  scope "/support", AlnaslWeb do
    post "/upload", SupportController, :upload
  end

  # Reading them: the support admins' (`ALNASL_SUPPORT_ADMINS`) and a 404
  # for everybody else, signed in or not - which is why `:gate` comes after
  # the support check and not before, where it would send a stranger to
  # the sign-in page and so tell them there is something here.
  # sobelow_skip ["Config.CSP"]
  pipeline :support do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {AlnaslWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_scope
    plug :put_locale
    plug AlnaslWeb.SupportAccess
    plug :gate
  end

  scope "/support", AlnaslWeb do
    pipe_through :support

    get "/download/:code", SupportController, :download

    live_session :support, on_mount: [AlnaslWeb.SupportAccess, AlnaslWeb.Hall] do
      live "/", SupportLive, :index
    end
  end

  scope "/", AlnaslWeb do
    pipe_through :browser

    get "/unlock", DoorController, :unlock
    post "/unlock", DoorController, :enter
    post "/lock", DoorController, :lock
    # A person's language: a form, not a link, so nothing a crawler or a
    # prefetching browser follows changes it (`DoorController.locale/2`).
    post "/locale", DoorController, :locale

    get "/files/round/:round", FileController, :round
    get "/files/round/:round/board/:board", FileController, :game
    get "/files/t/:tid/round/:round", FileController, :round
    get "/files/tournament", FileController, :tournament
    get "/files/t/:tid/tournament", FileController, :tournament
    get "/files/t/:tid/round/:round/board/:board", FileController, :game
    get "/files/capture/:board/:name", FileController, :capture
    get "/files/labels", LabelsController, :index
    get "/halls/:id/enter", HallController, :enter

    # "Connect an OpenPairings account" (`Alnasl.OpenPairings.Connect`): out
    # to OpenPairings' consent page and back with a grant. Controllers, not
    # the Setup page's socket: both ends need the browser's session (the
    # `state`) and the first ends in a redirect to another site. Behind the
    # gate like everything else; the controller checks the hall role itself.
    post "/setup/openpairings/connect", OpenPairingsConnectController, :start
    get "/setup/openpairings/callback", OpenPairingsConnectController, :callback

    # Every page of the site. One session, so moving between them keeps the
    # socket; the hook puts the language, the box's name and the connection
    # badge on each, and turns away a browser that has not given the PIN.
    live_session :hall, on_mount: AlnaslWeb.Hall do
      live "/", RoundLive, :index
      live "/round/:round", RoundLive, :index
      live "/round/:round/board/:board", GameLive, :show
      # The same pages for a tournament other than the box's own.
      live "/t/:tid", RoundLive, :index
      live "/t/:tid/round/:round", RoundLive, :index
      live "/t/:tid/round/:round/board/:board", GameLive, :show
      live "/boards", BoardsLive, :index
      live "/boards/number", WalkLive, :number
      live "/boards/find", WalkLive, :find
      live "/outbox", OutboxLive, :index
      live "/pgn", PgnLive, :index
      live "/recordings", RecordingsLive, :index
      live "/log", LogLive, :index
      live "/debug", DebugLive, :index
      live "/debug/:board", DebugLive, :board
      # An old recording, a line at a time; `current` is the one being made.
      live "/debug/:board/recording/:name", DebugRecordingLive, :show
      live "/setup", SetupLive, :index
      live "/setup/:section", SetupLive, :section
      live "/spare", SpareLive, :index
      live "/halls", HallsLive, :index
      live "/halls/:id", HallsLive, :show
      # Fair-play screening: the hall owner's and nobody else's, which the
      # page itself decides (`Alnasl.FairPlay.Access`), not the role the hall
      # gives an admin. Before the generic tab below, which would take it.
      live "/halls/:id/fair-play", FairPlayLive, :settings
      live "/halls/:id/:tab", HallsLive, :show
      live "/fair-play", FairPlayLive, :index
      # Shared reports are reached by owner or grantee alike; the page checks.
      live "/fair-play/pgn/:uid", FairPlayLive, :report
      live "/fair-play/pgn/:uid/round/:round", FairPlayLive, :report
      live "/fair-play/pgn/:uid/player", FairPlayLive, :player
      live "/fair-play/:tid", FairPlayLive, :report
      live "/fair-play/:tid/round/:round", FairPlayLive, :report
      live "/fair-play/:tid/player", FairPlayLive, :player
      live "/help", HelpLive, :index
      live "/help/:chapter", HelpLive, :chapter
      # Health, the off-site backup and the crash reports: the
      # installation's admins', which the page itself checks
      # (`AlnaslWeb.SystemAccess`, on mount and on every event).
      live "/system", SystemLive, :index
    end
  end

  # LiveDashboard, in production too, for the installation's admins only
  # (`AlnaslWeb.SystemAccess`): the plug on the HTTP request, the on_mount
  # hook on the socket, so neither half is reachable without the role. Its
  # pages read process state and metrics, not games, but process state is
  # somebody's business.
  pipeline :system_admin do
    plug AlnaslWeb.SystemAccess
  end

  scope "/system" do
    pipe_through [:browser, :system_admin]

    live_dashboard "/dashboard",
      metrics: AlnaslWeb.Telemetry,
      live_session_name: :system_dashboard,
      on_mount: [AlnaslWeb.SystemAccess]
  end

  # Prometheus NOC metrics (`AlnaslWeb.MetricsController`). Fetches session so
  # authenticated admins/owners can scrape remotely; direct loopback scrapes
  # work without a session.
  pipeline :metrics do
    plug :fetch_session
    plug :protect_from_forgery
    plug :fetch_current_scope
  end

  scope "/", AlnaslWeb do
    pipe_through :metrics
    get "/metrics", MetricsController, :show, log: false
  end

  # The box's own helpers asking whether a round is on (the nightly OS
  # update). No pipeline, no PIN; the controller refuses anything that is not
  # a connection from the loopback address.
  scope "/local", AlnaslWeb do
    get "/status", LocalStatusController, :show
  end
end
