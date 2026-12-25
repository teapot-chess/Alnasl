defmodule AlnaslWeb.BoardsLive do
  @moduledoc """
  The physical boards: what is plugged in, what each one reads, how well it
  answers, and which board of the round it is.

  Before a round this is where the arbiter walks down the row: every board
  connected, every starting position right (the check says what is wrong, in
  pieces and squares), every board linked to its number.

  The page opens on that: how many are ready, what is still to be sorted out,
  each with its button (`AlnaslWeb.ReadyComponents`), and the ready ones a
  line each. The tools for setting up a hall stand beside it. Under them is the
  table with everything about every board: numbers, links, signal, cables.
  """

  use AlnaslWeb, :live_view

  alias Alnasl.{BoardLog, Boards, Finder, Settings, Tables, Tournaments, Tracker}
  alias AlnaslWeb.{BridgeComponents, ReadyComponents, Scope, TableWords, Words}

  # How long a touched board stays lit.
  @found_ms 6_000

  @presets %{
    "none" => %{},
    "mild" => %{"lift" => 0.08, "hover" => 0.05, "slide" => 0.1, "takeback" => 0.03},
    "rough" => %{
      "lift" => 0.15,
      "knock" => 0.08,
      "hover" => 0.1,
      "slide" => 0.2,
      "takeback" => 0.08,
      "swap" => 0.03,
      "missed" => 0.05,
      "clock_miss" => 0.1
    }
  }

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Boards.subscribe()
      Finder.subscribe()
      Alnasl.Bridges.subscribe()
      Settings.subscribe()
    end

    # The page is about one tournament at a time: the one the boards play in, until
    # the arbiter picks another.
    # Asked once for both: asking is the slow part of this page.
    snapshots = Boards.page_snapshots()
    first = opening_tournament(socket.assigns.current_scope, snapshots)

    {:ok,
     socket
     |> assign(
       page_title: gettext("Boards"),
       refresh_due?: false,
       bridge_message: nil,
       server?: Alnasl.Accounts.server?(),
       tid: first.id,
       round: first.round,
       find?: false,
       lit: nil,
       seeking: nil,
       missed: nil,
       move_request: nil,
       # The row of the table "Change" opened it at.
       changing: nil,
       sort_by: :table,
       row_order: nil,
       board_from: nil,
       board_to: nil,
       board_search: "",
       found: nil,
       swap_form: to_form(%{"a" => "", "b" => ""}, as: :swap)
     )
     |> assign(
       add_form:
         add_form(if(socket.assigns[:simple?], do: %{"driver" => "dgt_serial"}, else: %{})),
       order_form: to_form(%{"first" => "1"}, as: :order)
     )
     |> load(snapshots, discover?: true)}
  end

  # The tournament the hall's boards play in: the one with the most boards on
  # a game, then the most boards at all. The first in the list is only first
  # because it was added first, which says nothing about tonight.
  defp opening_tournament(scope, snapshots) do
    snapshots = Alnasl.Halls.here(scope, snapshots)

    scope
    |> Alnasl.Halls.active()
    |> Enum.max_by(fn t ->
      mine = Enum.filter(snapshots, &(&1[:tournament_id] == t.id))
      {Enum.count(mine, &(&1[:board_no] != nil)), length(mine)}
    end)
  end

  defp add_form(params) do
    defaults = %{
      "driver" => "simulator",
      "name" => "",
      "port" => "",
      "game" => "1",
      "speed" => "20",
      "faults" => "mild"
    }

    to_form(Map.merge(defaults, params), as: :board)
  end

  defp load(socket, all \\ nil, opts \\ []) do
    %{tid: tid, round: round} = socket.assigns
    all = all || Boards.page_snapshots()
    scope = socket.assigns.current_scope
    # Keep existing rows pinned in their current order while the page is open so
    # numbering a board or a remote link change never shifts a row under the
    # arbiter's hand (or blurs an open select). Initial mount and explicit clicks
    # on "By table" / "Arrival order" recompute `row_order`.
    snapshots = scope |> Alnasl.Halls.here(all) |> Enum.sort_by(& &1.id)
    row_order = sync_row_order(socket.assigns[:row_order], snapshots, socket.assigns.sort_by)
    checks = Tables.checks(tid, round, all)
    everyone = Tournaments.list()
    tournaments = Alnasl.Halls.playing(scope, everyone) |> Enum.reject(& &1.gone)

    debug_on? = socket.assigns[:may_arbiter] == true and BoardLog.enabled?()

    debug_telemetry =
      if debug_on? do
        build_debug_telemetry(snapshots)
      else
        nil
      end

    round_boards = Tournaments.boards(tid, round)

    # Enumerating OS serial ports (`Boards.discover/1`) is expensive and must
    # NOT run on every 400 ms PubSub tick — only on mount or explicit rescan.
    found =
      if Keyword.get(opts, :discover?, false) or is_nil(socket.assigns[:found]) do
        Boards.discover(all)
      else
        used = Map.new(all, &{&1.port, &1.name})
        ports = Enum.map(socket.assigns.found.ports, &Map.put(&1, :used_by, used[&1.port]))
        %{socket.assigns.found | ports: ports}
      end

    assign(socket,
      snapshots: snapshots,
      row_order: row_order,
      remaps: Tables.remaps(snapshots),
      checks: checks,
      ready?: Tables.ready?(checks),
      wizard?: Finder.state(Alnasl.Halls.filter_id(socket.assigns.current_scope)).wizard != nil,
      found: found,
      pairings: Map.new(round_boards, &{&1.board, &1}),
      numbers: Enum.map(round_boards, & &1.board),
      rounds: Enum.uniq(Tournaments.rounds(tid) ++ [round]) |> Enum.sort(),
      tournaments: tournaments,
      shown: Alnasl.Halls.active(scope),
      names:
        Map.new(everyone, &{&1.id, Tournaments.title(&1) || gettext("The hall's own tournament")}),
      by_id: Map.new(everyone, &{&1.id, &1}),
      hall_id: Alnasl.Accounts.Scope.hall_id(scope),
      bridge_hall_id: bridge_hall(scope),
      hall_bridges: hall_bridges(scope),
      bridges: BridgeComponents.list(bridge_hall(scope)),
      debug_on?: debug_on?,
      debug_telemetry: debug_telemetry,
      refresh_due?: false
    )
  end

  defp build_debug_telemetry(snapshots) do
    procs = Map.new(snapshots, &{&1.id, Boards.process_stats(&1.id)})
    log_counts = Map.new(snapshots, &{&1.id, BoardLog.count(&1.id)})

    polls_ok = Enum.reduce(snapshots, 0, fn s, acc -> acc + (s.stats[:polls_ok] || 0) end)
    polls_missed = Enum.reduce(snapshots, 0, fn s, acc -> acc + (s.stats[:polls_missed] || 0) end)
    positions = Enum.reduce(snapshots, 0, fn s, acc -> acc + (s.stats[:positions] || 0) end)
    connected = Enum.count(snapshots, & &1.connected?)

    anomalies =
      Enum.count(snapshots, fn s ->
        (s[:dead] || []) != [] or (s[:phantoms] || []) != [] or (s[:confused] || []) != [] or
          (s[:unseen] || []) != [] or (s[:missing] || []) != [] or
          s[:warning] != nil
      end)

    poll_pct =
      if polls_ok + polls_missed > 0,
        do: Float.round(polls_ok * 100.0 / (polls_ok + polls_missed), 1),
        else: nil

    tracker = Map.merge(Tracker.defaults(), Settings.get("tracker") || %{})

    %{
      procs: procs,
      log_counts: log_counts,
      total: length(snapshots),
      connected: connected,
      polls_ok: polls_ok,
      polls_missed: polls_missed,
      poll_pct: poll_pct,
      positions: positions,
      anomalies: anomalies,
      total_logs: log_counts |> Map.values() |> Enum.sum(),
      settle_ms: tracker[:settle_ms] || tracker["settle_ms"] || Tracker.defaults().settle_ms,
      search_depth:
        tracker[:search_depth] || tracker["search_depth"] || Tracker.defaults().search_depth
    }
  end

  attr :bridges, :list, required: true
  attr :message, :string, default: nil
  attr :owner?, :boolean, required: true
  attr :hall_id, :integer, required: true

  # The hall's bridges inside "Add a board": the same state as the Bridges tab
  # (connected or not, ports with Read, boards), and the same commands.
  defp bridge_panel(assigns) do
    ~H"""
    <div id="add-bridge" class="stack">
      <p class="note">
        {gettext(
          "Boards on a bridge - Arkab on another computer in the hall - are read there. Read beside a port makes the bridge read the boards on it; they appear in the list below."
        )}
      </p>

      <p :if={@message} id="add-bridge-message" class="note" role="status">{@message}</p>

      <div :if={@bridges == []} id="add-bridge-none" class="empty">
        <b>{gettext("This hall has no bridge yet")}</b>
        <p>
          <.link id="add-bridge-link" navigate={~p"/halls/#{@hall_id}/bridges"}>
            {gettext("Add a bridge on the Bridges tab")}
          </.link>
        </p>
      </div>

      <ul :if={@bridges != []} id="add-bridge-list" class="dests">
        <li :for={%{bridge: b, live: live} <- @bridges} id={"add-bridge-#{b.id}"}>
          <BridgeComponents.bridge_state bridge={b} live={live} owner?={@owner?} />
        </li>
      </ul>

      <p :if={@bridges != []}>
        <.link id="add-bridge-link" navigate={~p"/halls/#{@hall_id}/bridges"}>
          {gettext("Open the Bridges tab")}
        </.link>
      </p>
    </div>
    """
  end

  # The hall whose bridges the page lists: the account's, or the box's own.
  defp bridge_hall(scope), do: Alnasl.Accounts.Scope.hall_id(scope) || Alnasl.Halls.own_id()

  # This hall's bridges, for the server's empty state: name, whether one is
  # connected, how many boards it reports.
  defp hall_bridges(scope) do
    if Alnasl.Accounts.server?() do
      hall = Alnasl.Accounts.Scope.hall_id(scope)

      for b <- Alnasl.Halls.visible(scope, Alnasl.Bridges.list()), Alnasl.Halls.of(b) == hall do
        %{
          bridge: b,
          up?: Alnasl.Bridges.live(b.id) != nil,
          boards: length(Alnasl.Bridges.rows(b))
        }
      end
    else
      []
    end
  end

  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :class, :string, default: nil
  attr :value, :any, default: nil
  attr :options, :list, required: true, doc: "`[{value, label}]`"

  # A select the page re-renders under, without closing it. LiveView leaves
  # a focused select alone - unless its markup changed, and then it blurs it
  # on purpose (dom_patch.ts, "blur focused select if it changed"), which
  # shuts the list the arbiter has open. Eight boards re-render this page
  # every half second, and a row whose number or options moved under the
  # arbiter's hand (2026-11-23, tournament 311) lost its list, and its
  # choice with it. So the select is never patched (`phx-update="ignore"`);
  # the `.SteadySelect` hook copies what the server says from the data
  # attributes, which LiveView does keep up to date, when it is safe to.
  defp steady_select(assigns) do
    assigns =
      assign(assigns,
        current: to_string(assigns.value || ""),
        pairs: Enum.map(assigns.options, fn {v, l} -> [to_string(v), to_string(l)] end)
      )

    ~H"""
    <div
      id={"#{@id}-box"}
      class="steady-select"
      phx-update="ignore"
      phx-hook=".SteadySelect"
      data-value={@current}
      data-options={Jason.encode!(@pairs)}
    >
      <select id={@id} name={@name} class={@class}>
        <option :for={[v, l] <- @pairs} value={v} selected={v == @current}>{l}</option>
      </select>
    </div>
    """
  end

  # The board numbers a row's select offers: "not linked", the round's
  # pairings, and the number the board feeds now, wherever that is.
  defp link_options(numbers, s, round) do
    own = if s.round == round && s.board_no, do: [s.board_no], else: []

    [{"", gettext("not linked")}] ++
      for n <- Enum.sort(Enum.uniq(numbers ++ own)), do: {n, gettext("board %{n}", n: n)}
  end

  # The tournaments a board's select offers: those placed in this hall, and
  # the one the board plays in now, wherever that is placed.
  defp row_options(placed, by_id, current) do
    cond do
      current == nil or Enum.any?(placed, &(&1.id == current)) -> placed
      by_id[current] -> placed ++ [by_id[current]]
      true -> placed
    end
  end

  # A real port: the box asks the line who is on it. One board is a board; two
  # or more are a loop, and each gets a row. Nobody has to know which it is.
  defp add_port(socket, "", _name),
    do: {:noreply, put_flash(socket, :error, gettext("Choose the serial port the board is on."))}

  defp add_port(socket, port, name) do
    case Alnasl.Loops.add(port, name) do
      {:ok, :loop, boards} ->
        {:noreply,
         socket
         |> put_flash(:info, loop_added(boards))
         |> assign(add_form: add_form(%{"driver" => "dgt_serial"}))
         |> load()}

      {:ok, :single, [board]} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("\"%{name}\" added and connected.", name: board.name))
         |> assign(add_form: add_form(%{"driver" => "dgt_serial"}))
         |> load()}

      {:error, %Ecto.Changeset{}} ->
        {:noreply,
         put_flash(socket, :error, gettext("That board could not be added. Check the fields."))}
    end
  end

  defp loop_added(boards) do
    ngettext(
      "That port is a loop. %{count} board answers on it: %{names}.",
      "That port is a loop. %{count} boards answer on it, each with its own row: %{names}.",
      length(boards),
      names: Enum.map_join(boards, ", ", & &1.name)
    )
  end

  # --- events ------------------------------------------------------------------

  @impl true
  # Adding boards and reading ports is for a box with ports of its own; the
  # server's panels are not drawn, and these events get nothing.
  def handle_event(event, _params, %{assigns: %{server?: true}} = socket)
      when event in ~w(change_add add read_as_loop rescan),
      do: {:noreply, socket}

  # Read, Read again and Forget on a bridge's port, as on the hall's Bridges
  # tab: the hall's owner only; the rest see the state.
  def handle_event("bridge_command", params, socket) do
    scope = socket.assigns.current_scope
    hall = bridge_hall(scope)

    if Alnasl.Accounts.Scope.can?(scope, :owner, hall) do
      {:noreply, BridgeComponents.handle("bridge_command", params, socket, hall)}
    else
      {:noreply,
       put_flash(
         socket,
         :error,
         gettext("Your role in this hall does not let you do that.")
       )}
    end
  end

  def handle_event("add", %{"board" => %{"driver" => "bridge"}}, socket),
    do: {:noreply, socket}

  def handle_event("change_add", %{"board" => params}, socket),
    do: {:noreply, assign(socket, add_form: add_form(params))}

  def handle_event("add", %{"board" => params}, socket) do
    driver = params["driver"]
    count = length(socket.assigns.snapshots)

    name =
      case String.trim(params["name"] || "") do
        "" ->
          if(driver == "simulator",
            do: Boards.free_name(&gettext("Simulator %{n}", n: &1)),
            else: Boards.free_name(&gettext("Board %{n}", n: &1))
          )

        name ->
          name
      end

    if driver == "simulator" do
      attrs = %{
        name: name,
        driver: "simulator",
        port: "sim-#{System.unique_integer([:positive])}",
        options: %{
          "game" => int(params["game"], 1),
          "speed" => int(params["speed"], 20),
          "faults" => Map.get(@presets, params["faults"], %{}),
          # Fast play is more than faults: it is also how quickly the
          # hands move and how late the clock reports.
          "profile" => if(params["faults"] == "bullet", do: "bullet"),
          "seed" => count + 1
        }
      }

      case Boards.create(attrs) do
        {:ok, board} ->
          {:noreply,
           socket
           |> put_flash(:info, gettext("\"%{name}\" added and connected.", name: board.name))
           |> assign(add_form: add_form(%{"driver" => driver}))
           |> load()}

        {:error, _changeset} ->
          {:noreply,
           put_flash(socket, :error, gettext("That board could not be added. Check the fields."))}
      end
    else
      add_port(socket, String.trim(params["port"] || ""), name)
    end
  end

  def handle_event("read_as_loop", %{"id" => id}, socket) do
    with_board(socket, id, fn board ->
      case Alnasl.Loops.read_as_loop(board) do
        {:ok, boards} ->
          {:noreply, socket |> put_flash(:info, loop_added(boards)) |> load()}

        {:error, :not_a_loop} ->
          {:noreply,
           socket
           |> put_flash(
             :error,
             gettext("Only one board answers on that port now. It is read as one board again.")
           )
           |> load()}

        {:error, _reason} ->
          {:noreply,
           socket
           |> put_flash(:error, gettext("The port could not be opened. Try again in a moment."))
           |> load()}
      end
    end)
  end

  def handle_event("toggle_debug", _params, socket) do
    if socket.assigns.may_arbiter do
      next = not BoardLog.enabled?()
      Settings.put("board_debug_log", next)

      {:noreply,
       socket
       |> put_flash(
         :info,
         if(next,
           do: gettext("Full debug is on: there is a Debug page in the menu."),
           else: gettext("Full debug is off.")
         )
       )
       |> load()}
    else
      {:noreply, socket}
    end
  end

  def handle_event("toggle", %{"id" => id}, socket) do
    with_board(socket, id, fn board ->
      if board.enabled, do: Boards.disconnect(board), else: Boards.connect(board)
      {:noreply, load(socket)}
    end)
  end

  def handle_event("flip", %{"id" => id}, socket) do
    with_board(socket, id, fn board ->
      case Boards.flip(board, not board.flipped) do
        :ok -> {:noreply, load(socket)}
        _not_running -> {:noreply, put_flash(socket, :error, gettext("Connect the board first."))}
      end
    end)
  end

  # Removing a board: the row goes, and with it the reading. Its games stay
  # (a game belongs to a tournament's round and board, not to the reader),
  # and so do its captures. A bridge's board is also told to the bridge,
  # which would otherwise report it at once and make the row again.
  def handle_event("delete", %{"id" => id}, socket) do
    with_board(socket, id, fn board ->
      told = Alnasl.Bridges.forget_board(board)
      Boards.delete(board)

      message =
        case told do
          :local ->
            gettext("\"%{name}\" removed. Its game is kept.", name: board.name)

          :sent ->
            gettext(
              "\"%{name}\" removed, and the bridge told to stop reporting it. Its game is kept.",
              name: board.name
            )

          :offline ->
            gettext(
              "\"%{name}\" removed. Its bridge is not connected, so it will report the board again when it is: forget the board on the bridge to stop that. Its game is kept.",
              name: board.name
            )
        end

      {:noreply,
       socket
       |> put_flash(if(told == :offline, do: :error, else: :info), message)
       |> load()}
    end)
  end

  def handle_event("rename", %{"board_id" => id, "name" => name}, socket) do
    with_board(socket, id, fn board ->
      name = String.trim(name)

      cond do
        name == "" or String.length(name) > 60 ->
          {:noreply,
           put_flash(socket, :error, gettext("A board's name is one to 60 characters."))}

        name == board.name ->
          {:noreply, socket}

        true ->
          {:ok, _board} = Boards.update(board, %{name: name})

          {:noreply,
           socket
           |> put_flash(
             :info,
             gettext("\"%{old}\" is now \"%{new}\".", old: board.name, new: name)
           )
           |> load()}
      end
    end)
  end

  # A board number another table already plays is not taken on a change of
  # the select: the change fires for every option a keyboard or a scroll
  # wheel passes on its way, and each one took that board's game away from
  # the table that had it. 2026-11-23, Barco cup round 6: someone stepped
  # through the list on eight tables and left six of them feeding nothing.
  # Taking a board from another table is asked first (`confirm_move`).
  def handle_event("link", %{"board_id" => id, "board_no" => value}, socket) do
    with_board(socket, id, fn board ->
      case Integer.parse(value) do
        {number, ""} when number > 0 ->
          case occupant(board, socket.assigns.round, number) do
            nil ->
              Boards.link(board, socket.assigns.round, number)
              {:noreply, socket |> assign(move_request: nil) |> load()}

            other ->
              request = %{
                board_id: board.id,
                to: board.name,
                from: other.name,
                board_no: number,
                round: socket.assigns.round
              }

              {:noreply, socket |> assign(move_request: request) |> load()}
          end

        _none ->
          Boards.unlink(board)
          {:noreply, socket |> assign(move_request: nil) |> load()}
      end
    end)
  end

  # A LiveChess pick of a pairing another table plays: asked like the
  # select, then placed the LiveChess way.
  def handle_event(
        "confirm_move",
        _params,
        %{assigns: %{move_request: %{livechess: {tid, round, no}} = req}} = socket
      ) do
    with_board(socket, req.board_id, fn board ->
      socket = assign(socket, move_request: nil)

      case Alnasl.LiveChessMatch.choose(board.id, tid, round, no) do
        :ok -> {:noreply, load(socket)}
        _gone -> {:noreply, socket |> put_flash(:error, pairing_gone()) |> load()}
      end
    end)
  end

  def handle_event("confirm_move", _params, %{assigns: %{move_request: %{} = req}} = socket) do
    with_board(socket, req.board_id, fn board ->
      # The round asked about, not the one the page has moved on to since.
      Boards.link(board, req.round, req.board_no)
      {:noreply, socket |> assign(move_request: nil) |> load()}
    end)
  end

  def handle_event("confirm_move", _params, socket), do: {:noreply, socket}

  def handle_event("cancel_move", _params, socket),
    do: {:noreply, assign(socket, move_request: nil)}

  # A LiveChess board on a pairing the arbiter picks. A pairing another
  # table already plays is asked first, as the select asks (`confirm_move`):
  # one click on a candidate must not leave the other table feeding nothing.
  def handle_event("livechess_place", %{"id" => id} = params, socket) do
    with_board(socket, id, fn board ->
      with {tid, ""} <- Integer.parse(params["tid"] || ""),
           {round, ""} <- Integer.parse(params["round"] || ""),
           {no, ""} <- Integer.parse(params["no"] || "") do
        case Boards.occupant(board, tid, round, no) do
          nil ->
            case Alnasl.LiveChessMatch.choose(board.id, tid, round, no) do
              :ok ->
                {:noreply, socket |> assign(move_request: nil) |> load()}

              _gone ->
                {:noreply, socket |> put_flash(:error, pairing_gone()) |> load()}
            end

          other ->
            request = %{
              board_id: board.id,
              to: board.name,
              from: other.name,
              board_no: no,
              livechess: {tid, round, no}
            }

            {:noreply, socket |> assign(move_request: request) |> load()}
        end
      else
        _no -> {:noreply, socket |> put_flash(:error, pairing_gone()) |> load()}
      end
    end)
  end

  def handle_event("livechess_rematch", %{"id" => id}, socket) do
    with_board(socket, id, fn board ->
      Alnasl.LiveChessMatch.rematch(board.id)
      {:noreply, load(socket)}
    end)
  end

  # Which tournament this board plays in: one board, by hand. A range of
  # tables is given to a tournament on the Setup page.
  def handle_event("tournament", %{"board_id" => id, "tournament_id" => value}, socket) do
    with %{} = board <- Boards.get(id),
         {tid, ""} <- Integer.parse(value),
         %{} = tournament <- Tournaments.get(tid) do
      Tables.assign(board, tournament)
    end

    {:noreply, load(socket)}
  end

  def handle_event("pick_tournament", %{"tournament_id" => value}, socket) do
    with {tid, ""} <- Integer.parse(value), %{} = tournament <- Tournaments.get(tid) do
      {:noreply, socket |> assign(tid: tournament.id, round: tournament.round) |> load()}
    else
      _none -> {:noreply, socket}
    end
  end

  def handle_event("link_in_order", %{"order" => %{"first" => first}}, socket) do
    first = int(first, 1)

    Tables.number_in_order(
      socket.assigns.round,
      first,
      Alnasl.Halls.filter_id(socket.assigns.current_scope),
      socket.assigns.tid
    )

    count = length(socket.assigns.snapshots)

    {:noreply,
     socket
     |> put_flash(
       :info,
       gettext("%{count} board(s) numbered %{from}-%{to}: table and board of round %{round}.",
         count: count,
         from: first,
         to: first + count - 1,
         round: socket.assigns.round
       )
     )
     |> load()}
  end

  # The sticker: which table this board stands on.
  def handle_event("table", %{"board_id" => id, "table_no" => value}, socket) do
    with_board(socket, id, fn board ->
      case String.trim(value) do
        "" ->
          if board.table_no, do: Tables.set_table(board, nil)
          {:noreply, load(socket)}

        text ->
          case Integer.parse(text) do
            {number, ""} when number > 0 and number < 10_000 ->
              {:noreply, socket |> numbered(board, number) |> load()}

            _bad ->
              {:noreply,
               socket
               |> put_flash(:error, gettext("A table number is a number from 1 to 9999."))
               |> load()}
          end
      end
    end)
  end

  def handle_event("back_to_table", %{"id" => id}, socket) do
    with_board(socket, id, fn board ->
      Tables.clear_remap(board)
      {:noreply, load(socket)}
    end)
  end

  def handle_event("unlink_all", _params, socket) do
    if socket.assigns.may_arbiter do
      ids = MapSet.new(socket.assigns.snapshots, & &1.id)

      count =
        Boards.list()
        |> Enum.filter(&(&1.id in ids and &1.board_no != nil))
        |> Enum.reduce(0, fn board, acc ->
          Boards.unlink(board)
          acc + 1
        end)

      {:noreply,
       socket
       |> put_flash(
         :info,
         ngettext(
           "Unlinked %{count} board from the round.",
           "Unlinked %{count} boards from the round.",
           count
         )
       )
       |> load()}
    else
      {:noreply, socket}
    end
  end

  def handle_event("clear_remaps", _params, socket) do
    Tables.clear_remaps(Alnasl.Halls.filter_id(socket.assigns.current_scope))

    {:noreply,
     socket
     |> put_flash(:info, gettext("Every board feeds the board of its table number again."))
     |> load()}
  end

  def handle_event("swap", %{"swap" => %{"a" => a, "b" => b}}, socket) do
    with {a, ""} <- Integer.parse(a),
         {b, ""} <- Integer.parse(b),
         true <- a != b,
         %{} = first <- Boards.get(a),
         %{} = second <- Boards.get(b) do
      Tables.swap(first, second)

      {:noreply,
       socket
       |> put_flash(
         :info,
         gettext("\"%{a}\" and \"%{b}\" changed places for this round.",
           a: first.name,
           b: second.name
         )
       )
       |> load()}
    else
      _bad ->
        {:noreply, put_flash(socket, :error, gettext("Choose two different boards to swap."))}
    end
  end

  # "Number in order" on the line for boards without a table number.
  def handle_event("number_in_order", _params, socket),
    do: handle_event("link_in_order", %{"order" => %{"first" => "1"}}, socket)

  # "Change" on a line above: that board's row, with all its fields.
  def handle_event("change_board", %{"id" => id}, socket) do
    with_board(socket, id, fn board ->
      {:noreply,
       socket
       |> assign(changing: board.id)
       |> push_event("boards:found", %{id: "board-#{board.id}"})}
    end)
  end

  # "Which board is this?": from now on a touched board lights up.
  def handle_event("find_toggle", _params, socket) do
    {:noreply, assign(socket, find?: not socket.assigns.find?, lit: nil)}
  end

  # "Show me": the arbiter goes looking for this one; touching it confirms.
  # Pressed on a row far down, the answer is at the top: bring it into view.
  def handle_event("show_me", %{"id" => id}, socket) do
    with_board(socket, id, fn board ->
      {:noreply,
       socket
       |> assign(seeking: board.id, missed: nil)
       |> push_event("boards:found", %{id: "seeking-banner"})}
    end)
  end

  def handle_event("stop_seeking", _params, socket),
    do: {:noreply, assign(socket, seeking: nil, missed: nil)}

  def handle_event("round", %{"round" => round}, socket) do
    {:noreply,
     socket
     |> assign(round: int(round, socket.assigns.round), move_request: nil)
     |> load()}
  end

  def handle_event("rescan", _params, socket), do: {:noreply, load(socket, nil, discover?: true)}

  def handle_event("sector_filter", %{"sector" => params}, socket) do
    {:noreply,
     assign(socket,
       board_from: parse_board_bound(params["from"]),
       board_to: parse_board_bound(params["to"]),
       board_search: String.trim(params["q"] || "")
     )}
  end

  def handle_event("clear_sector_filter", _params, socket) do
    {:noreply, assign(socket, board_from: nil, board_to: nil, board_search: "")}
  end

  def handle_event("sort_boards", %{"sort" => "table"}, socket) do
    {:noreply,
     assign(socket,
       sort_by: :table,
       row_order: compute_row_order(socket.assigns.snapshots, :table)
     )}
  end

  def handle_event("sort_boards", %{"sort" => "arrival"}, socket) do
    {:noreply,
     assign(socket,
       sort_by: :arrival,
       row_order: compute_row_order(socket.assigns.snapshots, :arrival)
     )}
  end

  def handle_event("bulk_pause", _params, socket), do: bulk_set_paused(socket, true)
  def handle_event("bulk_resume", _params, socket), do: bulk_set_paused(socket, false)

  defp bulk_set_paused(socket, paused?) do
    visible =
      visible_snapshots(
        socket.assigns.snapshots,
        socket.assigns.board_from,
        socket.assigns.board_to,
        socket.assigns.board_search,
        socket.assigns.row_order
      )

    count =
      visible
      |> Enum.filter(&(&1.board_no != nil and &1.round != nil))
      |> Enum.count(fn snap ->
        case Boards.pause(snap.id, paused?) do
          :ok ->
            true

          _not_running ->
            case Alnasl.Games.current(snap.tournament_id, snap.round, snap.board_no) do
              %Alnasl.Games.Game{} = game ->
                game = Alnasl.Games.pause(game, paused?)
                unless paused?, do: Alnasl.Outbox.enqueue(game, nil, true)
                true

              nil ->
                false
            end
        end
      end)

    message =
      if paused? do
        ngettext(
          "Paused sending for %{count} board.",
          "Paused sending for %{count} boards.",
          count
        )
      else
        ngettext(
          "Resumed sending for %{count} board.",
          "Resumed sending for %{count} boards.",
          count
        )
      end

    {:noreply, socket |> put_flash(:info, message) |> load()}
  end

  defp visible_snapshots(snapshots, from, to, q, row_order) do
    pos = (row_order || []) |> Enum.with_index() |> Map.new()

    snapshots
    |> Enum.filter(fn s ->
      num = s[:board_no] || s[:table_no]
      from_ok = is_nil(from) or (is_integer(num) and num >= from)
      to_ok = is_nil(to) or (is_integer(num) and num <= to)
      from_ok and to_ok and snap_query_match?(s, q)
    end)
    |> Enum.sort_by(fn s -> {Map.get(pos, s.id, 1_000_000_000), s.id} end)
  end

  defp sync_row_order(nil, snapshots, sort_by), do: compute_row_order(snapshots, sort_by)

  defp sync_row_order(existing, snapshots, _sort_by) do
    present = MapSet.new(snapshots, & &1.id)
    kept = Enum.filter(existing, &MapSet.member?(present, &1))
    kept_set = MapSet.new(kept)

    added =
      snapshots
      |> Enum.reject(&MapSet.member?(kept_set, &1.id))
      |> Enum.sort_by(& &1.id)
      |> Enum.map(& &1.id)

    kept ++ added
  end

  defp compute_row_order(snapshots, :arrival),
    do: snapshots |> Enum.sort_by(& &1.id) |> Enum.map(& &1.id)

  defp compute_row_order(snapshots, :table) do
    snapshots
    |> Enum.sort_by(fn s ->
      num = s[:table_no] || s[:board_no]
      {if(is_integer(num), do: 0, else: 1), num || 0, s.id}
    end)
    |> Enum.map(& &1.id)
  end

  defp snap_query_match?(_s, q) when q in [nil, ""], do: true

  defp snap_query_match?(s, q) do
    needle = String.downcase(q)

    [
      s[:name],
      s[:serial],
      s[:port],
      s[:white],
      s[:black],
      s[:board_no] && Integer.to_string(s.board_no),
      s[:table_no] && Integer.to_string(s.table_no)
    ]
    |> Enum.any?(fn
      val when is_binary(val) -> String.contains?(String.downcase(val), needle)
      _other -> false
    end)
  end

  defp parse_board_bound(nil), do: nil
  defp parse_board_bound(""), do: nil

  defp parse_board_bound(val) when is_binary(val) do
    case Integer.parse(String.trim(val)) do
      {n, ""} when n > 0 -> n
      _other -> nil
    end
  end

  defp parse_board_bound(n) when is_integer(n) and n > 0, do: n
  defp parse_board_bound(_other), do: nil

  # The board an event names, or a word that it is gone: another tab, or
  # another arbiter, may have removed it since this page was drawn.
  defp pairing_gone, do: gettext("That pairing is not there any more.")

  defp occupant(board, round, board_no),
    do: Boards.occupant(board, board.tournament_id, round, board_no)

  # A LiveChess board: who LiveChess says is playing, which pairing that
  # is (`Alnasl.LiveChessMatch`), and when it is none, why, with the
  # pairings to pick from.
  attr :board, :map, required: true
  attr :lc, :map, required: true
  attr :may_arbiter, :boolean, default: false

  defp livechess(assigns) do
    assigns = assign(assigns, facts: assigns.lc.facts, match: assigns.lc.match || %{})

    ~H"""
    <div id={"livechess-#{@board.id}"} class="stack livechess">
      <div id={"livechess-players-#{@board.id}"} class="note">
        <b>{gettext("LiveChess")}</b>
        <span :if={@facts[:round] && @facts[:game]}>
          · {gettext("round %{r}, game %{g}", r: @facts.round, g: @facts.game)}
        </span>

        <div>
          <span class="dot white"></span>{player_name(@facts[:white]) || gettext("White")} - <span class="dot black"></span>{player_name(
            @facts[:black]
          ) || gettext("Black")}
        </div>
      </div>

      <div :if={@facts[:no_game]} id={"livechess-no-game-#{@board.id}"} class="note">
        {gettext(
          "No game in LiveChess on this board yet: the starting position stands in until one is started."
        )}
      </div>

      <.badge
        :if={@facts[:forfeit]}
        id={"livechess-forfeit-#{@board.id}"}
        tone="warn"
        icon="warning"
      >
        {gettext("LiveChess says: forfeit (%{side}).", side: Words.forfeit_side(@facts.forfeit))}
      </.badge>

      <%= case @match[:status] do %>
        <% status when status in [:placed, :manual] -> %>
          <div id={"livechess-placed-#{@board.id}"} class="note">
            {if status == :manual,
              do: gettext("Put on this board by hand."),
              else: gettext("On its pairing by its players.")}
            <.button
              :if={status == :manual and @may_arbiter}
              id={"livechess-rematch-#{@board.id}"}
              small
              variant="ghost"
              phx-click="livechess_rematch"
              phx-value-id={@board.id}
            >{gettext("Match by players again")}</.button>
          </div>

          <.badge
            :if={@match[:reversed?]}
            id={"livechess-reversed-#{@board.id}"}
            tone="warn"
            icon="warning"
          >
            {gettext("The colours are the other way round from the pairing.")}
          </.badge>
        <% status when status in [:none, :ambiguous, :claimed, :taken, :no_pairings] -> %>
          <div id={"livechess-unplaced-#{@board.id}"} class="callout warn">
            <div>
              {gettext("On no pairing: %{why}.", why: Words.livechess_why(status))}
              <span :if={@match[:other]}>({@match.other})</span>
            </div>

            <div :if={@may_arbiter and (@match[:candidates] || []) != []} class="row wrap">
              <.button
                :for={c <- Enum.take(@match.candidates, 12)}
                id={"livechess-pick-#{@board.id}-#{c.tid}-#{c.round}-#{c.board}"}
                small
                phx-click="livechess_place"
                phx-value-id={@board.id}
                phx-value-tid={c.tid}
                phx-value-round={c.round}
                phx-value-no={c.board}
              >
                {candidate_text(c)}
              </.button>
            </div>
          </div>
        <% _waiting -> %>
      <% end %>
    </div>
    """
  end

  defp player_name(%{name: name}) when is_binary(name), do: name
  defp player_name(_none), do: nil

  defp candidate_text(c) do
    board =
      case c.match do
        %{number: m, board: b} -> gettext("match %{m}, board %{b}", m: m, b: b)
        _none -> gettext("board %{n}", n: c.label || c.board)
      end

    "#{board}: #{c.white || "?"} - #{c.black || "?"}"
  end

  defp with_board(socket, id, fun) do
    with {id, ""} <- Integer.parse(to_string(id)),
         %Alnasl.Boards.Board{} = board <- Boards.get(id) do
      fun.(board)
    else
      _gone ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("That board is no longer there."))
         |> load()}
    end
  end

  # A sticker is on one board, and a board of the round is fed by one: a
  # number given here may take one from another board. That is said, with
  # the board it was taken from - a number that changes without a word is a
  # number the arbiter stops trusting.
  defp numbered(socket, board, number) do
    before = Map.new(Boards.list(), &{&1.id, &1})
    Tables.set_table(board, number)

    lines =
      for other <- Boards.list(),
          other.id != board.id,
          was = before[other.id],
          line <- side_effects(was, other, number),
          do: line

    if lines == [], do: socket, else: put_flash(socket, :info, Enum.join(lines, " "))
  end

  defp side_effects(was, now, number) do
    Enum.reject(
      [
        if(was.table_no != nil and now.table_no == nil,
          do:
            gettext(
              "\"%{name}\" no longer has table %{table}: a table number is on one board only.",
              name: now.name,
              table: was.table_no
            )
        ),
        if(was.board_no != nil and now.board_no == nil,
          do:
            gettext(
              "\"%{name}\" no longer feeds board %{board} of round %{round}: that is the board of table %{table} now.",
              name: now.name,
              board: was.board_no,
              round: was.round,
              table: number
            )
        )
      ],
      &is_nil/1
    )
  end

  # What Remove asks: what goes, and what stays, said for this board.
  defp remove_question(s) do
    playing? = s.running? and s[:game_status] == "live" and s.plies != []

    cond do
      s.driver == "remote" and playing? ->
        gettext(
          "A game is being played on \"%{name}\". Remove it anyway? The moves so far are kept, but nothing reads the board any more, and its bridge is told to stop reporting it.",
          name: s.name
        )

      s.driver == "remote" ->
        gettext(
          "Remove \"%{name}\"? Its game and captures are kept, and its bridge is told to stop reporting it.",
          name: s.name
        )

      playing? ->
        gettext(
          "A game is being played on \"%{name}\". Remove it anyway? The moves so far are kept, but nothing reads the board any more.",
          name: s.name
        )

      true ->
        gettext("Remove \"%{name}\"? Its game and captures are kept.", name: s.name)
    end
  end

  defp int(text, default) do
    case Integer.parse(to_string(text)) do
      {n, _} when n > 0 -> n
      _bad -> default
    end
  end

  @impl true
  def handle_info({:board, _id}, %{assigns: %{refresh_due?: true}} = socket),
    do: {:noreply, socket}

  def handle_info({:board, _id}, socket) do
    Process.send_after(self(), :refresh, 400)
    {:noreply, assign(socket, refresh_due?: true)}
  end

  def handle_info(:refresh, socket), do: {:noreply, load(socket)}

  def handle_info({:bridges, {:reply, bridge_id, _id, ok?, error}}, socket),
    do: {:noreply, BridgeComponents.answered(socket, bridge_id, ok?, error)}

  def handle_info({:bridges, _what}, socket), do: {:noreply, load(socket)}

  def handle_info({:finder, {:touch, id, at}}, %{assigns: %{seeking: seeking}} = socket)
      when seeking != nil do
    if id == seeking do
      name = Enum.find_value(socket.assigns.snapshots, &(&1.id == id && &1.name))

      {:noreply,
       socket
       |> assign(seeking: nil, missed: nil)
       |> light(id, at)
       |> put_flash(:info, gettext("That is the one: \"%{name}\".", name: name || "?"))}
    else
      {:noreply, socket |> assign(missed: id) |> light(id, at)}
    end
  end

  def handle_info({:finder, {:touch, id, at}}, %{assigns: %{find?: true}} = socket),
    do: {:noreply, light(socket, id, at)}

  def handle_info({:finder, :wizard}, socket), do: {:noreply, load(socket)}
  def handle_info({:finder, {:complete, _hall_id}}, socket), do: {:noreply, load(socket)}

  def handle_info({:unfound, at}, %{assigns: %{lit: %{at: at}}} = socket),
    do: {:noreply, assign(socket, lit: nil)}

  def handle_info({:setting, "board_debug_log"}, socket), do: {:noreply, load(socket)}

  def handle_info(_other, socket), do: {:noreply, socket}

  # Lights a row up for a few seconds and brings it into view.
  defp light(socket, id, at) do
    Process.send_after(self(), {:unfound, at}, @found_ms)

    socket
    |> assign(lit: %{id: id, at: at})
    |> push_event("boards:found", %{id: "board-#{id}"})
  end

  defp touched_at(ms), do: ms |> DateTime.from_unix!(:millisecond) |> Words.time()

  # --- the board being looked for ---------------------------------------------

  attr :seeking, :integer, required: true, doc: "the id of the board looked for"
  attr :missed, :integer, default: nil, doc: "the id of the board touched instead"
  attr :snapshots, :list, required: true
  attr :pairings, :map, required: true
  attr :tid, :integer, required: true
  attr :round, :integer, required: true
  attr :bridges, :list, required: true

  # A board that answers is found by touching it. One that does not cannot
  # feel a thing, so what is known about its whereabouts is said instead.
  defp seeking(assigns) do
    assigns = assign(assigns, board: Enum.find(assigns.snapshots, &(&1.id == assigns.seeking)))

    ~H"""
    <div
      :if={@board}
      id="seeking-banner"
      class={["callout", !@board.connected? && "bad"]}
      role="status"
    >
      <%= if @board.connected? do %>
        <b>
          {gettext("Look for \"%{name}\": %{sticker}.",
            name: @board.name,
            sticker: TableWords.sticker(@board)
          )}
        </b>

        <span>
          {gettext(
            "An electronic board carries its serial number on a label underneath. Lift a piece on the board you think it is: Alnasl says whether you are right."
          )}
        </span>

        <span :if={@missed} id="seeking-missed" class="flag">
          <% other = Enum.find(@snapshots, &(&1.id == @missed)) %> {gettext(
            "Not that one - that was \"%{name}\".",
            name: (other && other.name) || "?"
          )}
        </span>
        <.button id="stop-seeking" small phx-click="stop_seeking">{gettext("Stop looking")}</.button>
      <% else %>
        <b>
          {gettext("\"%{name}\" does not answer, so it cannot show which board it is.",
            name: @board.name
          )}
        </b>

        <ul id="seeking-where" class="seeking-where">
          <li id="seeking-sticker">
            {gettext("Look for %{sticker}.", sticker: TableWords.sticker(@board))}
          </li>

          <li :if={plays = plays(@board, @pairings, @tid, @round)} id="seeking-plays">{plays}</li>

          <li :if={through = through(@board, @bridges)} id="seeking-through">{through}</li>

          <li :if={@board.last_seen} id="seeking-heard">
            {gettext("Last heard from at %{t}.", t: Words.hm(@board.last_seen))}
          </li>

          <li :if={!@board.running?} id="seeking-off">
            {gettext("It is disconnected here: \"Connect\" on its row below brings it back.")}
          </li>
        </ul>

        <span class="note">
          {gettext("When it answers again, lift a piece on it to be sure it is the one.")}
        </span>
        <.button id="stop-seeking" small phx-click="stop_seeking">{gettext("Close")}</.button>
      <% end %>
    </div>
    """
  end

  # The game the board stands at, when it is one of the round on the page.
  defp plays(%{tournament_id: tid, round: round, board_no: no}, pairings, tid, round)
       when no != nil do
    case pairings[no] do
      %{white: white, black: black} when is_binary(white) and is_binary(black) ->
        gettext("It stands at board %{n}: %{white} - %{black}.",
          n: no,
          white: white,
          black: black
        )

      _unnamed ->
        gettext("It stands at board %{n}.", n: no)
    end
  end

  defp plays(_board, _pairings, _tid, _round), do: nil

  # Which computer has the cable.
  defp through(%{driver: "remote", port: "bridge-" <> rest}, bridges) do
    with {id, ":" <> _name} <- Integer.parse(rest),
         %{bridge: bridge, live: live} <- Enum.find(bridges, &(&1.bridge.id == id)) do
      if live,
        do:
          gettext(
            "The bridge \"%{name}\" is connected: check this board's cable and power at that computer.",
            name: bridge.name
          ),
        else:
          gettext(
            "The bridge \"%{name}\" is not connected: look at that computer and its network first.",
            name: bridge.name
          )
    else
      _unknown -> nil
    end
  end

  defp through(%{driver: driver, port: port}, _bridges)
       when driver in ["dgt_serial", "dgt_bus"] and port != nil,
       do: gettext("It is read on port %{p}.", p: port)

  defp through(_board, _bridges), do: nil

  # --- page --------------------------------------------------------------------

  # A board on a loop is asked dozens of times a second, so answered against
  # missed is a signal. A board on a port of its own is asked once in three
  # seconds and misses only by being dropped (cable out, port gone), so
  # what it can honestly be given is the number of times it dropped. Told
  # by the driver: a board through a bridge is on a loop on its own side.
  defp signal(%{polls_ok: ok, polls_missed: missed}, driver) when ok + missed > 0 do
    if driver == "dgt_serial", do: {:drops, missed}, else: percent_signal(ok, missed)
  end

  defp signal(_stats, _info), do: nil

  defp percent_signal(ok, missed) do
    percent = round(ok * 100 / (ok + missed))

    tone =
      cond do
        percent >= 98 -> nil
        percent >= 85 -> "warn"
        true -> "bad"
      end

    {percent, tone}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      nav={:boards}
      help={:boards}
      link={@link}
      hall={@hall}
      update={@update}
      box={@box}
      locale={@locale}
      scope={@current_scope}
      path={@current_path}
      title={gettext("Boards")}
      subtitle={gettext("%{n} known", n: length(@snapshots))}
    >
      <:actions>
        <form
          :if={length(@shown) > 1}
          id="boards-tournament-form"
          phx-change="pick_tournament"
          class="row"
        >
          <label for="boards-tournament" class="note">{gettext("Tournament")}</label>
          <select id="boards-tournament" name="tournament_id" class="input fit">
            <option :for={t <- @shown} value={t.id} selected={t.id == @tid}>{@names[t.id]}</option>
          </select>
        </form>

        <form id="boards-round-form" phx-change="round" class="row">
          <label for="boards-round" class="note">{gettext("Linking for round")}</label>
          <select id="boards-round" name="round" class="input fit">
            <option :for={n <- @rounds} value={n} selected={n == @round}>{n}</option>
          </select>
        </form>

        <button
          :if={@may_arbiter}
          id="boards-debug-toggle"
          type="button"
          class={["btn small debug-toggle", @debug_on? && "on"]}
          role="switch"
          aria-checked={to_string(@debug_on?)}
          phx-click="toggle_debug"
        >
          <span class="debug-dot" aria-hidden="true"></span>
          <span>{if @debug_on?, do: gettext("Full debug: on"), else: gettext("Full debug")}</span>
        </button>
      </:actions>

      <div :if={@move_request} id="move-request" class="callout" role="alertdialog">
        <b>
          {gettext("Board %{n} is already played on %{from}.",
            n: @move_request.board_no,
            from: @move_request.from
          )}
        </b>

        <span>
          {gettext("Move it to %{to}? %{from} is then linked to nothing.",
            to: @move_request.to,
            from: @move_request.from
          )}
        </span>

        <div class="row">
          <.button id="confirm-move" small variant="primary" phx-click="confirm_move">
            {gettext("Move board %{n} here", n: @move_request.board_no)}
          </.button>
          <.button id="cancel-move" small phx-click="cancel_move">{gettext("Cancel")}</.button>
        </div>
      </div>

      <div :if={@find?} id="find-banner" class="callout" role="status">
        <b>{gettext("Lift a piece on the board you mean.")}</b>
        <span>
          {gettext(
            "The board that feels it lights up here for a few seconds. With several boards touched, the last one wins."
          )}
        </span>

        <.link :if={!@simple?} navigate={~p"/boards/find"}>{gettext("Open this on a phone-sized page")}</.link>
      </div>

      <.seeking
        :if={@seeking}
        seeking={@seeking}
        missed={@missed}
        snapshots={@snapshots}
        pairings={@pairings}
        tid={@tid}
        round={@round}
        bridges={@bridges}
      />
      <div :if={@wizard?} id="wizard-banner" class="callout" role="status">
        <b>{gettext("Numbering by touch is running.")}</b>
        <span>{gettext("Every board touched for the first time gets the next table number.")}</span>
        <.link navigate={~p"/boards/number"}>{gettext("Go to the run")}</.link>
      </div>

      <div class="boards-top">
        <div class="boards-main">
          <ReadyComponents.readiness
            :if={@snapshots != []}
            round={@round}
            tid={@tid}
            checks={@checks}
            ready?={@ready?}
            snapshots={@snapshots}
            pairings={@pairings}
            may_arbiter={@may_arbiter}
          />
        </div>

        <aside id="boards-setup" class="boards-setup" aria-labelledby="boards-setup-title">
          <h2 id="boards-setup-title">{gettext("Setting up the hall")}</h2>

          <%!-- Three ways to number, each saying what it does: "Show me" on a
          row finds a board, it numbers nothing. --%>
          <div :if={@may_arbiter and @snapshots != []} id="numbering" class="stack">
            <div id="numbering-touch" class="stack">
              <.button id="number-by-touch" variant="primary" navigate={~p"/boards/number"}>
                {gettext("Number boards by touching them")}
              </.button>

              <.button
                :if={Enum.any?(@snapshots, &(&1.board_no != nil))}
                id="unlink-all-boards"
                small
                variant="ghost"
                phx-click="unlink_all"
                data-confirm={
                  gettext(
                    "Unlink every board in this hall from its round board number? Games already played stay."
                  )
                }
              >
                {gettext("Unlink all boards")}
              </.button>

              <p class="note">
                {gettext(
                  "Lift a piece on table 1's board, then on table 2's, and so on: each board gets the next table number. From the box or from a phone."
                )}
              </p>
            </div>

            <details
              id="order-tool"
              class="setup-more"
              phx-mounted={JS.ignore_attributes("open")}
            >
              <summary class="btn">{gettext("Number boards in order")}</summary>

              <.form
                for={@order_form}
                id="link-in-order-form"
                phx-submit="link_in_order"
                class="stack"
              >
                <div class="row">
                  <label for="order-first" class="note">{gettext("Starting at")}</label>
                  <input
                    id="order-first"
                    type="number"
                    min="1"
                    name="order[first]"
                    value={@order_form[:first].value}
                    class="input num-s"
                  />
                  <.button
                    id="link-in-order"
                    type="submit"
                    data-confirm={
                      gettext(
                        "Give every board, in the order they were connected, consecutive table numbers - and link each to that board of round %{n}?",
                        n: @round
                      )
                    }
                  >
                    {gettext("Number in order")}
                  </.button>
                </div>

                <p class="note">
                  {gettext("Every board at once, in the order they were connected in.")}
                </p>
              </.form>
            </details>

            <p id="numbering-by-hand" class="note">
              {gettext(
                "Or one at a time: \"Give a number\" or \"Change\" opens a board's row, with the column Table. \"Show me\" on that row only helps you find the board; it gives no number."
              )}
            </p>
          </div>

          <.button
            id="find-toggle"
            variant={if @find?, do: "primary"}
            phx-click="find_toggle"
            aria-pressed={to_string(@find?)}
          >
            {gettext("Which board is this?")}
          </.button>

          <details
            :if={@may_arbiter and length(@snapshots) > 1}
            id="swap-tool"
            class="setup-more"
            phx-mounted={JS.ignore_attributes("open")}
          >
            <summary class="btn">{gettext("Swap two boards")}</summary>

            <.form for={@swap_form} id="swap-form" phx-submit="swap" class="stack">
              <label for="swap-a" class="note">{gettext("For this round, swap the boards of")}</label>
              <select id="swap-a" name="swap[a]" class="input">
                <option value="">{gettext("choose...")}</option>

                <option :for={s <- @snapshots} value={s.id}>{s.name}</option>
              </select>
              <label for="swap-b" class="note">{gettext("and")}</label>
              <select id="swap-b" name="swap[b]" class="input">
                <option value="">{gettext("choose...")}</option>

                <option :for={s <- @snapshots} value={s.id}>{s.name}</option>
              </select>
              <.button id="swap-submit" type="submit">{gettext("Swap")}</.button>
            </.form>
          </details>

          <.button
            :if={@may_arbiter and @remaps != %{}}
            id="clear-remaps"
            type="button"
            phx-click="clear_remaps"
          >
            {gettext("All back to their table numbers")}
          </.button>
          <.button id="print-labels" href={~p"/files/labels"}>{gettext("Labels")}</.button>
        </aside>
      </div>

      <section
        :if={@debug_on? and @debug_telemetry}
        id="boards-debug-deck"
        class="debug-deck"
        aria-label={gettext("Live hardware telemetry")}
      >
        <div class="debug-kpi">
          <span class="debug-kpi-label">{gettext("Connected boards")}</span>
          <b class="debug-kpi-val mono">
            {@debug_telemetry.connected}/{@debug_telemetry.total}
          </b>
          <span class="debug-kpi-sub">{gettext("online now")}</span>
        </div>

        <div class="debug-kpi">
          <span class="debug-kpi-label">{gettext("Bus & poll health")}</span>
          <b class="debug-kpi-val mono">
            {if @debug_telemetry.poll_pct, do: "#{@debug_telemetry.poll_pct}%", else: "—"}
          </b>
          <span class="debug-kpi-sub mono">
            {@debug_telemetry.polls_ok} ok · {@debug_telemetry.polls_missed} miss
          </span>
        </div>

        <div class="debug-kpi">
          <span class="debug-kpi-label">{gettext("Sensor readings")}</span>
          <b class="debug-kpi-val mono">{@debug_telemetry.positions}</b>
          <span class="debug-kpi-sub">{gettext("frames processed")}</span>
        </div>

        <div class="debug-kpi">
          <span class="debug-kpi-label">{gettext("Sensor anomalies")}</span>
          <b class={["debug-kpi-val mono", @debug_telemetry.anomalies > 0 && "is-warn"]}>
            {@debug_telemetry.anomalies}
          </b>
          <span class="debug-kpi-sub">{gettext("dead / ghost / confused / unseen")}</span>
        </div>

        <div class="debug-kpi">
          <span class="debug-kpi-label">{gettext("Event ring")}</span>
          <b class="debug-kpi-val mono">{@debug_telemetry.total_logs}</b>
          <span class="debug-kpi-sub">{gettext("buffered events")}</span>
        </div>

        <div class="debug-kpi">
          <span class="debug-kpi-label">{gettext("Tracker profile")}</span>
          <b class="debug-kpi-val mono">{@debug_telemetry.settle_ms} ms</b>
          <span class="debug-kpi-sub mono">
            {gettext("depth %{d}", d: @debug_telemetry.search_depth)}
          </span>
        </div>
      </section>

      <.panel
        id="board-list"
        title={gettext("Connected and known boards")}
        flush
      >
        <:actions>
          <div :if={@snapshots != []} id="boards-sector-controls" class="row wrap">
            <div
              id="boards-sort"
              class="seg"
              role="group"
              aria-label={gettext("Board list order")}
            >
              <button
                id="boards-sort-table"
                type="button"
                phx-click="sort_boards"
                phx-value-sort="table"
                aria-pressed={to_string(@sort_by == :table)}
              >
                {gettext("By table")}
              </button>
              <button
                id="boards-sort-arrival"
                type="button"
                phx-click="sort_boards"
                phx-value-sort="arrival"
                aria-pressed={to_string(@sort_by == :arrival)}
              >
                {gettext("Arrival order")}
              </button>
            </div>

            <form id="boards-sector-form" phx-change="sector_filter" class="row tight wrap">
              <label for="boards-from" class="sr-only">{gettext("From board")}</label>
              <input
                id="boards-from"
                type="number"
                min="1"
                max="9999"
                name="sector[from]"
                value={@board_from}
                placeholder={gettext("From")}
                class="input num-m"
              />
              <label for="boards-to" class="sr-only">{gettext("To board")}</label>
              <input
                id="boards-to"
                type="number"
                min="1"
                max="9999"
                name="sector[to]"
                value={@board_to}
                placeholder={gettext("To")}
                class="input num-m"
              />
              <label for="boards-search" class="sr-only">{gettext("Search boards")}</label>
              <input
                id="boards-search"
                type="search"
                name="sector[q]"
                value={@board_search}
                placeholder={gettext("Search board or player")}
                phx-debounce="200"
                class="input"
              />
              <.button
                :if={@board_from != nil or @board_to != nil or @board_search != ""}
                id="boards-sector-clear"
                small
                type="button"
                variant="ghost"
                phx-click="clear_sector_filter"
              >
                {gettext("Clear")}
              </.button>
            </form>

            <%= if @may_arbiter and Enum.any?(@snapshots, &(&1.board_no != nil)) do %>
              <.button
                id="bulk-pause-sending"
                small
                variant="ghost"
                phx-click="bulk_pause"
                data-confirm={gettext("Pause sending for all visible linked boards?")}
              >
                {gettext("Pause sending")}
              </.button>
              <.button
                id="bulk-resume-sending"
                small
                variant="ghost"
                phx-click="bulk_resume"
                data-confirm={gettext("Resume sending for all visible linked boards?")}
              >
                {gettext("Resume sending")}
              </.button>
            <% end %>
          </div>
        </:actions>
        <div
          :if={@snapshots == [] and @server?}
          id="boards-empty"
          class="empty empty-bridges"
        >
          <b>{gettext("No boards yet")}</b>
          <p>
            {gettext(
              "Boards reach this server through bridges: Arkab, running in a hall, reads the boards there and sends them on."
            )}
          </p>

          <ul :if={@hall_bridges != []} id="boards-empty-bridges" class="empty-bridge-list">
            <li :for={%{bridge: b, up?: up?, boards: n} <- @hall_bridges} id={"boards-bridge-#{b.id}"}>
              <b>{b.name}</b>
              <.badge :if={up?} tone="ok" icon="live">{gettext("online")}</.badge>

              <.badge :if={!up?} tone="bad" icon="offline">{gettext("offline")}</.badge>

              <span class="hint">
                {ngettext("%{count} board", "%{count} boards", n)}
              </span>
            </li>
          </ul>

          <p :if={@hall_bridges == []} id="boards-empty-no-bridges">
            {gettext("This hall has no bridge yet.")}
          </p>

          <.link
            id="boards-empty-bridges-link"
            navigate={~p"/halls/#{@hall_id}/bridges"}
            class="btn"
          >
            {if @hall_bridges == [],
              do: gettext("Add a bridge"),
              else: gettext("Open the Bridges tab")}
          </.link>

          <.link
            :if={@may_owner}
            id="boards-empty-wizard"
            navigate={~p"/setup/wizard"}
            class="btn ghost"
          >
            {gettext("Setup wizard")}
          </.link>
        </div>

        <div :if={@snapshots == [] and not @server?} id="boards-empty" class="empty">
          <b>{gettext("No boards yet")}</b>
          <p>
            {gettext(
              "Add an electronic board on a serial port below - or a simulator board, to see everything work without hardware."
            )}
          </p>
        </div>

        <p
          :if={
            Enum.any?(@snapshots, &(&1.driver == "dgt_bus" && &1.serial in [nil, ""] && &1.firmware))
          }
          id="loop-no-serial-note"
          class="note"
        >
          <span class="flag plain">{gettext("no serial")}</span>
          {gettext(
            "These boards do not say their serial number on a loop. Plug each into a port of its own once, and the box knows it by its serial number from then on."
          )}
        </p>

        <div :if={@snapshots != []} id="boards-wrap" class="table-wrap" phx-hook=".Found">
          <table id="boards-table">
            <thead>
              <tr>
                <th>{gettext("Board")}</th>

                <th>{gettext("Reads")}</th>

                <th>{gettext("State")}</th>

                <th>{gettext("Signal")}</th>

                <th>{gettext("Start position")}</th>

                <th title={
                  gettext("Physical hall table sticker — follows this table's pairing each round.")
                }>
                  {gettext("Table")}
                </th>

                <th title={
                  gettext(
                    "Pairing number this board feeds in round %{n} (normally matches its table).",
                    n: @round
                  )
                }>
                  {gettext("Board of round %{n}", n: @round)}
                </th>

                <th><span class="sr-only">{gettext("Actions")}</span></th>
              </tr>
            </thead>

            <tbody>
              <tr
                :for={
                  s <-
                    visible_snapshots(
                      @snapshots,
                      @board_from,
                      @board_to,
                      @board_search,
                      @row_order
                    )
                }
                id={"board-#{s.id}"}
                class={[
                  @lit && @lit.id == s.id && "found",
                  (@seeking == s.id or @changing == s.id) && "sought"
                ]}
              >
                <td class="b-name">
                  <div class="b-title">
                    <b>{s.name}</b>

                    <.badge :if={Tables.new?(s)} id={"new-board-#{s.id}"} tone="warn" icon="warning">
                      {gettext("New board")}
                    </.badge>

                    <span
                      :if={s.driver == "dgt_bus" && s.serial in [nil, ""] && s.firmware}
                      id={"loop-no-serial-#{s.id}"}
                      class="flag plain"
                      title={gettext("No serial number on the loop: see the note above the table.")}
                    >
                      {gettext("no serial")}
                    </span>

                    <span :if={@lit && @lit.id == s.id} id={"touched-#{s.id}"} class="flag">
                      {gettext("touched %{t}", t: touched_at(@lit.at))}
                    </span>
                  </div>

                  <div
                    :if={@debug_on? and @debug_telemetry}
                    id={"board-debug-row-#{s.id}"}
                    class="board-debug-strip mono"
                  >
                    <% proc = @debug_telemetry.procs[s.id] %>
                    <% logs = @debug_telemetry.log_counts[s.id] || 0 %>
                    <span>{s.driver}</span>
                    <span :if={s.port}>{s.port}</span>
                    <span :if={s.address}>
                      addr 0x{Integer.to_string(s.address, 16)} (#{Arkab.Dgt.Bus.number(s.address)})
                    </span>
                    <span :if={s.serial}>sn:{s.serial}</span>
                    <span :if={s.firmware}>fw:{s.firmware}</span>
                    <span>
                      polls:{s.stats[:polls_ok] || 0}/{s.stats[:polls_missed] || 0}
                    </span>
                    <span>pos:{s.stats[:positions] || 0}</span>
                    <span>log:{logs}</span>
                    <span :if={proc}>
                      {proc.pid} · {proc.memory_kb} KB · q:{proc.queue_len}
                    </span>
                    <span :if={!proc}>{gettext("stopped")}</span>
                    <.link
                      :if={@may_arbiter}
                      id={"board-debug-open-#{s.id}"}
                      navigate={~p"/debug/#{s.id}"}
                    >{gettext("What it says")}</.link>
                  </div>

                  <div
                    :for={o <- Enum.filter(@hall.seating.outside, &(&1.board.id == s.id))}
                    id={"board-outside-#{s.id}"}
                    class="callout warn"
                  >
                    <AlnaslWeb.SeatingComponents.outside_line entry={o} scope="row-" />
                  </div>

                  <.livechess
                    :if={s[:livechess]}
                    board={s}
                    lc={s.livechess}
                    may_arbiter={@may_arbiter}
                  />

                  <%!-- What only the one setting it up needs: how it is
                  connected, what it says it is, its counters, and the
                  things done to it rarely. Closed, the row is one line. --%>
                  <details
                    id={"board-details-#{s.id}"}
                    class="b-more"
                    phx-mounted={JS.ignore_attributes("open")}
                  >
                    <summary class="note">{gettext("Details")}</summary>

                    <div class="note">
                      {Words.driver(s.driver)}
                      <span :if={s.driver != "simulator" && s.port}> · {s.port}</span>
                      <span :if={s.driver == "dgt_bus" && s.address} id={"loop-number-#{s.id}"}>
                        · {gettext("answers as %{a}", a: Arkab.Dgt.Bus.number(s.address))}
                      </span>
                    </div>

                    <div :if={s.serial || s.firmware} id={"identity-#{s.id}"} class="note">
                      <span :if={s.serial}>{gettext("serial %{s}", s: s.serial)}</span>
                      <span :if={s.firmware}> · {gettext("firmware %{v}", v: s.firmware)}</span>
                    </div>

                    <div id={"board-counters-#{s.id}"} class="note">
                      <span :if={
                        match?(%{polls_ok: _}, s.stats) and s.driver != "dgt_serial" and
                          (s.stats.polls_ok || 0) + (s.stats.polls_missed || 0) > 0
                      }>
                        {gettext("%{ok} answered, %{missed} missed",
                          ok: s.stats.polls_ok,
                          missed: s.stats.polls_missed
                        )} ·
                      </span>
                      {gettext("%{n} readings", n: s.stats.positions)} · {gettext("last seen %{t}",
                        t: Words.time(s.last_seen)
                      )}
                      <span :if={s.info[:clock]}> · {gettext("clock")}</span>
                    </div>

                    <form
                      :if={@may_arbiter}
                      id={"rename-form-#{s.id}"}
                      phx-submit="rename"
                      class="row"
                    >
                      <input type="hidden" name="board_id" value={s.id} />
                      <label class="sr-only" for={"rename-name-#{s.id}"}>{gettext(
                        "New name of %{name}",
                        name: s.name
                      )}</label>
                      <input
                        id={"rename-name-#{s.id}"}
                        type="text"
                        name="name"
                        value={s.name}
                        maxlength="60"
                        required
                        class="input"
                      />
                      <.button id={"rename-submit-#{s.id}"} small type="submit">{gettext("Rename")}</.button>
                    </form>

                    <div :if={@may_arbiter} class="row">
                      <.button
                        id={"delete-#{s.id}"}
                        small
                        variant="danger"
                        phx-click="delete"
                        phx-value-id={s.id}
                        data-confirm={remove_question(s)}
                      >
                        {gettext("Remove")}
                      </.button>
                    </div>
                  </details>
                </td>

                <td class="b-reads">
                  <div class="mini">
                    <.board position={s.raw} label={gettext("What %{name} reads", name: s.name)} />
                  </div>
                  <span :if={s.flipped} class="flag plain">{gettext("turned round")}</span>
                </td>

                <td class="b-state" data-label={gettext("State")}>
                  <.state
                    id={"board-state-#{s.id}"}
                    state={if s.running?, do: s.status, else: :no_signal}
                  />
                  <div :if={!s.running?} class="note">{gettext("Disconnected here")}</div>

                  <div :if={s[:board_clock]} id={"board-clock-#{s.id}"} class="b-clock">
                    <.clock
                      id={"board-clock-#{s.id}-white"}
                      ms={s.board_clock.white_ms}
                      running={s.board_clock.running == :white}
                    />
                    <.clock
                      id={"board-clock-#{s.id}-black"}
                      ms={s.board_clock.black_ms}
                      running={s.board_clock.running == :black}
                    />
                  </div>

                  <div
                    :if={s.running? && s.connected? && !s[:board_clock]}
                    id={"board-no-clock-#{s.id}"}
                    class="note"
                  >
                    {gettext("No clock heard")}
                  </div>

                  <div :if={s.info[:error] && !s.connected?} class="note">
                    {gettext("Cannot open the port")}
                  </div>

                  <div
                    :if={s.driver == "dgt_bus" && s.running? && !s.connected? && !s.info[:error]}
                    id={"loop-absent-#{s.id}"}
                    class="note"
                  >
                    {gettext(
                      "Does not answer on the loop: taken off it, switched off, or the cable before it is out. It is back by itself when it answers."
                    )}
                  </div>

                  <div :if={s.info[:loop] && !s.connected?} id={"is-a-loop-#{s.id}"} class="stack">
                    <.badge tone="warn" icon="warning">
                      {ngettext(
                        "More than one board answers on this port: it is a loop.",
                        "More than one board answers on this port (%{count}): it is a loop.",
                        length(s.info[:loop])
                      )}
                    </.badge>

                    <div class="note">
                      {gettext(
                        "It is being read as a loop: a row for each board appears in a moment. If none does, try it by hand."
                      )}
                    </div>

                    <.button
                      :if={@may_arbiter}
                      id={"read-as-loop-#{s.id}"}
                      phx-click="read_as_loop"
                      phx-value-id={s.id}
                      phx-disable-with={gettext("Asking the port...")}
                    >{gettext("Read it as a loop")}</.button>
                  </div>
                </td>

                <td class="b-signal" data-label={gettext("Signal")}>
                  <%= case signal(s.stats, s.driver) do %>
                    <% {:drops, 0} -> %>
                      <span class="note">{gettext("never dropped")}</span>
                    <% {:drops, n} -> %>
                      <span class={["note", n >= 3 && "flag"]}>
                        {ngettext("dropped %{count} time", "dropped %{count} times", n)}
                      </span>
                    <% {percent, tone} -> %>
                      <span class={["meter", tone]}><i style={"width:#{percent}%"}></i></span>{percent}%
                    <% nil -> %>
                      <span class="note">{gettext("%{n} readings", n: s.stats.positions)}</span>
                  <% end %>

                  <span :if={s.info[:clock_battery_low]} class="flag">{gettext("clock battery low")}</span>
                </td>

                <td class="b-start" data-label={gettext("Start position")}>
                  <%= cond do %>
                    <% s.raw == nil -> %>
                      <span class="note">-</span>
                    <% s.plies != [] -> %>
                      <span class="note">{gettext("game under way")}</span>
                      <span
                        :if={Enum.any?(s.plies, &(:guessed in &1.flags))}
                        id={"guessed-#{s.id}"}
                        class="flag guess"
                      >
                        {Words.marks(:guessed, Enum.count(s.plies, &(:guessed in &1.flags)))}
                      </span>

                      <span
                        :if={Enum.any?(s.plies, &(:recovered in &1.flags))}
                        id={"reconstructed-#{s.id}"}
                        class="flag rec"
                      >
                        {Words.marks(:recovered, Enum.count(s.plies, &(:recovered in &1.flags)))}
                      </span>

                      <.badge
                        :for={piece <- s[:unseen] || []}
                        id={"unseen-#{s.id}"}
                        tone="warn"
                        icon="warning"
                      >
                        {Words.unseen(piece)}
                      </.badge>

                      <.badge
                        :for={piece <- s[:missing] || []}
                        id={"missing-#{s.id}-#{piece.square}"}
                        tone={if piece.ack, do: nil, else: "warn"}
                        icon="warning"
                      >
                        {Words.missing(piece)}
                      </.badge>
                    <% s.problems == [] -> %>
                      <.badge id={"start-ok-#{s.id}"} tone="ok" icon="ok">{gettext("Right")}</.badge>

                      <div :if={s[:clock_check] == :ok} id={"start-clock-ok-#{s.id}"} class="note">
                        {gettext("pieces and clock")}
                      </div>
                    <% true -> %>
                      <.badge id={"start-wrong-#{s.id}"} tone="warn" icon="warning">
                        {gettext("%{n} wrong", n: length(s.problems))}
                      </.badge>

                      <%!-- The first problem in sight, the rest folded: a
                            board mid-game has sixteen, and four lines of
                            them made every row of a ten-board hall a
                            screen tall. --%>
                      <ul class="note mt-1 tight-list">
                        <li>{Words.problem(hd(s.problems))}</li>
                      </ul>
                      <details
                        :if={length(s.problems) > 1}
                        id={"start-more-#{s.id}"}
                        class="b-more note"
                        phx-mounted={JS.ignore_attributes("open")}
                      >
                        <summary>
                          {gettext("...and %{n} more", n: length(s.problems) - 1)}
                        </summary>
                        <ul class="tight-list">
                          <li :for={p <- tl(s.problems)}>{Words.problem(p)}</li>
                        </ul>
                      </details>
                  <% end %>
                </td>

                <td class="b-table">
                  <form
                    :if={@may_arbiter}
                    id={"table-form-#{s.id}"}
                    phx-change="table"
                    phx-submit="table"
                  >
                    <input type="hidden" name="board_id" value={s.id} />
                    <label class="sr-only" for={"table-#{s.id}"}>{gettext("Table number of %{name}",
                      name: s.name
                    )}</label>
                    <input
                      id={"table-#{s.id}"}
                      type="number"
                      inputmode="numeric"
                      min="1"
                      max="9999"
                      name="table_no"
                      value={s.table_no}
                      placeholder={gettext("no.")}
                      class="input table-no"
                      phx-debounce="blur"
                    />
                  </form>
                  <span :if={not @may_arbiter} id={"table-text-#{s.id}"}>{s.table_no}</span>
                  <form
                    :if={@may_arbiter and length(@tournaments) > 1}
                    id={"tournament-form-#{s.id}"}
                    phx-change="tournament"
                  >
                    <input type="hidden" name="board_id" value={s.id} />
                    <label class="sr-only" for={"tournament-#{s.id}"}>{gettext(
                      "Tournament of %{name}",
                      name: s.name
                    )}</label>
                    <.steady_select
                      id={"tournament-#{s.id}"}
                      name="tournament_id"
                      class="input fit narrow"
                      value={s[:tournament_id]}
                      options={
                        for t <- row_options(@tournaments, @by_id, s[:tournament_id]),
                            do: {t.id, @names[t.id]}
                      }
                    />
                  </form>
                </td>

                <td
                  :if={s[:tournament_id] != @tid}
                  id={"elsewhere-#{s.id}"}
                  class="b-link"
                  data-label={gettext("Board of round %{n}", n: @round)}
                >
                  <span class="note">
                    <%= if s.board_no && s.round do %>
                      {gettext("%{name}: round %{r}, board %{n}",
                        name: @names[s[:tournament_id]] || "?",
                        r: s.round,
                        n: s.board_no
                      )}
                    <% else %>
                      {gettext("%{name}: not linked", name: @names[s[:tournament_id]] || "?")}
                    <% end %>
                  </span>
                </td>

                <td
                  :if={s[:tournament_id] == @tid}
                  class="b-link"
                  data-label={gettext("Board of round %{n}", n: @round)}
                >
                  <form :if={@may_arbiter} id={"link-form-#{s.id}"} phx-change="link">
                    <input type="hidden" name="board_id" value={s.id} />
                    <label class="sr-only" for={"link-#{s.id}"}>{gettext("Board number for %{name}",
                      name: s.name
                    )}</label>
                    <.steady_select
                      id={"link-#{s.id}"}
                      name="board_no"
                      class="input fit"
                      value={if(s.round == @round, do: s.board_no)}
                      options={link_options(@numbers, s, @round)}
                    />
                  </form>

                  <span
                    :if={not @may_arbiter and s.round == @round and s.board_no}
                    id={"link-text-#{s.id}"}
                  >
                    {gettext("board %{n}", n: s.board_no)}
                  </span>

                  <div :if={s.round == @round and is_map_key(@remaps, s.id)} class="note">
                    <span id={"remapped-#{s.id}"} class="flag plain">
                      {gettext("table %{t} plays board %{b}", t: s.table_no, b: s.board_no)}
                    </span>

                    <.button
                      :if={@may_arbiter}
                      id={"back-to-table-#{s.id}"}
                      small
                      variant="ghost"
                      phx-click="back_to_table"
                      phx-value-id={s.id}
                    >
                      {gettext("Back to board %{n}", n: @remaps[s.id] || s.table_no)}
                    </.button>
                  </div>

                  <div :if={s.board_no && s.round != @round} class="note">
                    {gettext("linked to round %{r}, board %{n}", r: s.round, n: s.board_no)}
                  </div>
                </td>

                <td class="act">
                  <.button
                    :if={s.board_no && s.round}
                    id={"open-#{s.id}"}
                    small
                    navigate={Scope.game_path(s[:tournament_id], s.round, s.board_no)}
                  >{gettext("Open")}</.button>
                  <.button
                    :if={(@debug_on? and s.board_no) && s.round}
                    id={"debug-open-#{s.id}"}
                    small
                    variant="ghost"
                    navigate={Scope.game_path(s[:tournament_id], s.round, s.board_no) <> "?tab=debug"}
                  >{gettext("Debug")}</.button>
                  <.button id={"show-me-#{s.id}"} small phx-click="show_me" phx-value-id={s.id}>
                    {gettext("Show me")}
                  </.button>

                  <.button
                    :if={@may_arbiter}
                    id={"toggle-#{s.id}"}
                    small
                    phx-click="toggle"
                    phx-value-id={s.id}
                  >
                    {if s.running?, do: gettext("Disconnect"), else: gettext("Connect")}
                  </.button>

                  <.button
                    :if={@may_arbiter}
                    id={"flip-#{s.id}"}
                    small
                    icon="flip"
                    phx-click="flip"
                    phx-value-id={s.id}
                    aria-label={gettext("Turn %{name} round", name: s.name)}
                    title={gettext("Turn the board round")}
                  >
                    <span class="sr-only">{gettext("Turn round")}</span>
                  </.button>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </.panel>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".Found">
        // Brings the board that was just touched into view.
        export default {
          mounted() {
            this.handleEvent("boards:found", ({id}) => {
              const row = document.getElementById(id)
              if (row) row.scrollIntoView({block: "center", behavior: "smooth"})
            })
          }
        }
      </script>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".SteadySelect">
        // A select the page never patches (see steady_select/1). What the
        // server says is in data-value and data-options; it is put into the
        // select only while nobody has it open, or once the choice made in
        // it has been answered.
        export default {
          mounted() {
            this.select = this.el.querySelector("select")
            this.sent = null
            this.select.addEventListener("change", () => {
              this.sent = this.select.value
              this.sentAt = Date.now()
            })
            this.select.addEventListener("blur", () => this.sync())
          },
          updated() {
            const open = document.activeElement === this.select
            if (open && this.sent === null) return
            // The answer to the choice, not a refresh that crossed it.
            if (this.sent !== null && this.el.dataset.value !== this.sent &&
                Date.now() - this.sentAt < 1500) return
            this.sent = null
            this.sync()
          },
          sync() {
            const s = this.select
            const options = JSON.parse(this.el.dataset.options || "[]")
            const same = s.options.length === options.length &&
              options.every(([v, l], i) => s.options[i].value === v && s.options[i].text === l)
            if (!same) s.replaceChildren(...options.map(([v, l]) => new Option(l, v)))
            const want = this.el.dataset.value || ""
            if (s.value !== want) s.value = want
          }
        }
      </script>

      <div class="cols">
        <.panel :if={@may_arbiter} id="add-board" title={gettext("Add a board")}>
          <.form
            :if={not @server?}
            for={@add_form}
            id="add-board-form"
            phx-change="change_add"
            phx-submit="add"
            class="stack"
          >
            <div class="form-grid">
              <.input
                field={@add_form[:driver]}
                id="add-driver"
                type="select"
                label={gettext("Kind")}
                options={
                  if(@simple? and @add_form[:driver].value != "simulator",
                    do: [],
                    else: [{gettext("Simulator (no hardware)"), "simulator"}]
                  ) ++
                    [
                      {gettext("Electronic board, or several on a loop (serial port)"), "dgt_serial"},
                      {gettext("On a bridge (Arkab)"), "bridge"}
                    ]
                }
              />
              <%= if @add_form[:driver].value != "bridge" do %>
                <.input
                  field={@add_form[:name]}
                  id="add-name"
                  label={gettext("Name")}
                  placeholder={gettext("optional")}
                />
                <%= if @add_form[:driver].value == "simulator" do %>
                  <.input
                    field={@add_form[:game]}
                    id="add-game"
                    type="number"
                    min="1"
                    max={@found.games}
                    label={gettext("Game to play (1-%{n})", n: @found.games)}
                  />
                  <.input
                    field={@add_form[:speed]}
                    id="add-speed"
                    type="number"
                    min="1"
                    max="2000"
                    label={gettext("Times faster than life")}
                  />
                  <.input
                    field={@add_form[:faults]}
                    id="add-faults"
                    type="select"
                    label={gettext("Hands")}
                    options={[
                      {gettext("Perfect"), "none"},
                      {gettext("Ordinary (lifts, slides, a takeback)"), "mild"},
                      {gettext("Rough (knocks, swaps, missed moves)"), "rough"},
                      {gettext("Bullet (a move a second, slammed and knocked-over pieces)"), "bullet"}
                    ]}
                  />
                <% else %>
                  <.input
                    field={@add_form[:port]}
                    id="add-port"
                    type="select"
                    label={gettext("Serial port")}
                    prompt={gettext("choose...")}
                    options={
                      for p <- @found.ports,
                          do:
                            {if(p.description != "",
                               do: "#{p.port} - #{p.description}",
                               else: p.port
                             ), p.port}
                    }
                  />
                <% end %>
              <% end %>
            </div>

            <p
              :if={@add_form[:driver].value not in ["simulator", "bridge"]}
              id="add-loop-note"
              class="note"
            >
              {gettext(
                "One board or a loop of them: the box asks the port who is on it, which takes a few seconds, and gives every board that answers a row of its own."
              )}
            </p>

            <p
              :if={@add_form[:driver].value not in ["simulator", "bridge"]}
              id="add-known-note"
              class="note"
            >
              {gettext(
                "A board the box already knows is recognised by its own serial number, wherever it is plugged in now - another port, hub, adapter or bridge of this hall: its old row comes back, with its table number and its game."
              )}
            </p>

            <div :if={@add_form[:driver].value != "bridge"} class="row">
              <.button
                id="add-board-submit"
                variant="primary"
                type="submit"
                phx-disable-with={gettext("Asking the port...")}
              >{gettext("Add and connect")}</.button>
            </div>
          </.form>

          <.bridge_panel
            :if={@server? or @add_form[:driver].value == "bridge"}
            bridges={@bridges}
            message={@bridge_message}
            owner?={@may_owner}
            hall_id={@bridge_hall_id}
          />
        </.panel>

        <.panel :if={not @server?} id="ports" title={gettext("Serial ports on this machine")}>
          <:actions>
            <.button id="rescan" small phx-click="rescan">{gettext("Look again")}</.button>
          </:actions>

          <p :if={!@found.serial?} id="no-serial" class="note">
            {gettext(
              "The serial port library is not built into this copy of Alnasl, so real boards cannot be opened here. Simulator boards work. The installed versions have it; a copy built from the source code on Windows has it when asked for (README, \"Serial ports\")."
            )}
          </p>

          <p :if={@found.serial? and @found.ports == []} class="note">
            {gettext("No serial port found. Plug in the board or its adapter and look again.")}
          </p>

          <div :if={@found.ports != []} class="table-wrap">
            <table id="ports-table">
              <thead>
                <tr>
                  <th>{gettext("Port")}</th>

                  <th>{gettext("What it says it is")}</th>

                  <th>{gettext("Used by")}</th>
                </tr>
              </thead>

              <tbody>
                <tr :for={p <- @found.ports}>
                  <td class="mono">{p.port}</td>

                  <td>{p.description}</td>

                  <td>{p.used_by || "-"}</td>
                </tr>
              </tbody>
            </table>
          </div>
        </.panel>
      </div>
    </Layouts.app>
    """
  end
end
