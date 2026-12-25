defmodule AlnaslWeb.GameLive do
  @moduledoc """
  One board of the round, large: the position, the moves, the clocks - and,
  when the board and the game have parted ways, what the board reads beside
  what the box is sure of, and the tools to bring them together again.

  Every tool here is a statement by the arbiter and is logged as one.

  ## The page

  The board and its clocks stand on the left. Beside them, first, whatever
  needs somebody (`#board-needs`), each with its button; then the moves, the
  repair tools and the game as three tabs, one at a time (`@tab`; all of it
  stays in the page); and at the foot the result, which asks before it is
  taken. The header says what state the board is in, and leads to the next
  board that needs somebody (`Alnasl.Attention`).

  ## Looking back

  The board follows the game. Left and Right (and the buttons under the
  board, and a click on a move) step through it; `@at` is then the number
  of plies shown, and moves that arrive meanwhile are added to the list
  without moving the board. End, the "Live" button, or stepping forward
  onto the last move goes back to following (`@at == nil`).

  ## Guessed moves

  Moves the box took from several that fit are marked, and a tap on one -
  or "Check them" in the notice above the tools - asks which line it was,
  a move at a time (`AlnaslWeb.Choice`). `@choice` is that conversation:
  the ply it started from, the alternatives, the answers so far.
  """

  use AlnaslWeb, :live_view

  alias Alnasl.{Attention, BoardLog, Boards, Chess, Games, Halls, Log, Outbox, Position}
  alias Alnasl.{ResultsSite, Settings, Tables, Tournaments, Tracker}

  alias AlnaslWeb.{
    AttentionComponents,
    BoardDebugComponents,
    BoardLogWords,
    Choice,
    Scope,
    Tap,
    Words
  }

  # How often "the next board needing you" is looked up again: this page
  # listens to its own board only.
  @next_ms 5_000
  @tabs ~w(moves fix game board debug)

  @impl true
  def mount(%{"round" => round, "board" => board} = params, _session, socket) do
    # A tournament of a hall not the account's is not there, as far as it knows.
    with {round, ""} <- Integer.parse(round),
         {board, ""} <- Integer.parse(board),
         %{} = tournament <- Scope.tournament(params, socket.assigns.current_scope) do
      if connected?(socket) do
        Process.send_after(self(), :next_needing, @next_ms)
      end

      socket =
        socket
        |> assign(round: round, no: board, refresh_due?: false, notice: nil, compare: nil)
        |> assign(tid: tournament.id, tournament: tournament, subscribed_board: nil)
        |> assign(
          at: nil,
          choice: nil,
          tab: "moves",
          show_read?: false,
          ended: nil,
          relink_request: nil
        )
        |> assign(
          debug_on?: debug_on?(socket),
          debug_board: nil,
          debug_cat: :all,
          debug_level: :all,
          debug_search: "",
          debug_expand_tech: false,
          debug_proc: nil,
          debug_outbox: [],
          debug_tracker: Tracker.defaults(),
          debug_log_count: 0,
          debug_json: "{}",
          debug_timeline_mode: :auto,
          debug_event_id: nil,
          debug_event_ids: [],
          debug_selected_event: nil
        )
        |> stream(:debug_log, [])
        |> assign(page_title: gettext("Board %{n}", n: board))
        |> assign(forms())
        |> load()

      tab = initial_tab(params["tab"], socket.assigns)
      {:ok, assign(socket, tab: tab)}
    else
      _bad -> {:ok, push_navigate(socket, to: ~p"/")}
    end
  end

  defp initial_tab("debug", %{debug_on?: true, board: %{} = _board}), do: "debug"
  defp initial_tab("board", %{board: %{} = _board}), do: "board"
  defp initial_tab(tab, _assigns) when tab in ~w(moves fix game), do: tab
  defp initial_tab(_other, _assigns), do: "moves"

  defp blank(text) do
    case String.trim(text || "") do
      "" -> nil
      name -> name
    end
  end

  defp forms do
    %{
      moves_form: to_form(%{"moves" => ""}, as: :typed),
      edit_form: to_form(%{"ply" => "", "san" => ""}, as: :edit),
      fen_form: to_form(%{"fen" => ""}, as: :position),
      # The board the moves are played on: which form its taps fill, and
      # the piece picked up so far.
      play_on: :append,
      tap: Tap.new()
    }
  end

  defp load(socket), do: socket |> load_board() |> assign_next()

  defp load_board(socket) do
    %{tid: tid, round: round, no: no} = socket.assigns

    boards = Boards.list()

    board =
      Enum.find(
        boards,
        &(&1.tournament_id == tid and &1.round == round and &1.board_no == no)
      )

    game = Games.current(tid, round, no)
    pairing = Tournaments.board(tid, round, no) || %{}

    snap =
      cond do
        board -> Boards.page_snapshot(board)
        game -> offline(game)
        true -> nil
      end

    view =
      if snap do
        played = {snap[:start_fen], Enum.map(snap.plies, & &1.san)}
        {line, fens} = line(played, socket.assigns[:view])
        certain = snap[:certain] || fen_text(snap[:fen])
        raw = snap[:raw]
        diff = if raw && certain && raw != certain, do: diff(raw, certain), else: []

        %{
          snap: snap,
          certain: certain,
          raw: raw,
          diff: diff,
          apart?:
            diff != [] and
              snap.status in [:out_of_sync, :settling, :waiting_start, :wrong_start, :no_signal],
          white: snap[:white] || pairing[:white],
          black: snap[:black] || pairing[:black],
          rows: rows(snap.plies, snap[:start_fen]),
          played: played,
          line: line,
          fens: fens
        }
      end

    # A game that got shorter than the ply being looked at: back to live.
    at = socket.assigns.at
    at = if at && view && at < length(view.snap.plies), do: at

    # The game shown is the one being played; a new one begun on the board
    # is another game, and whatever was being asked about the old is void.
    fresh? = socket.assigns[:game] != nil and game != nil and socket.assigns.game.id != game.id

    hall_id = Alnasl.Accounts.Scope.hall_id(socket.assigns.current_scope) || Halls.own_id()

    spare_boards =
      if board do
        boards
        |> Enum.filter(&(&1.id != board.id and Halls.of(&1) == hall_id))
        |> Enum.sort_by(&{&1.board_no != nil, &1.table_no != nil, &1.id})
      else
        []
      end

    socket
    |> assign(
      board: board,
      spare_boards: spare_boards,
      game: game,
      view: view,
      refresh_due?: false,
      pairing: pairing
    )
    |> follow_board(board)
    |> assign(
      new_kind: game && Games.next_kind(game),
      paired?: pairing != %{},
      site_url: ResultsSite.board_url(socket.assigns.tournament, round, no),
      site_why: ResultsSite.why_not(socket.assigns.tournament)
    )
    |> assign(at: if(fresh?, do: nil, else: at), history: Games.history(tid, round, no))
    |> assign_touches(game)
    |> assign(
      names_form:
        to_form(
          %{
            "white" => (game && game.white) || pairing[:white] || "",
            "black" => (game && game.black) || pairing[:black] || ""
          },
          as: :names
        ),
      board_rename_form: to_form(%{"name" => (board && board.name) || ""}, as: :board_rename),
      board_table_form:
        to_form(
          %{"table_no" => (board && board.table_no && to_string(board.table_no)) || ""},
          as: :board_table
        ),
      board_link_form:
        to_form(
          %{"board_no" => (board && board.board_no && to_string(board.board_no)) || ""},
          as: :board_link
        )
    )
    |> then(&if(fresh?, do: assign(&1, choice: nil), else: &1))
    |> follow_debug()
    |> assign_debug_telemetry()
  end

  # The position after each ply, the start included, as what the board
  # component draws: `[{position_text, last_move_squares}]` - and beside it
  # the same positions as FEN, which a move tapped on the board is played
  # in. Both empty when the moves do not replay (they always should).
  #
  # The page is loaded again every second a clock runs, and playing a whole
  # game through is by far the most work in it: only when the moves are
  # other ones than those of the view it has (`played`).
  defp line(played, %{played: played, line: line, fens: fens}), do: {line, fens}

  defp line({start_fen, sans}, _view) do
    start = start_fen || Chess.start_fen()

    case Chess.replay(start, sans) do
      {:ok, replayed} ->
        {line, _fen} =
          Enum.map_reduce(replayed, start, fn ply, before ->
            {{fen_text(ply.fen), Chess.last_squares(before, ply.san)}, ply.fen}
          end)

        {[{fen_text(start), nil} | line], [start | Enum.map(replayed, & &1.fen)]}

      _error ->
        {[], []}
    end
  end

  defp offline(game) do
    {fen, last} = Games.position(game)

    %{
      status: if(game.status == "finished", do: :finished, else: :unlinked),
      detail: nil,
      plies: Enum.map(Games.plies(game), &Map.take(&1, [:san, :flags, :read])),
      fen: fen,
      last_move: last,
      start_fen: game.start_fen || Chess.start_fen(),
      candidates: [],
      unseen: [],
      missing: Games.missing(game),
      clock: nil,
      white: game.white,
      black: game.black,
      result: game.result,
      suggestion: game.suggestion,
      paused: game.paused,
      game_status: game.status,
      official: game.official,
      problems: [],
      running?: false,
      linked?: false,
      warning: nil,
      player: nil
    }
  end

  defp fen_text(nil), do: nil

  defp fen_text(fen) do
    case Position.from_fen(fen) do
      nil -> nil
      board -> Position.to_text(board)
    end
  end

  defp diff(a, b) do
    for {{x, y}, i} <- Enum.with_index(Enum.zip(String.to_charlist(a), String.to_charlist(b))),
        x != y,
        do: i
  end

  # The move list as rows of a move number, White's ply and Black's ply.
  defp rows(plies, start_fen) do
    {number, black_first?} =
      case start_fen && Chess.parse_fen(start_fen) do
        {:ok, pos} -> {pos.fullmove, pos.turn == :b}
        _standard -> {1, false}
      end

    indexed = Enum.with_index(plies, 1)
    indexed = if black_first?, do: [nil | indexed], else: indexed

    indexed
    |> Enum.chunk_every(2, 2, [nil])
    |> Enum.with_index(number)
    |> Enum.map(fn {[white, black], n} -> {n, white, black} end)
  end

  # Ply `ply` (1-based) as a reader names it: "46. Kf2", "46... Kh5".
  defp move_name(view, ply) do
    {first, black_first?} =
      case Chess.parse_fen(view.snap[:start_fen] || Chess.start_fen()) do
        {:ok, pos} -> {pos.fullmove, pos.turn == :b}
        _standard -> {1, false}
      end

    index = ply - 1 + if(black_first?, do: 1, else: 0)
    number = first + div(index, 2)
    san = view.snap.plies |> Enum.at(ply - 1) |> Map.get(:san)
    if rem(index, 2) == 0, do: "#{number}. #{san}", else: "#{number}... #{san}"
  end

  defp end_question(view, at) do
    ngettext(
      "The game ends after %{move}: the move after it is taken off, and the game is sent again to the results site and the pairing program. It can be put back until the game changes. Go on?",
      "The game ends after %{move}: the %{count} moves after it are taken off, and the game is sent again to the results site and the pairing program. They can be put back until the game changes. Go on?",
      length(view.snap.plies) - at,
      move: move_name(view, at)
    )
  end

  # --- events ------------------------------------------------------------------

  @impl true
  def handle_event("toggle_debug", _params, socket) do
    if socket.assigns.may_arbiter do
      next = not BoardLog.enabled?()
      Settings.put("board_debug_log", next)

      tab =
        cond do
          next and socket.assigns.board != nil -> "debug"
          not next and socket.assigns.tab == "debug" -> "moves"
          true -> socket.assigns.tab
        end

      {:noreply,
       socket
       |> assign(debug_on?: next, tab: tab)
       |> follow_debug()
       |> assign_debug_telemetry()}
    else
      {:noreply, socket}
    end
  end

  def handle_event("debug_filter", %{"cat" => cat}, socket) do
    case Enum.find(debug_cats(), &(Atom.to_string(&1) == cat)) do
      nil -> {:noreply, socket}
      cat -> {:noreply, socket |> assign(debug_cat: cat) |> debug_stream()}
    end
  end

  def handle_event("debug_level", %{"level" => lvl}, socket) do
    case Enum.find(BoardDebugComponents.levels(), &(Atom.to_string(&1) == lvl)) do
      nil -> {:noreply, socket}
      lvl -> {:noreply, socket |> assign(debug_level: lvl) |> debug_stream()}
    end
  end

  def handle_event("debug_search", %{"q" => q}, socket) do
    {:noreply, socket |> assign(debug_search: String.trim(q || "")) |> debug_stream()}
  end

  def handle_event("debug_expand_tech", _params, socket) do
    {:noreply,
     socket
     |> assign(debug_expand_tech: not socket.assigns.debug_expand_tech)
     |> debug_stream()}
  end

  def handle_event("debug_clear", _params, socket) do
    if socket.assigns.may_arbiter and socket.assigns.board do
      BoardLog.clear(socket.assigns.board.id)

      {:noreply,
       socket
       |> assign(debug_event_id: nil, debug_selected_event: nil, debug_event_ids: [])
       |> put_flash(:info, gettext("Board debug log buffer cleared."))
       |> debug_stream()
       |> assign_debug_telemetry()}
    else
      {:noreply, socket}
    end
  end

  def handle_event("debug_timeline_mode", %{"mode" => mode}, socket) do
    next =
      case mode do
        "events" -> :events
        "plies" -> :plies
        _other -> :auto
      end

    socket =
      if next == :plies do
        assign(socket, debug_timeline_mode: next, debug_event_id: nil, debug_selected_event: nil)
      else
        assign(socket, debug_timeline_mode: next)
      end

    {:noreply, socket}
  end

  def handle_event("debug_pick_event", %{"id" => id_str}, socket) do
    with %{board: %{id: board_id}} <- socket.assigns,
         {id, ""} <- Integer.parse(to_string(id_str)),
         %{} = entry <- BoardLog.get(board_id, id) do
      {:noreply,
       assign(socket,
         debug_timeline_mode: :events,
         debug_event_id: id,
         debug_selected_event: entry
       )}
    else
      _other -> {:noreply, socket}
    end
  end

  def handle_event("debug_scrub", %{"pos" => pos_str}, socket) do
    case Integer.parse(to_string(pos_str)) do
      {pos, ""} -> {:noreply, scrub_debug_to(socket, pos)}
      _bad -> {:noreply, socket}
    end
  end

  def handle_event("debug_step", %{"dir" => "live"}, socket) do
    {:noreply, assign(socket, debug_event_id: nil, debug_selected_event: nil, at: nil)}
  end

  def handle_event("debug_step", %{"dir" => dir}, socket) when dir in ~w(first prev next) do
    mode = effective_debug_mode(socket.assigns)

    case mode do
      :events ->
        ids = socket.assigns.debug_event_ids
        total = length(ids)

        if total == 0 do
          {:noreply, socket}
        else
          cur =
            case socket.assigns.debug_event_id do
              nil -> total
              id -> (Enum.find_index(ids, &(&1 == id)) || total - 1) + 1
            end

          target =
            case dir do
              "first" -> 1
              "prev" -> max(1, cur - 1)
              "next" -> min(total, cur + 1)
            end

          {:noreply, scrub_debug_events(socket, ids, target, dir == "next")}
        end

      :plies ->
        total = if socket.assigns.view, do: length(socket.assigns.view.snap.plies), else: 0
        cur = socket.assigns.at || total

        target =
          case dir do
            "first" -> 0
            "prev" -> max(0, cur - 1)
            "next" -> min(total, cur + 1)
          end

        {:noreply,
         assign(socket,
           at: if(target < total, do: target),
           debug_event_id: nil,
           debug_selected_event: nil
         )}
    end
  end

  def handle_event("board_toggle", _params, socket) do
    with_board(socket, fn board ->
      if board.enabled do
        Boards.disconnect(board)
        {:info, gettext("Board disconnected.")}
      else
        Boards.connect(board)
        {:info, gettext("Board connected.")}
      end
    end)
  end

  def handle_event("board_rename", %{"board_rename" => %{"name" => name}}, socket) do
    with_board(socket, fn board ->
      name = String.trim(name)

      cond do
        name == "" or String.length(name) > 60 ->
          {:error, gettext("A board's name is one to 60 characters.")}

        name == board.name ->
          :ok

        true ->
          {:ok, _board} = Boards.update(board, %{name: name})
          {:info, gettext("\"%{old}\" is now \"%{new}\".", old: board.name, new: name)}
      end
    end)
  end

  def handle_event("board_set_table", %{"board_table" => %{"table_no" => value}}, socket) do
    with_board(socket, fn board ->
      case String.trim(value || "") do
        "" ->
          if board.table_no, do: Tables.set_table(board, nil)
          {:info, gettext("Table number cleared.")}

        text ->
          case Integer.parse(text) do
            {number, ""} when number > 0 and number < 10_000 ->
              Tables.set_table(board, number)
              {:info, gettext("Table number set to %{n}.", n: number)}

            _bad ->
              {:error, gettext("A table number is a number from 1 to 9999.")}
          end
      end
    end)
  end

  # Taking the number from a board that plays it is asked first, as the
  # Boards page does: that board would record nothing from then on.
  def handle_event("board_relink", %{"board_link" => %{"board_no" => value}}, socket) do
    case socket.assigns.board do
      nil ->
        {:noreply, socket}

      board ->
        case Integer.parse(String.trim(value || "")) do
          {number, ""} when number > 0 and number < 10_000 ->
            round = socket.assigns.round

            case Boards.occupant(board, board.tournament_id, round, number) do
              nil ->
                relink(socket, board, round, number)

              other ->
                {:noreply,
                 assign(socket,
                   relink_request: %{
                     board_id: board.id,
                     to: board.name,
                     from: other.name,
                     round: round,
                     board_no: number
                   }
                 )}
            end

          _bad ->
            {:noreply, put_flash(socket, :error, gettext("Give a board number from 1 to 9999."))}
        end
    end
  end

  def handle_event("relink_confirm", _params, %{assigns: %{relink_request: %{} = req}} = socket) do
    socket = assign(socket, relink_request: nil)

    case socket.assigns.board do
      %{id: id} = board when id == req.board_id -> relink(socket, board, req.round, req.board_no)
      _another -> {:noreply, load(socket)}
    end
  end

  def handle_event("relink_confirm", _params, socket), do: {:noreply, socket}

  def handle_event("relink_cancel", _params, socket),
    do: {:noreply, assign(socket, relink_request: nil)}

  def handle_event("board_unlink", _params, socket) do
    with_board(socket, fn board ->
      Boards.unlink(board)
      {:info, gettext("Board unlinked from this game.")}
    end)
  end

  def handle_event("board_replace", %{"replace" => %{"spare_id" => spare_id}}, socket) do
    with_board(socket, fn board ->
      case Integer.parse(String.trim(to_string(spare_id || ""))) do
        {id, ""} ->
          actor = Scope.actor(socket.assigns.current_scope)

          case Boards.replace_board(board.id, id, actor) do
            {:ok, %{spare: spare}} ->
              {:info,
               gettext("Replaced \"%{broken}\" with spare board \"%{spare}\".",
                 broken: board.name,
                 spare: spare.name
               )}

            {:error, :same_board} ->
              {:error, gettext("Choose a different board as the spare.")}

            {:error, _reason} ->
              {:error, gettext("That spare board could not be used.")}
          end

        _bad ->
          {:error, gettext("Choose a spare board first.")}
      end
    end)
  end

  def handle_event("board_read_as_loop", _params, socket) do
    if Boards.local?() and not Alnasl.Accounts.server?() do
      with_board(socket, fn board ->
        case Alnasl.Loops.read_as_loop(board) do
          {:ok, boards} ->
            {:info,
             gettext("Loop read: %{names}.", names: Enum.map_join(boards, ", ", & &1.name))}

          {:error, :not_a_loop} ->
            {:error,
             gettext("Only one board answers on that port now. It is read as one board again.")}

          {:error, _reason} ->
            {:error, gettext("The port could not be opened. Try again in a moment.")}
        end
      end)
    else
      {:noreply, socket}
    end
  end

  def handle_event("tab", %{"to" => to}, socket) when to in @tabs,
    do: {:noreply, assign(socket, tab: to)}

  def handle_event("show_read", _params, socket),
    do: {:noreply, assign(socket, show_read?: not socket.assigns.show_read?)}

  def handle_event("nav", %{"to" => to}, socket) do
    count = if socket.assigns.view, do: length(socket.assigns.view.snap.plies), else: 0
    at = socket.assigns.at || count

    at =
      case to do
        "start" -> 0
        "back" -> max(at - 1, 0)
        "forward" -> at + 1
        _live -> count
      end

    {:noreply, assign(socket, at: if(at < count, do: at))}
  end

  def handle_event("goto", %{"ply" => ply} = params, socket) do
    count = if socket.assigns.view, do: length(socket.assigns.view.snap.plies), else: 0

    case Integer.parse(ply) do
      {at, ""} when at >= 0 and at <= count ->
        socket = assign(socket, at: if(at < count, do: at))
        # A guessed or rewritten move: the question that goes with it - not
        # when the board debug log is being stepped through.
        ask? = params["review"] != "false" and marked_for_review?(socket, at)
        {:noreply, if(ask?, do: review(socket, at), else: socket)}

      _bad ->
        {:noreply, assign(socket, at: nil)}
    end
  end

  def handle_event("review", %{"ply" => ply}, socket),
    do: {:noreply, review(socket, String.to_integer(ply))}

  def handle_event("pick", %{"san" => san}, %{assigns: %{choice: %{} = choice}} = socket),
    do: {:noreply, assign(socket, choice: %{choice | picked: choice.picked ++ [san]})}

  def handle_event("choice_back", _params, %{assigns: %{choice: %{} = choice}} = socket),
    do: {:noreply, assign(socket, choice: %{choice | picked: Enum.drop(choice.picked, -1)})}

  def handle_event("choice_close", _params, socket), do: {:noreply, assign(socket, choice: nil)}

  # "Keep it": the line as it stands is the arbiter's now, and no longer a guess.
  def handle_event("choice_keep", _params, %{assigns: %{choice: %{} = choice}} = socket),
    do: decide(socket, choice, choice.alt.current)

  def handle_event("choice_apply", _params, %{assigns: %{choice: %{} = choice}} = socket) do
    case Choice.ask(choice.alt, choice.picked) do
      %{line: line} when is_list(line) -> decide(socket, choice, line)
      _not_yet -> {:noreply, socket}
    end
  end

  # "A move is missing before this", under an alarm that names what the
  # board shows: to the tool where moves are typed.
  def handle_event("missing_move", _params, socket) do
    {:noreply, socket |> assign(tab: "fix") |> push_event("alnasl:go", %{to: "type-moves-form"})}
  end

  # "The game ended here", under the notice that the board no longer follows
  # the game: the moves stand, so it is the result that is next.
  def handle_event("analysis_ended", _params, socket) do
    {:noreply, push_event(socket, "alnasl:go", %{to: "result-bar"})}
  end

  # "Take them back": the marked moves, when they are the last of the game.
  def handle_event("choice_undo", _params, %{assigns: %{choice: %{alt: alt}}} = socket) do
    with_board(assign(socket, choice: nil), fn board ->
      case Boards.take_back(board.id, alt.from, alt.to) do
        :ok ->
          {:info,
           gettext(
             "Moves %{from} to %{to} were taken back. The board is read again when it next changes; \"the board is right\" will not put the same moves back.",
             from: alt.from,
             to: alt.to
           )}

        {:error, :moved_on} ->
          {:error, moved_on()}

        other ->
          other
      end
    end)
  end

  # "Play the right move": to the board it is played on, set to the first of
  # them; the field to type it in is beside it.
  def handle_event("choice_type", _params, %{assigns: %{choice: %{alt: alt}}} = socket) do
    {:noreply,
     socket
     |> assign(choice: nil, play_on: :edit, tap: Tap.new(), tab: "fix")
     |> assign(edit_form: to_form(%{"ply" => to_string(alt.from), "san" => ""}, as: :edit))
     |> push_event("alnasl:go", %{to: "play-tool"})}
  end

  # The question is gone (the game changed under it, another browser
  # answered it): say so rather than nothing.
  def handle_event(event, _params, socket)
      when event in ~w(pick choice_back choice_keep choice_apply choice_undo choice_type),
      do:
        {:noreply,
         put_flash(socket, :info, gettext("That question is closed: the game has changed since."))}

  def handle_event("resync", _params, socket) do
    with_board(socket, fn board ->
      case Boards.resync(board.id, 6) do
        {:ok, {:accepted, sans}} ->
          {:info, gettext("Found and added: %{moves}", moves: Enum.join(sans, " "))}

        {:ok, {:guessed, sans, others}} ->
          {:info,
           gettext(
             "Added: %{moves}. %{n} other line(s) lead to the same board, so these are marked as a guess - check them.",
             moves: Enum.join(sans, " "),
             n: others
           )}

        {:ok, {:rejected, sans}} ->
          {:error,
           gettext(
             "The board still shows the moves you took back (%{moves}), and nothing else leads to what it reads. Put the pieces right, type the moves, or set the position.",
             moves: Enum.join(sans, " ")
           )}

        {:ok, :none} ->
          {:error,
           gettext(
             "No sequence of up to 6 moves leads to what the board reads. Type the moves, or set the position."
           )}

        {:ok, :budget} ->
          {:error,
           gettext(
             "The search took too long and was stopped. Type the moves, or set the position."
           )}

        other ->
          other
      end
    end)
  end

  # The button says how many moves the game had when it was pressed: the
  # move the arbiter was looking at, not whatever is the last one by now.
  def handle_event("undo", params, socket) do
    with_board(socket, fn board ->
      case Boards.undo(board.id, plies_seen(params)) do
        :ok ->
          {:info,
           gettext("The last move was taken back. The board is read again when it next changes.")}

        {:error, :moved_on} ->
          {:error, moved_on()}

        other ->
          other
      end
    end)
  end

  # "The game ended here", over the move picked in the list: what came after
  # it is taken off, the game is sent again, and the result is next.
  def handle_event("end_here", _params, %{assigns: %{at: at, view: %{} = view}} = socket)
      when is_integer(at) and at >= 1 do
    %{tid: tid, round: round, no: no} = socket.assigns

    case Boards.end_game_at(tid, round, no, at) do
      {:ok, removed} ->
        {:noreply,
         socket
         |> assign(ended: %{keep: at, removed: removed, from: length(view.snap.plies)}, at: nil)
         |> put_flash(
           :info,
           ngettext(
             "The game ends after move %{move} now; the move after it was taken off and the game sent again. Set the result below.",
             "The game ends after move %{move} now; the %{count} moves after it were taken off and the game sent again. Set the result below.",
             length(removed),
             move: move_name(view, at)
           )
         )
         |> load()
         |> push_event("alnasl:go", %{to: "result-bar"})}

      {:error, :not_running} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("The board is not connected. Connect it on the Boards page.")
         )}

      _error ->
        {:noreply,
         put_flash(socket, :error, gettext("The game has changed since: pick the move again."))}
    end
  end

  def handle_event("end_here", _params, socket), do: {:noreply, socket}

  def handle_event("end_undo", _params, %{assigns: %{ended: %{} = ended}} = socket) do
    %{tid: tid, round: round, no: no} = socket.assigns

    case Boards.put_back(tid, round, no, ended.keep, ended.removed) do
      :ok ->
        {:noreply,
         socket
         |> assign(ended: nil)
         |> put_flash(:info, gettext("The moves are back, and the game was sent again."))
         |> load()}

      _changed ->
        {:noreply,
         socket
         |> assign(ended: nil)
         |> put_flash(
           :error,
           gettext("The game has changed since, so the moves cannot simply go back on.")
         )}
    end
  end

  def handle_event("end_undo", _params, socket), do: {:noreply, socket}

  def handle_event("type_moves", %{"typed" => %{"moves" => text}}, socket) do
    sans = typed_words(text)

    with_board(socket, fn board ->
      cond do
        sans == [] ->
          {:error, gettext("Type one or more moves, like: Nf3 Nc6 Bb5")}

        true ->
          case Boards.append(board.id, sans) do
            :ok ->
              {:info, gettext("%{n} move(s) added.", n: length(sans))}

            {:error, {index, _message}} ->
              {:error,
               gettext("\"%{move}\" is not a legal move there. Nothing was added.",
                 move: Enum.at(sans, index - 1)
               )}

            other ->
              other
          end
      end
    end)
  end

  # The two forms, as they are typed in: the board beside them follows.
  def handle_event("typed_change", %{"typed" => %{"moves" => text}}, socket) do
    {:noreply,
     assign(socket,
       moves_form: to_form(%{"moves" => text}, as: :typed),
       play_on: :append,
       tap: Tap.new()
     )}
  end

  def handle_event("edit_change", %{"edit" => %{"ply" => ply, "san" => san}}, socket) do
    socket = assign(socket, edit_form: to_form(%{"ply" => ply, "san" => san}, as: :edit))
    # A move number given: the board shows the position that move is played in.
    {:noreply,
     if(edit_ply(socket.assigns) && socket.assigns.play_on != :edit,
       do: assign(socket, play_on: :edit, tap: Tap.new()),
       else: socket
     )}
  end

  def handle_event("play_on", %{"on" => on}, socket) when on in ["append", "edit"] do
    {:noreply, assign(socket, play_on: String.to_existing_atom(on), tap: Tap.new())}
  end

  def handle_event("tap", %{"sq" => sq}, socket) do
    case Integer.parse(sq) do
      {square, ""} ->
        socket.assigns.tap
        |> Tap.tap(play(socket.assigns).fen, square)
        |> played(socket)

      _bad ->
        {:noreply, socket}
    end
  end

  def handle_event("promote", %{"piece" => piece}, socket) do
    socket.assigns.tap
    |> Tap.promote(play(socket.assigns).fen, piece)
    |> played(socket)
  end

  # The last move put on the board and not yet added: off again.
  def handle_event("play_back", _params, socket) do
    words = typed_words(socket.assigns.moves_form[:moves].value)
    text = words |> Enum.drop(-1) |> Enum.join(" ")

    {:noreply,
     assign(socket, moves_form: to_form(%{"moves" => text}, as: :typed), tap: Tap.new())}
  end

  # The button under the board: the same as the button of the form it fills.
  def handle_event("play_commit", _params, %{assigns: %{play_on: :edit}} = socket) do
    %{"ply" => ply, "san" => san} = form_params(socket.assigns.edit_form)
    handle_event("edit_move", %{"edit" => %{"ply" => ply, "san" => san}}, socket)
  end

  def handle_event("play_commit", _params, socket) do
    %{"moves" => moves} = form_params(socket.assigns.moves_form)
    handle_event("type_moves", %{"typed" => %{"moves" => moves}}, socket)
  end

  def handle_event("edit_move", %{"edit" => %{"ply" => ply, "san" => san}}, socket) do
    with_board(socket, fn board ->
      case Integer.parse(ply) do
        {number, ""} ->
          case Boards.edit(board.id, number, String.trim(san)) do
            {:ok, 0} ->
              {:info, gettext("Move %{n} changed. The moves after it still fit.", n: number)}

            {:ok, dropped} ->
              {:info,
               gettext(
                 "Move %{n} changed. %{dropped} later move(s) no longer fit and were removed.",
                 n: number,
                 dropped: dropped
               )}

            {:error, reason} when reason in [:not_running, :not_linked] ->
              {:error, reason}

            {:error, _message} ->
              {:error,
               gettext("\"%{move}\" is not a legal move at that point. Nothing was changed.",
                 move: san
               )}
          end

        _bad ->
          {:error, gettext("Give the number of the move in the list (1 is White's first move).")}
      end
    end)
  end

  def handle_event("start_from_board", _params, socket) do
    with_board(socket, fn board ->
      case Boards.start_here(board.id) do
        :ok ->
          {:info,
           gettext(
             "The game starts from the position on the board, White to move. The half of the clock that runs now is White's."
           )}

        {:error, reason} when reason in [:not_running, :not_linked] ->
          {:error, reason}

        {:error, _message} ->
          {:error,
           gettext(
             "That position cannot be played with White to move: each side needs one king, and Black's must not be in check."
           )}
      end
    end)
  end

  # "Move missing?" was wrong: the arbiter has compared the moves.
  def handle_event("dismiss_missing", _params, socket) do
    with_board(socket, fn board ->
      case Boards.dismiss_missing(board.id) do
        :ok -> {:info, gettext("Noted: no move is missing.")}
        other -> other
      end
    end)
  end

  # The clock is the other way round from what the box reads.
  def handle_event("turn_clock", _params, socket) do
    with_board(socket, fn board ->
      case Boards.turn_clock(board.id) do
        :ok -> {:info, gettext("The clock is read the other way round from now on.")}
        other -> other
      end
    end)
  end

  # A piece missing from the start: "Piece not detected" - the game goes on
  # as if it stood there, and the warning has been seen.
  def handle_event("missing_ack", _params, socket) do
    with_board(socket, fn board ->
      case Boards.missing_ack(board.id) do
        :ok ->
          {:info,
           gettext(
             "Noted: the piece was not detected, and the game goes on as if it stood there."
           )}

        {:error, _other} ->
          {:error, gettext("No piece is missing from the start of this game any more.")}
      end
    end)
  end

  # "Played without this piece (odds)": the game starts without it.
  def handle_event("play_without", _params, socket) do
    with_board(socket, fn board ->
      case Boards.play_without(board.id) do
        :ok ->
          {:info,
           gettext(
             "The game now starts without that piece. Its moves are kept, and the results site, OpenPairings and the PGN file get the new start."
           )}

        {:error, {ply, san}} when is_integer(ply) ->
          {:error,
           gettext(
             "Nothing changed: without that piece, move %{n} (%{move}) is not legal, so the game cannot have been played without it.",
             n: div(ply + 1, 2),
             move: san
           )}

        {:error, _other} ->
          {:error, gettext("No piece is missing from the start of this game any more.")}
      end
    end)
  end

  def handle_event("set_fen", %{"position" => %{"fen" => fen}}, socket) do
    with_board(socket, fn board ->
      case Boards.set_fen(board.id, String.trim(fen)) do
        :ok ->
          {:info, gettext("The game now starts from that position.")}

        {:error, reason} when reason in [:not_running, :not_linked] ->
          {:error, reason}

        {:error, _message} ->
          {:error, gettext("That is not a position (FEN) Alnasl can use.")}
      end
    end)
  end

  def handle_event("result", %{"result" => result}, socket) do
    %{tid: tid, round: round, no: no} = socket.assigns

    case Boards.set_game_result(tid, round, no, result) do
      :ok when result == "*" ->
        {:noreply,
         socket |> put_flash(:info, gettext("The game is closed without a result.")) |> load()}

      :ok ->
        {:noreply, socket |> put_flash(:info, gettext("Result set: %{r}", r: result)) |> load()}

      _error ->
        {:noreply, put_flash(socket, :error, gettext("The result could not be set."))}
    end
  end

  # The pairing changed under this game: it is the new pairing's game after
  # all, or it is set aside and the board begins again.
  def handle_event("adopt_pairing", _params, %{assigns: %{game: %{} = game}} = socket) do
    Boards.adopt_pairing(Games.get!(game.id))

    {:noreply,
     socket
     |> put_flash(
       :info,
       gettext(
         "The moves stand. The game now carries the names of the pairing as it is, and is sent again."
       )
     )
     |> load()}
  end

  def handle_event("set_aside", _params, %{assigns: %{game: %{} = game}} = socket) do
    case Boards.set_aside(Games.get!(game.id)) do
      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, gettext("That could not be done."))}

      _done ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           gettext(
             "The game is set aside and kept below. Set up the pieces: the board begins again for the pairing as it is now."
           )
         )
         |> load()}
    end
  end

  # Who plays here, said by hand: only the box's own tournament has nobody
  # else to ask.
  def handle_event("save_names", %{"names" => %{"white" => white, "black" => black}}, socket) do
    %{tid: tid, round: round, no: no, tournament: tournament} = socket.assigns

    case Tournaments.set_names(tournament, round, no, white, black) do
      {:ok, _tournament} ->
        if game = Games.current(tid, round, no) do
          game
          |> Ecto.Changeset.change(%{white: blank(white), black: blank(black)})
          |> Alnasl.Repo.update!()
        end

        Boards.refresh_games(tid)
        {:noreply, socket |> put_flash(:info, gettext("Saved.")) |> load()}

      _error ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("The names of this tournament come from the pairing program.")
         )}
    end
  end

  def handle_event("send_this", _params, %{assigns: %{game: %{} = game}} = socket) do
    case Boards.send_this(Games.get!(game.id)) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           gettext(
             "This game is the one that leaves Alnasl now. The results site, OpenPairings and Lichess are sent it in full; the game before it is kept below."
           )
         )
         |> load()}

      _error ->
        {:noreply, put_flash(socket, :error, gettext("That could not be done."))}
    end
  end

  def handle_event("new_game", params, socket) do
    kind =
      case params["kind"] do
        "replace" -> :replace
        "extra" -> :extra
        _auto -> :auto
      end

    with_board(socket, fn board ->
      case Boards.new_game(board.id, kind) do
        :ok ->
          {:info,
           gettext(
             "A new game on this board. Set up the pieces; the first move starts it. The game before it is kept below."
           )}

        other ->
          other
      end
    end)
  end

  # Deleting a game is the hall owner's. A board that is reading the game
  # (running) is refused: its process holds the game and would write it back.
  def handle_event("delete_game", _params, %{assigns: %{game: %{} = game}} = socket) do
    if reading?(socket.assigns) do
      {:noreply,
       put_flash(
         socket,
         :error,
         gettext(
           "A board is connected to this game. Disconnect it on the Boards page first, then delete the game."
         )
       )}
    else
      Games.delete(Games.get!(game.id))

      {:noreply,
       socket
       |> put_flash(:info, gettext("The game was deleted."))
       |> assign(forms())
       |> load()}
    end
  end

  def handle_event("delete_game", _params, socket), do: {:noreply, socket}

  def handle_event("draft", %{"do" => action, "id" => id}, socket)
      when action in ["accept", "dismiss"] do
    with_board(socket, fn board ->
      id = String.to_integer(id)

      reply =
        if action == "accept",
          do: Boards.accept_draft(board.id, id),
          else: Boards.dismiss_draft(board.id, id)

      case {action, reply} do
        {"accept", :ok} ->
          {:info, gettext("The moves from the board's memory are in the game now.")}

        {"dismiss", :ok} ->
          {:info, gettext("The game stays as it was. The board's version is set aside.")}

        {_action, {:error, :overtaken}} ->
          {:error,
           gettext(
             "The game has changed since the board's memory was read, so this version no longer fits. Dismiss it."
           )}

        {_action, {:error, :not_running}} ->
          {:error, :not_running}

        {_action, _gone} ->
          {:error, gettext("That version is no longer waiting: it was dealt with already.")}
      end
    end)
  end

  def handle_event("reopen", _params, socket) do
    with_board(socket, fn board ->
      Boards.reopen(board.id)
      {:info, gettext("The game is open again.")}
    end)
  end

  def handle_event("pause", %{"paused" => paused}, socket) do
    with_board(socket, fn board ->
      Boards.pause(board.id, paused == "true")

      if paused == "true",
        do: {:info, gettext("Nothing is sent for this board until you resume.")},
        else: {:info, gettext("Sending resumed. The game was sent in full.")}
    end)
  end

  def handle_event("flip", _params, socket) do
    with_board(socket, fn board ->
      Boards.flip(board, not board.flipped)
      {:info, gettext("The board is now read the other way up.")}
    end)
  end

  def handle_event("player", %{"do" => action}, socket) do
    with_board(socket, fn board ->
      if action == "pause", do: Boards.pause_player(board), else: Boards.resume_player(board)

      {:info,
       if(action == "pause",
         do: gettext("The simulated board stands still."),
         else: gettext("The simulated board plays on.")
       )}
    end)
  end

  def handle_event("use_board_fen", _params, socket) do
    fen =
      case socket.assigns.view do
        %{raw: raw} when is_binary(raw) ->
          {:ok, board} = Position.from_text(raw)
          # The side whose clock runs is the side to move; without a
          # running clock, White - the arbiter can change the letter.
          turn = if match?(%{running: :black}, socket.assigns.view.snap[:clock]), do: :b, else: :w
          Position.fen(board, turn)

        _none ->
          ""
      end

    {:noreply, assign(socket, fen_form: to_form(%{"fen" => fen}, as: :position))}
  end

  defp marked_for_review?(socket, number) do
    case socket.assigns.view do
      %{snap: %{plies: plies}} when number >= 1 ->
        case Enum.at(plies, number - 1) do
          %{flags: flags} -> :guessed in flags or :rewritten in flags
          _none -> false
        end

      _none ->
        false
    end
  end

  # Opens the question about the marked moves around ply `number`. Always
  # something to see: the question, the panel that says there is no other
  # line and what can be done instead, or a sentence saying why not even
  # that.
  defp review(%{assigns: %{board: %{id: id}}} = socket, number) do
    case Boards.alternatives(id, number) do
      %{options: [_ | _]} = alt ->
        assign(socket, choice: %{ply: number, alt: alt, picked: []}, tab: "moves")

      {:error, :not_running} ->
        socket
        |> assign(choice: nil)
        |> put_flash(
          :error,
          gettext(
            "The board is not connected, so its moves cannot be gone over here. Connect it on the Boards page, or change the moves with the tools below."
          )
        )

      _not_marked ->
        socket
        |> assign(choice: nil)
        |> put_flash(
          :info,
          gettext("Move %{n} is not a guessed or rewritten move any more.", n: number)
        )
    end
  end

  defp review(socket, _number),
    do:
      put_flash(
        socket,
        :error,
        gettext("No board is linked to this game. Link one on the Boards page.")
      )

  defp decide(socket, choice, line) do
    with_board(assign(socket, choice: nil), fn board ->
      case Boards.choose(board.id, choice.ply, line) do
        {:ok, 0} ->
          {:info, gettext("Settled: %{moves}", moves: Enum.join(line, " "))}

        {:ok, dropped} ->
          {:info,
           gettext(
             "Settled: %{moves}. %{dropped} later move(s) no longer fit and were removed.",
             moves: Enum.join(line, " "),
             dropped: dropped
           )}

        _error ->
          {:error, gettext("Those moves no longer fit the game. Nothing was changed.")}
      end
    end)
  end

  # "1. Nf3 Nc6, 2. Bb5" as the moves in it.
  defp typed_words(nil), do: []

  defp typed_words(text),
    do: text |> String.replace(~r/\d+\.+/, " ") |> String.split(~r/[\s,]+/, trim: true)

  defp form_params(%Phoenix.HTML.Form{params: params}), do: params

  # A tap made a move: it goes into the form the board fills, which is
  # added or changed - as typed - with that form's button.
  defp played({:move, san, tap}, %{assigns: %{play_on: :edit}} = socket) do
    %{"ply" => ply} = form_params(socket.assigns.edit_form)

    {:noreply,
     assign(socket, tap: tap, edit_form: to_form(%{"ply" => ply, "san" => san}, as: :edit))}
  end

  defp played({:move, san, tap}, socket) do
    words = typed_words(form_params(socket.assigns.moves_form)["moves"])
    text = Enum.join(words ++ [san], " ")
    {:noreply, assign(socket, tap: tap, moves_form: to_form(%{"moves" => text}, as: :typed))}
  end

  defp played({:wait, tap}, socket), do: {:noreply, assign(socket, tap: tap)}

  # The move number in the "change a move" form, when it names a move of
  # the game.
  defp edit_ply(%{view: %{snap: %{plies: plies}, fens: [_ | _]}, edit_form: form}) do
    case Integer.parse(to_string(form_params(form)["ply"] || "")) do
      {n, ""} when n >= 1 and n <= length(plies) -> n
      _none -> nil
    end
  end

  defp edit_ply(_assigns), do: nil

  # The position the board under the repair tools shows, and taps are
  # played in:
  #
  # - adding: the end of the game, and the moves in the field after it as
  #   far as they are legal (`stopped` is the first that is not);
  # - changing: the position move n is played in, its new move marked.
  defp play(%{view: %{fens: [_ | _] = fens}, play_on: :edit} = assigns) do
    case edit_ply(assigns) do
      nil ->
        %{fen: nil, last: nil, stopped: nil, ply: nil}

      n ->
        fen = Enum.at(fens, n - 1)
        san = String.trim(form_params(assigns.edit_form)["san"] || "")
        last = if san != "", do: Chess.last_squares(fen, san)
        %{fen: fen, last: last, stopped: nil, ply: n}
    end
  end

  defp play(%{view: %{fens: [_ | _] = fens}, moves_form: form}) do
    base = List.last(fens)
    words = typed_words(form_params(form)["moves"])

    {good, stopped} =
      case Chess.replay(base, words) do
        {:ok, _plies} -> {words, nil}
        {:error, {k, _message}} -> {Enum.take(words, k - 1), Enum.at(words, k - 1)}
        _bad -> {[], nil}
      end

    case good do
      [] ->
        %{fen: base, last: nil, stopped: stopped, ply: nil}

      _some ->
        {:ok, plies} = Chess.replay(base, good)
        before = if length(plies) > 1, do: Enum.at(plies, -2).fen, else: base
        last = List.last(plies)
        %{fen: last.fen, last: Chess.last_squares(before, last.san), stopped: stopped, ply: nil}
    end
  end

  defp play(_assigns), do: %{fen: nil, last: nil, stopped: nil, ply: nil}

  # Is a connected board reading this game now?
  defp reading?(%{board: %{} = _board, view: %{snap: %{running?: true}}}), do: true
  defp reading?(_assigns), do: false

  defp delete_game_question(game) do
    if game.status == "live" do
      gettext(
        "Delete this game, which has not been finished? Its moves, its PGN file and what waits to be sent of it go, and the board is empty again for the pairing. What was already sent to the results site or the pairing program stays there."
      )
    else
      gettext(
        "Delete this game? Its moves, its PGN file and what waits to be sent of it go, and the board is empty again for the pairing. What was already sent to the results site or the pairing program stays there."
      )
    end
  end

  defp relink(socket, board, round, number) do
    Boards.link(board, round, number)

    {:noreply,
     socket
     |> put_flash(:info, gettext("Board linked to board %{n}.", n: number))
     |> push_navigate(to: Scope.game_path(socket.assigns.tid, round, number))}
  end

  defp plies_seen(%{"plies" => text}) when is_binary(text) do
    case Integer.parse(text) do
      {n, ""} -> n
      _other -> nil
    end
  end

  defp plies_seen(_params), do: nil

  defp moved_on do
    gettext(
      "Nothing was taken back: the game has changed since you asked. Look at the last moves and try again."
    )
  end

  defp with_board(socket, fun) do
    case socket.assigns.board do
      nil ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("No board is linked to this game. Link one on the Boards page.")
         )}

      board ->
        case fun.(board) do
          {kind, message} when kind in [:info, :error] and is_binary(message) ->
            {:noreply, socket |> put_flash(kind, message) |> assign(forms()) |> load()}

          {:error, :not_running} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               gettext("The board is not connected. Connect it on the Boards page.")
             )}

          {:error, :not_linked} ->
            {:noreply,
             socket
             |> put_flash(
               :error,
               gettext("No board is linked to this game. Link one on the Boards page.")
             )
             |> load()}

          _other ->
            {:noreply, load(socket)}
        end
    end
  end

  # Every board in the hall says so when it changes, up to four times a
  # second each. This page shows one: it listens to that one, and to the
  # others only while it has none, since one of them may be linked here
  # next. (Listening to all twelve redrew the page a dozen times a second
  # for nothing, and a browser on a small box spent its evenings on that.)
  @impl true
  def handle_info({:board, id}, socket) do
    cond do
      not mine?(socket, id) -> {:noreply, socket}
      socket.assigns.refresh_due? -> {:noreply, socket}
      true -> {:noreply, schedule_refresh(socket)}
    end
  end

  # The other boards are asked every five seconds (below), not each time a
  # clock on this one moves.
  def handle_info(:refresh, socket), do: {:noreply, load_board(socket)}

  def handle_info(:next_needing, socket) do
    Process.send_after(self(), :next_needing, @next_ms)
    {:noreply, assign_next(socket)}
  end

  # The board debug log (`Alnasl.BoardLog`): a line of the board shown here.
  def handle_info({:board_log, id, entry}, %{assigns: %{debug_board: id}} = socket) do
    ids =
      (socket.assigns.debug_event_ids ++ [entry.id])
      |> Enum.take(-BoardLog.keep())

    {ev_id, sel} =
      case socket.assigns.debug_event_id do
        nil ->
          {nil, nil}

        pinned ->
          case BoardLog.get(id, pinned) do
            nil -> {nil, nil}
            found -> {pinned, found}
          end
      end

    socket =
      assign(socket,
        debug_log_count: BoardLog.count(id),
        debug_event_ids: ids,
        debug_event_id: ev_id,
        debug_selected_event: sel
      )

    if shown?(entry, socket.assigns),
      do: {:noreply, stream_insert(socket, :debug_log, entry, at: 0, limit: BoardLog.keep())},
      else: {:noreply, socket}
  end

  # Setup or another tab turned debug mode on or off.
  def handle_info({:setting, "board_debug_log"}, socket) do
    on? = debug_on?(socket)
    tab = if not on? and socket.assigns.tab == "debug", do: "moves", else: socket.assigns.tab

    {:noreply,
     socket
     |> assign(debug_on?: on?, tab: tab)
     |> follow_debug()
     |> assign_debug_telemetry()}
  end

  def handle_info(_other, socket), do: {:noreply, socket}

  # --- the next board needing somebody -------------------------------------

  # And whether the page has to say which tournament it is about.
  defp assign_next(socket) do
    active = Halls.active(socket.assigns.current_scope)

    assign(socket,
      many?: length(active) > 1,
      next_needing: next_needing(socket.assigns, active)
    )
  end

  defp next_needing(%{tid: tid, round: round, no: no, current_scope: scope}, active) do
    hall = Alnasl.Accounts.Scope.hall_id(scope) || Halls.own_id()
    here = MapSet.new(active, & &1.id)

    Boards.page_snapshots()
    |> Enum.filter(fn s ->
      Halls.of(s) == hall and MapSet.member?(here, s[:tournament_id]) and s.board_no != nil and
        {s.tournament_id, s.round, s.board_no} != {tid, round, no}
    end)
    |> Enum.flat_map(fn s ->
      case Attention.of(Attention.facts(s)) do
        [] ->
          []

        needs ->
          path = Scope.game_path(s.tournament_id, s.round, s.board_no)
          tile = %{no: s.board_no, path: path, needs: needs, since: s[:since] || %{}}
          [AttentionComponents.item(tile, s.tournament_id, nil)]
      end
    end)
    |> AttentionComponents.sort()
    |> case do
      [first | _rest] -> first.tile
      [] -> nil
    end
  end

  # --- the board debug log ----------------------------------------------------

  @debug_cats ~w(all move clock result connection sent)a

  # The arbiter's to see, nobody else's.
  defp touches(%{assigns: %{may_arbiter: true}}, %{} = game), do: Alnasl.Touches.list(game)
  defp touches(_socket, _game), do: []

  # The touches, and the same by the move each stands under in the list, the
  # oldest first.
  defp assign_touches(socket, game) do
    found = touches(socket, game)

    assign(socket,
      touches: found,
      touch_rows: found |> Alnasl.Touches.gather() |> Enum.group_by(&Log.data(&1.first)["move"])
    )
  end

  # Touches of a move that has no row yet: after the last one.
  defp later_touches(by_move, rows) do
    listed = Enum.map(rows, &elem(&1, 0))

    by_move
    |> Map.drop(listed)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.flat_map(&elem(&1, 1))
  end

  # Only for whoever may arbitrate here, and only while Setup says so.
  defp debug_on?(socket), do: socket.assigns.may_arbiter and BoardLog.enabled?()

  # Listens to the board this page shows, and to no other; reads its lines
  # afresh when that board is another one, or the log was turned on.
  defp follow_debug(socket) do
    want = if socket.assigns.debug_on? and socket.assigns.board, do: socket.assigns.board.id
    have = socket.assigns.debug_board

    if want == have do
      socket
    else
      if connected?(socket) do
        if have, do: BoardLog.unsubscribe(have)
        if want, do: BoardLog.subscribe(want)
      end

      socket |> assign(debug_board: want) |> debug_stream()
    end
  end

  defp debug_stream(%{assigns: %{debug_board: nil}} = socket) do
    socket
    |> assign(
      debug_log_count: 0,
      debug_event_ids: [],
      debug_event_id: nil,
      debug_selected_event: nil
    )
    |> stream(:debug_log, [], reset: true)
  end

  defp debug_stream(socket) do
    id = socket.assigns.debug_board
    all = BoardLog.list(id)
    entries = Enum.filter(all, &shown?(&1, socket.assigns))
    ids = all |> Enum.reverse() |> Enum.map(& &1.id)

    {ev_id, sel} =
      case socket.assigns.debug_event_id do
        nil ->
          {nil, nil}

        pinned ->
          case BoardLog.get(id, pinned) do
            nil -> {nil, nil}
            found -> {pinned, found}
          end
      end

    socket
    |> assign(
      debug_log_count: BoardLog.count(id),
      debug_event_ids: ids,
      debug_event_id: ev_id,
      debug_selected_event: sel
    )
    |> stream(:debug_log, entries, reset: true)
  end

  defp effective_debug_mode(%{debug_timeline_mode: :plies}), do: :plies

  defp effective_debug_mode(%{debug_timeline_mode: :events, debug_event_ids: [_ | _]}),
    do: :events

  defp effective_debug_mode(%{debug_timeline_mode: :auto, debug_event_ids: [_ | _]}), do: :events
  defp effective_debug_mode(_assigns), do: :plies

  defp scrub_debug_to(socket, pos) do
    case effective_debug_mode(socket.assigns) do
      :events ->
        ids = socket.assigns.debug_event_ids
        scrub_debug_events(socket, ids, pos, true)

      :plies ->
        total = if socket.assigns.view, do: length(socket.assigns.view.snap.plies), else: 0
        clamped = pos |> max(0) |> min(total)

        assign(socket,
          at: if(clamped < total, do: clamped),
          debug_event_id: nil,
          debug_selected_event: nil
        )
    end
  end

  defp scrub_debug_events(socket, [], _pos, _snap_live?),
    do: assign(socket, debug_event_id: nil, debug_selected_event: nil)

  defp scrub_debug_events(socket, ids, pos, snap_live?) do
    total = length(ids)
    clamped = pos |> max(1) |> min(total)

    if snap_live? and clamped == total do
      assign(socket, debug_event_id: nil, debug_selected_event: nil)
    else
      target_id = Enum.at(ids, clamped - 1)
      entry = socket.assigns.board && BoardLog.get(socket.assigns.board.id, target_id)
      assign(socket, debug_event_id: entry && target_id, debug_selected_event: entry)
    end
  end

  defp assign_debug_telemetry(
         %{assigns: %{debug_on?: true, board: %{} = board, view: %{} = view}} = socket
       ) do
    proc = Boards.process_stats(board.id)
    outbox = if socket.assigns.game, do: Outbox.for_game(socket.assigns.game.id, 15), else: []
    tracker = Map.merge(Tracker.defaults(), normalize_tracker(Settings.get("tracker")))
    log_count = BoardLog.count(board.id)

    json =
      BoardDebugComponents.diagnostics_json(
        board,
        socket.assigns.game,
        view,
        proc,
        tracker,
        outbox
      )

    assign(socket,
      debug_proc: proc,
      debug_outbox: outbox,
      debug_tracker: tracker,
      debug_log_count: log_count,
      debug_json: json
    )
  end

  defp assign_debug_telemetry(socket) do
    assign(socket,
      debug_proc: nil,
      debug_outbox: [],
      debug_log_count: 0,
      debug_json: "{}"
    )
  end

  defp normalize_tracker(%{} = map) do
    for {k, v} <- map, into: %{} do
      key =
        if is_binary(k) do
          try do
            String.to_existing_atom(k)
          rescue
            ArgumentError -> k
          end
        else
          k
        end

      {key, v}
    end
  end

  defp normalize_tracker(_other), do: %{}

  defp shown?(entry, %{debug_cat: cat, debug_level: lvl, debug_search: search}) do
    cat_match?(entry, cat) and level_match?(entry, lvl) and search_match?(entry, search)
  end

  defp cat_match?(_entry, :all), do: true
  defp cat_match?(%{cat: cat}, :move), do: cat in [:move, :position]
  defp cat_match?(%{cat: cat}, wanted), do: cat == wanted

  defp level_match?(_entry, :all), do: true
  defp level_match?(%{level: level}, :warn), do: level in [:warn, :warning, :error]
  defp level_match?(%{level: level}, :error), do: level == :error

  defp search_match?(_entry, ""), do: true

  defp search_match?(entry, query) do
    q = String.downcase(query)
    text = BoardLogWords.text(entry) |> to_string() |> String.downcase()
    tech = (entry.tech || "") |> to_string() |> String.downcase()
    kind = (entry.kind || "") |> to_string() |> String.downcase()
    String.contains?(text, q) or String.contains?(tech, q) or String.contains?(kind, q)
  end

  defp debug_cats, do: @debug_cats

  # Per-board PubSub subscription: when linked to a physical board, subscribe
  # ONLY to `"board:<id>"` so 700 other boards' 4 Hz ticks never wake this view.
  # While unlinked (`board == nil`), fall back to `"boards"` so linking a board
  # to this game is noticed immediately.
  defp follow_board(socket, board) do
    want = if board, do: board.id, else: :all
    have = socket.assigns[:subscribed_board]

    if want == have or not connected?(socket) do
      assign(socket, subscribed_board: want)
    else
      case have do
        :all -> Boards.unsubscribe()
        id when is_integer(id) -> Boards.unsubscribe(id)
        nil -> :ok
      end

      case want do
        :all -> Boards.subscribe()
        id when is_integer(id) -> Boards.subscribe(id)
      end

      assign(socket, subscribed_board: want)
    end
  end

  # Whether a board's news is this page's: its own board, or any board while
  # it has none. A board moved off this game says so under its own id.
  defp mine?(%{assigns: %{board: %{id: own}}}, id) when is_integer(id), do: id == own
  defp mine?(_socket, _id), do: true

  defp schedule_refresh(socket) do
    Process.send_after(self(), :refresh, 250)
    assign(socket, refresh_due?: true)
  end

  # --- page --------------------------------------------------------------------

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      nav={:round}
      help={:game}
      link={@link}
      hall={@hall}
      update={@update}
      box={@box}
      locale={@locale}
      scope={@current_scope}
      path={@current_path}
      title={gettext("Board %{n}", n: @no)}
      subtitle={
        if @many? and Tournaments.title(@tournament),
          do: gettext("Round %{n}", n: @round) <> " - " <> Tournaments.title(@tournament),
          else: gettext("Round %{n}", n: @round)
      }
    >
      <:actions>
        <.button id="back-to-round" small icon="back" navigate={Scope.round_path(@tid, @round)}>{gettext(
          "All boards"
        )}</.button> <.state :if={@view} id="game-state" state={@view.snap.status} />
        <.button
          :if={@next_needing}
          id="next-needing"
          class="next-needing"
          small
          navigate={@next_needing.path}
        >
          <span class="next-long">
            {gettext("Next board needing you: %{n}", n: @next_needing.no)}
          </span>
          <span class="next-short">{gettext("Next: %{n}", n: @next_needing.no)}</span>
        </.button>

        <.button
          :if={@may_arbiter}
          id="game-debug-toggle"
          small
          class={["debug-toggle", @debug_on? && "on"]}
          phx-click="toggle_debug"
          aria-pressed={to_string(@debug_on?)}
        >
          <span class="debug-dot" aria-hidden="true"></span>
          {if @debug_on?, do: gettext("Full debug: on"), else: gettext("Full debug")}
        </.button>

        <.button
          :if={@game}
          id="download-pgn"
          small
          href={Scope.game_file(@tid, @round, @no)}
          download
        >
          PGN
        </.button>
      </:actions>

      <div :if={@view == nil} id="game-empty" class="panel">
        <div class="empty">
          <b>{gettext("Nothing is known about board %{n} of round %{r}", n: @no, r: @round)}</b>
          <p>{gettext("Link a physical board to it, or attach a game from a PGN.")}</p>

          <.button id="game-empty-boards" navigate={~p"/boards"} variant="primary">{gettext(
            "Go to Boards"
          )}</.button>
        </div>
      </div>

      <div
        :if={@game && @game.local && @game.status == "live"}
        id="game-local"
        class="callout warn"
        role="status"
      >
        <b>
          {gettext("This game stays in Alnasl: it is game %{n} on this board.", n: @game.game_no)}
        </b>

        <p>
          {gettext(
            "The results site, OpenPairings and Lichess know one game of a board and a round, and they hold another one for this board. Nothing of this game is sent."
          )}
        </p>

        <div class="row">
          <.button
            :if={@may_arbiter}
            id="send-this-instead"
            phx-click="send_this"
            data-confirm={Words.send_this_confirm()}
          >{gettext("Send this one instead")}</.button>
        </div>
      </div>

      <div :if={@view} class="game" data-tab={@tab}>
        <div class="stack">
          <.panel id="position">
            <div class="row spread mb-4 position-flags">
              <span :if={@view.snap[:paused]} id="game-paused" class="flag plain">{gettext(
                "Not sending"
              )}</span>
              <span :if={@view.snap[:warning]} id="game-warning" class="flag">{gettext(
                "Move missing?"
              )}</span>
              <span
                :for={square <- @view.snap[:dead] || []}
                id={"game-dead-#{square}"}
                class="flag"
              >{Words.dead(square)}</span>
              <span
                :for={{square, _piece} = ghost <- @view.snap[:phantoms] || []}
                id={"game-ghost-#{square}"}
                class="flag"
              >{Words.phantom(ghost)}</span>
              <span
                :for={{square, _piece, _read} = entry <- @view.snap[:confused] || []}
                id={"game-confused-#{square}"}
                class="flag plain"
              >{Words.confused(entry)}</span>
              <span
                :for={{piece, index} <- Enum.with_index(@view.snap[:unseen] || [])}
                id={"game-unseen-#{index}"}
                class="flag"
              >{Words.unseen(piece)}</span>
              <span
                :for={piece <- @view.snap[:missing] || []}
                id={"game-missing-#{piece.square}"}
                class={["flag", piece.ack && "plain"]}
              >{Words.missing(piece)}</span>
              <span :if={@board} class="note">{@board.name} · {Words.driver(@board.driver)}</span>
            </div>

            <div class="side">
              <span class="dot black"></span>
              <span class="name">{@view.black || gettext("Black")}</span>
              <.clock
                :if={@view.snap[:clock]}
                id="game-clock-black"
                ms={@view.snap.clock.black_ms}
                running={@view.snap.clock.running == :black}
              />
            </div>

            <div :if={@at} id="looking-back" class="solo">
              <.board
                id="board-at"
                position={@view.line |> Enum.at(@at) |> elem(0)}
                last={@view.line |> Enum.at(@at) |> elem(1)}
                coords
                label={gettext("The position after move %{n} in the list", n: @at)}
              >
                <.move_arrow
                  id="board-at-arrow"
                  last={@view.line |> Enum.at(@at) |> elem(1)}
                />
              </.board>
            </div>

            <div
              :if={@view.apart? and !@at}
              id="twin"
              class={["twin", !@show_read? && "one"]}
            >
              <figure>
                <figcaption>{gettext("What the board reads")}</figcaption>

                <.board
                  id="board-raw"
                  position={@view.raw}
                  diff={@view.diff}
                  label={gettext("What the board reads now")}
                />
              </figure>

              <figure>
                <figcaption>{gettext("What is certain")}</figcaption>

                <.board
                  id="board-certain"
                  position={@view.certain}
                  last={@view.snap[:last_move]}
                  diff={@view.diff}
                  label={gettext("The last certain position")}
                />
              </figure>
            </div>

            <div :if={!@view.apart? and !@at} class="solo">
              <.board
                id="board-certain"
                position={@view.certain}
                last={@view.snap[:last_move]}
                coords
                label={gettext("The position")}
              >
                <.move_arrow :if={@debug_on?} id="board-arrow" last={@view.snap[:last_move]} />
              </.board>
            </div>

            <div class="side">
              <span class="dot white"></span>
              <span class="name">{@view.white || gettext("White")}</span>
              <.clock
                :if={@view.snap[:clock]}
                id="game-clock-white"
                ms={@view.snap.clock.white_ms}
                running={@view.snap.clock.running == :white}
              />
            </div>

            <p :if={(@may_arbiter and @view.snap[:clock]) && !@at} class="note mt-2 turn-clock">
              <.button
                id="turn-clock"
                small
                phx-click="turn_clock"
                data-confirm={
                  gettext(
                    "White's time shows on Black's side? The clock is read the other way round from now on, the times of the moves since it was last decided are swapped, and this board remembers it."
                  )
                }
              >{gettext("Turn the clock round")}</.button>
            </p>

            <p :if={@view.apart? and !@at} class="note mt-3 read-line">
              {gettext("The outlined squares are where the board and the game differ.")}
              <.button
                id="show-read"
                small
                phx-click="show_read"
                aria-pressed={to_string(@show_read?)}
              >
                {gettext("Show what the board reads")}
              </.button>
            </p>

            <div :if={@view.line != [] and @view.snap.plies != []} id="move-nav" class="move-nav">
              <.button
                id="nav-start"
                small
                phx-click="nav"
                phx-value-to="start"
                disabled={@at == 0}
                aria-label={gettext("To the start of the game (Home)")}
              >|&lt;</.button>
              <.button
                id="nav-back"
                small
                phx-click="nav"
                phx-value-to="back"
                disabled={@at == 0}
                aria-label={gettext("One move back (Left arrow)")}
              >&lt;</.button>
              <span id="nav-at" class="note" aria-live="polite">
                {gettext("%{at} of %{n}",
                  at: @at || length(@view.snap.plies),
                  n: length(@view.snap.plies)
                )}
              </span>

              <.button
                id="nav-forward"
                small
                phx-click="nav"
                phx-value-to="forward"
                disabled={@at == nil}
                aria-label={gettext("One move forward (Right arrow)")}
              >&gt;</.button>
              <.button
                id="nav-live"
                small
                variant={if @at, do: "primary"}
                phx-click="nav"
                phx-value-to="live"
                disabled={@at == nil}
                aria-label={gettext("Back to the game as it is played (End)")}
              >{gettext("Live")}</.button>
            </div>

            <%!-- A move picked in the list (a click, or the arrows): the game
                  can end there. The pieces put away after a game are not moves. --%>
            <div
              :if={@may_arbiter and is_integer(@at) and @at >= 1 and @view.line != []}
              id="end-here-row"
              class="end-here"
            >
              <.button
                id="end-here"
                small
                phx-click="end_here"
                data-confirm={end_question(@view, @at)}
              >
                {gettext("The game ended here")}
              </.button>
              <span class="note">
                {ngettext(
                  "Takes off the move after %{move}.",
                  "Takes off the %{count} moves after %{move}.",
                  length(@view.snap.plies) - @at,
                  move: move_name(@view, @at)
                )}
              </span>
            </div>

            <p
              :if={
                @may_arbiter and @ended != nil and is_nil(@at) and
                  length(@view.snap.plies) == @ended.keep
              }
              id="end-undo-row"
              class="end-here note"
            >
              {ngettext(
                "One move was taken off the end of this game.",
                "%{count} moves were taken off the end of this game.",
                length(@ended.removed)
              )}
              <.button id="end-undo" small phx-click="end_undo">
                {gettext("Put them back")}
              </.button>
            </p>
          </.panel>
        </div>

        <div class="stack">
          <div id="board-needs" class="board-needs">
            <div
              :if={@game && @game.pairing_flag}
              id="pairing-changed"
              class="callout bad"
              role="alert"
            >
              <b>{gettext("The pairing changed in OpenPairings")}</b>
              <p>
                <%= if @pairing[:game] do %>
                  {gettext(
                    "This game was begun as %{white} - %{black}. The pairing program now has %{new_white} - %{new_black} on this board.",
                    white: @game.white || "?",
                    black: @game.black || "?",
                    new_white: @pairing[:white] || "?",
                    new_black: @pairing[:black] || "?"
                  )}
                <% else %>
                  {gettext(
                    "This game was begun as %{white} - %{black}. The pairing program no longer has a game on this board.",
                    white: @game.white || "?",
                    black: @game.black || "?"
                  )}
                <% end %>
              </p>

              <p class="note">
                {gettext(
                  "Nothing was thrown away: the game is kept as it is, and is not reported to the pairing program until you say what it is. The results site and Lichess still get its moves, under the names it had."
                )}
              </p>

              <div class="row">
                <.button
                  :if={@may_arbiter and @pairing[:game]}
                  id="pairing-adopt"
                  variant="primary"
                  phx-click="adopt_pairing"
                  data-confirm={
                    gettext(
                      "Keep the moves and give the game the names of the pairing as it is now? Use this when the players are the ones in the new pairing - a colour switch, a corrected name."
                    )
                  }
                >{gettext("These moves are that game")}</.button>
                <.button
                  :if={@may_arbiter}
                  id="pairing-set-aside"
                  phx-click="set_aside"
                  data-confirm={
                    gettext(
                      "Set this game aside (it is kept, with its PGN) and begin a new one on this board for the pairing as it is now?"
                    )
                  }
                >{gettext("Set it aside, begin again")}</.button>
              </div>
            </div>

            <div
              :if={@view.snap[:draft]}
              id="memory-draft"
              class="callout warn"
              role="status"
            >
              <b>{Words.draft_title(@view.snap.draft.reason)}</b>
              <p>{Words.draft_text(@view.snap.draft)}</p>

              <p id="memory-draft-moves" class="note">
                {Words.draft_moves(@view.snap.draft)}
              </p>

              <div class="row">
                <.button
                  :if={@may_arbiter}
                  id="draft-accept"
                  variant="primary"
                  phx-click="draft"
                  phx-value-do="accept"
                  phx-value-id={@view.snap.draft.id}
                  data-confirm={
                    gettext(
                      "Play the board's version into the game? The moves after the point where the two part are replaced, and the game is sent again in full."
                    )
                  }
                >{gettext("Use the board's version")}</.button>
                <.button
                  :if={@may_arbiter}
                  id="draft-dismiss"
                  phx-click="draft"
                  phx-value-do="dismiss"
                  phx-value-id={@view.snap.draft.id}
                >{gettext("Keep the game as it is")}</.button>
              </div>
            </div>

            <.help_box
              state={@view.snap.status}
              detail={help_detail(@view.snap)}
              may_arbiter={@may_arbiter}
            />
            <div
              :if={@view.snap[:unseen] not in [nil, []]}
              id="unseen-help"
              class="alarm warn"
              role="status"
            >
              <.icon name="warning" />
              <div>
                <b :for={piece <- @view.snap.unseen}>{Words.unseen(piece)}</b>
                <p>
                  {gettext(
                    "The piece left its square and the game went on, so it is taken to be standing there still. This goes away when it is seen there again, moves, or is taken. If it was in fact captured, correct the moves below."
                  )}
                </p>
              </div>
            </div>

            <div
              :if={@view.snap[:warning] == :move_missing}
              id="move-missing-help"
              class="alarm warn"
              role="status"
            >
              <.icon name="warning" />
              <div>
                <b>{gettext("Move missing?")}</b>
                <p>
                  {gettext(
                    "The clock was pressed more often than moves were read. Compare the moves below with the game on the board. If they are all there, say so: the presses are counted again from here."
                  )}
                </p>
                <.button
                  :if={@may_arbiter}
                  id="dismiss-missing"
                  small
                  phx-click="dismiss_missing"
                  data-confirm={
                    gettext(
                      "Every move of the game is in the list? The warning goes, and a move missed from now on is still noticed."
                    )
                  }
                  class="mt-3"
                >{gettext("The moves are complete")}</.button>
              </div>
            </div>

            <div
              :if={@view.snap[:missing] not in [nil, []]}
              id="missing-help"
              class={["alarm", Enum.any?(@view.snap.missing, &(not &1.ack)) && "warn"]}
              role="status"
            >
              <.icon name={
                if Enum.any?(@view.snap.missing, &(not &1.ack)), do: "warning", else: "help"
              } />
              <div>
                <b :for={piece <- @view.snap.missing}>{Words.missing(piece)}</b>
                <p>
                  {gettext(
                    "The board never showed this piece on its starting square. The game was followed as if it stood there: it is put back when it appears there, and a move by it counts when it appears where it can go."
                  )}
                </p>

                <p :if={Enum.all?(@view.snap.missing, & &1.ack)} class="note">
                  {gettext("You said the piece was there but not detected.")}
                </p>

                <%= if @may_arbiter do %>
                  <.button
                    :if={Enum.any?(@view.snap.missing, &(not &1.ack))}
                    id="missing-ack"
                    small
                    phx-click="missing_ack"
                    data-confirm={
                      gettext(
                        "The piece stood on its square and the board did not detect it? The game goes on as if it stands there, and this note stays."
                      )
                    }
                    class="mt-3"
                  >{gettext("Piece not detected")}</.button>
                  <.button
                    id="play-without"
                    small
                    phx-click="play_without"
                    data-confirm={
                      gettext(
                        "The game was played without this piece, as an odds game? The game then starts from the starting position without it, and keeps its moves if they are all legal from there. The results site, OpenPairings and the PGN file get the new start."
                      )
                    }
                    class="mt-3"
                  >{gettext("Played without this piece (odds)")}</.button>
                <% end %>
              </div>
            </div>

            <div
              :if={start_findings(@view.snap) != [] and @view.snap.plies == []}
              id="start-check"
              class={["alarm", @view.snap[:wrong_start] in [nil, []] && "warn"]}
              role="status"
            >
              <.icon name={if @view.snap[:wrong_start] in [nil, []], do: "warning", else: "error"} />
              <div>
                <b :if={@view.snap[:standard_start?] != false}>
                  {gettext("The starting position is not right")}
                </b>

                <b :if={@view.snap[:standard_start?] == false}>
                  {gettext("The board does not show the position this game starts from")}
                </b>

                <ul class="callout-list">
                  <li :for={problem <- Enum.take(start_findings(@view.snap), 8)}>
                    {Words.problem(problem)}
                  </li>

                  <li :if={length(start_findings(@view.snap)) > 8}>
                    {gettext("...and %{n} more", n: length(start_findings(@view.snap)) - 8)}
                  </li>
                </ul>

                <%= if @may_arbiter and @view.snap[:wrong_start] not in [nil, []] do %>
                  <p :if={List.first(@view.snap.wrong_start) == :turned} class="note">
                    {gettext(
                      "To start from this position anyway, turn the board round first (\"Turn the board round\" under the tools)."
                    )}
                  </p>

                  <.button
                    :if={List.first(@view.snap.wrong_start) != :turned}
                    id="start-from-board"
                    small
                    phx-click="start_from_board"
                    data-confirm={start_here_confirm(@view.snap.wrong_start)}
                    class="mt-3"
                  >{gettext("Start from this position")}</.button>
                <% end %>
              </div>
            </div>

            <div
              :if={@view.snap[:suggestion] && @view.snap[:game_status] != "finished"}
              id="suggestion"
              class="alarm ok"
              role="status"
            >
              <.icon name="finished" />
              <div>
                <b>{gettext("The board suggests a result: %{r}", r: @view.snap.suggestion)}</b>
                <p>{gettext("Nothing is final until you say so.")}</p>

                <.button
                  :if={@may_arbiter}
                  id="confirm-suggestion"
                  small
                  variant="primary"
                  phx-click="result"
                  phx-value-result={@view.snap.suggestion}
                  class="mt-3"
                >
                  {gettext("Confirm %{r}", r: @view.snap.suggestion)}
                </.button>
              </div>
            </div>
          </div>

          <div
            id="board-tabs"
            class="board-tabs"
            role="tablist"
            aria-label={gettext("About this board")}
          >
            <button
              :for={
                {tab, label} <-
                  [
                    {"moves", gettext("Moves")},
                    {"fix", gettext("Fix")},
                    {"game", gettext("Game")}
                  ] ++
                    if(@board, do: [{"board", gettext("Board")}], else: []) ++
                    if(@debug_on? and @board, do: [{"debug", gettext("Debug")}], else: [])
              }
              id={"tab-#{tab}"}
              type="button"
              role="tab"
              phx-click="tab"
              phx-value-to={tab}
              aria-selected={to_string(@tab == tab)}
              aria-controls={"pane-#{tab}"}
              class={[tab == "debug" && "tab-debug"]}
            >
              <span class={tab == "game" && "wide-only"}>{label}</span>
              <span :if={tab == "game"} class="phone-only">{gettext("Result")}</span>
              <span :if={tab == "debug"} class="tab-badge mono">{@debug_log_count}</span>
            </button>
          </div>

          <div id="pane-moves" class={["stack tab-pane", @tab != "moves" && "away"]} role="tabpanel">
            <div :if={@debug_on? and @board} id="debug-banner" class="debug-banner">
              <span class="debug-dot" aria-hidden="true"></span>
              <span class="mono">
                <span>{gettext("Debug active")}</span>
                ·
                <span>
                  {if @debug_proc, do: "#{@debug_proc.memory_kb} KB", else: gettext("stopped")}
                </span>
                · <span>{gettext("%{n} diff", n: length(@view.diff))}</span>
                · <span>{gettext("%{n} events", n: @debug_log_count)}</span>
              </span>
              <.button id="open-debug-tab" small type="button" phx-click="tab" phx-value-to="debug">
                {gettext("Open Debug Workbench")}
              </.button>
              <.button id="open-debug-page" small navigate={~p"/debug/#{@board.id}"}>
                {gettext("What it says")}
              </.button>
            </div>

            <.panel id="moves" title={gettext("Moves")}>
              <:actions>
                <span class="note">{gettext("%{n} played", n: length(@view.snap.plies))}</span>
                <b :if={@view.snap[:result]} id="game-result">{@view.snap.result}</b>
              </:actions>

              <p :if={@view.snap.plies == []} class="note">{gettext("No moves yet.")}</p>

              <div
                :if={@view.snap.plies != [] or @touches != []}
                id="move-list"
                class="moves"
                phx-hook=".MoveList"
                data-follow={to_string(@at == nil)}
                data-shown={to_string(@tab == "moves")}
              >
                <%= for {number, white, black} <- @view.rows do %>
                  <span class="num">{number}.</span>
                  <.ply ply={white} last={length(@view.snap.plies)} at={@at} />
                  <.ply ply={black} last={length(@view.snap.plies)} at={@at} />
                  <.touch_line :for={touch <- Map.get(@touch_rows, number, [])} touch={touch} />
                <% end %>
                <.touch_line :for={touch <- later_touches(@touch_rows, @view.rows)} touch={touch} />
              </div>

              <p :if={@touches != []} id="touches" class="note touch-why">
                {gettext(
                  "In blue: a piece picked up and returned to its square. The board cannot tell why, and does not see a touch without a lift."
                )}
              </p>

              <script :type={Phoenix.LiveView.ColocatedHook} name=".MoveList">
                // The move list: kept at its end while the game is followed, at
                // the move being looked at otherwise - and the keys that step
                // through it. Keys typed into a field are that field's.
                const KEYS = {ArrowLeft: "back", ArrowRight: "forward", Home: "start", End: "live"}

                export default {
                  mounted() {
                    this.onKey = (event) => {
                      if (event.defaultPrevented || event.altKey || event.ctrlKey || event.metaKey) return
                      const el = event.target
                      if (el && (el.isContentEditable || /^(INPUT|SELECT|TEXTAREA)$/.test(el.tagName || ""))) return
                      const to = KEYS[event.key]
                      if (!to) return
                      event.preventDefault()
                      this.pushEvent("nav", {to})
                    }
                    window.addEventListener("keydown", this.onKey)
                    this.place()
                  },
                  updated() { this.place() },
                  destroyed() { window.removeEventListener("keydown", this.onKey) },
                  place() {
                    const at = this.el.querySelector(".ply.at")
                    if (this.el.dataset.follow === "true" || !at) { this.el.scrollTop = this.el.scrollHeight; return }
                    // Inside the list only: scrollIntoView would move the page too.
                    const box = this.el.getBoundingClientRect()
                    const r = at.getBoundingClientRect()
                    if (r.top < box.top) this.el.scrollTop -= box.top - r.top + 4
                    else if (r.bottom > box.bottom) this.el.scrollTop += r.bottom - box.bottom + 4
                  }
                }
              </script>
            </.panel>

            <div
              :if={marked(@view.snap.plies, :guessed) > 0 and @choice == nil}
              id="guess-notice"
              class="alarm mark-guess"
              role="status"
            >
              <.icon name="warning" />
              <div>
                <b>{Words.marks(:guessed, marked(@view.snap.plies, :guessed))}</b>
                <p :if={several?(@view.snap.plies)} id="guess-why-several">
                  {gettext(
                    "More than one line of moves led to what the board showed. Alnasl took one and went on. Compare with a scoresheet when there is a moment."
                  )}
                </p>

                <p :if={!several?(@view.snap.plies)} id="guess-why-alone">
                  {gettext(
                    "One line of moves was found for what the board showed, and Alnasl cannot vouch for it: it could not rule out others, or it has more moves than the clock was pressed for. Compare with a scoresheet when there is a moment."
                  )}
                </p>

                <.button
                  id="review-guess"
                  small
                  phx-click="review"
                  phx-value-ply={first_marked(@view.snap.plies, :guessed)}
                  class="mt-3"
                >{gettext("Check them")}</.button>
              </div>
            </div>

            <div
              :for={{ply, number} <- rewritten(@view.snap.plies)}
              :if={@choice == nil}
              id={"rewritten-notice-#{number}"}
              class={["alarm", if(:guessed in ply.flags, do: "mark-guess", else: "mark-rec")]}
              role="status"
            >
              <.icon name="warning" />
              <div>
                <b>{Words.read_as(number, ply.read, ply.san)}</b>
                <p>
                  {gettext(
                    "A piece set down between two squares is read on one of them. A later move made no sense with it there, and does with it on the square beside."
                  )}
                </p>

                <.button
                  id={"review-rewritten-#{number}"}
                  small
                  phx-click="review"
                  phx-value-ply={number}
                  class="mt-3"
                >{gettext("Check it")}</.button>
              </div>
            </div>

            <div
              :if={marked(@view.snap.plies, :recovered) > 0}
              id="reconstructed-notice"
              class="note mark-rec"
            >
              <span class="flag rec">{Words.flag(:recovered)}</span> {Words.marks(
                :recovered,
                marked(@view.snap.plies, :recovered)
              )}: {gettext("not seen one by one, and only one line of moves fits.")}
            </div>

            <div
              :if={marked(@view.snap.plies, :memory) > 0}
              id="memory-notice"
              class="note"
            >
              <span class="flag plain">{Words.flag(:memory)}</span> {Words.marks(
                :memory,
                marked(@view.snap.plies, :memory)
              )}: {gettext(
                "nobody was reading the board when they were played; it wrote them down itself and they were read back when it came back."
              )}
            </div>
            <.choice :if={@choice} choice={@choice} line={@view.line} may_arbiter={@may_arbiter} />
          </div>

          <div id="pane-fix" class={["tab-pane", @tab != "fix" && "away"]} role="tabpanel">
            <.panel id="tools" title={gettext("Repair")}>
              <div class="tools">
                <div class="tool">
                  <b>{gettext("The board is right")}</b>
                  <p>
                    {gettext(
                      "Search deeper for the moves between the last certain position and what the board reads now."
                    )}
                  </p>

                  <.button :if={@may_arbiter} id="tool-resync" phx-click="resync">{gettext(
                    "Resync from here"
                  )}</.button>
                </div>

                <.play_tool
                  :if={@may_arbiter}
                  play={play(assigns)}
                  play_on={@play_on}
                  tap={@tap}
                  edit_ply={edit_ply(assigns)}
                  typed={form_params(@moves_form)["moves"]}
                />
                <div class="tool">
                  <b>{gettext("Type the moves")}</b>
                  <.form
                    :if={@may_arbiter}
                    for={@moves_form}
                    id="type-moves-form"
                    phx-change="typed_change"
                    phx-submit="type_moves"
                    class="stack"
                  >
                    <.input
                      field={@moves_form[:moves]}
                      id="typed-moves"
                      label={gettext("Moves to add, in order")}
                      placeholder="Nf3 Nc6 Bb5"
                      autocomplete="off"
                      spellcheck="false"
                    /> <.button id="tool-type" type="submit">{gettext("Add these moves")}</.button>
                  </.form>
                </div>

                <div class="tool" id="edit-tool" phx-hook=".GoTo">
                  <b>{gettext("Undo or change a move")}</b>
                  <script :type={Phoenix.LiveView.ColocatedHook} name=".GoTo">
                    // "Type the right moves" in the question above, "A move is
                    // missing before this" under an alarm: brought to the tool,
                    // with the cursor in its field.
                    export default {
                      mounted() {
                        this.handleEvent("alnasl:go", ({to}) => {
                          const target = document.getElementById(to) || this.el
                          target.scrollIntoView({block: "center"})
                          const field = target.querySelector("input[type=text], input:not([type])")
                          if (field) field.focus({preventScroll: true})
                        })
                      }
                    }
                  </script>

                  <.button
                    :if={@may_arbiter}
                    id="tool-undo"
                    phx-click="undo"
                    phx-value-plies={@view && length(@view.snap.plies)}
                    data-confirm={gettext("Take back the last move?")}
                  >{gettext("Undo last move")}</.button>
                  <.form
                    :if={@may_arbiter}
                    for={@edit_form}
                    id="edit-move-form"
                    phx-change="edit_change"
                    phx-submit="edit_move"
                    class="stack"
                  >
                    <div class="row">
                      <.input
                        field={@edit_form[:ply]}
                        id="edit-ply"
                        type="number"
                        min="1"
                        label={gettext("Move no. in list")}
                        class="mini"
                      />
                      <.input
                        field={@edit_form[:san]}
                        id="edit-san"
                        label={gettext("Should be")}
                        placeholder="Nbd2"
                        autocomplete="off"
                        spellcheck="false"
                      />
                    </div>
                    <.button id="tool-edit" type="submit">{gettext("Change that move")}</.button>
                  </.form>
                </div>

                <div :if={!@simple?} id="fen-tool" class="tool">
                  <b>{gettext("Start from a position")}</b>
                  <p>
                    {gettext(
                      "For a resumed game, or as a last resort. The moves so far are replaced."
                    )}
                  </p>

                  <.form
                    :if={@may_arbiter}
                    for={@fen_form}
                    id="set-fen-form"
                    phx-submit="set_fen"
                    class="stack"
                  >
                    <.input
                      field={@fen_form[:fen]}
                      id="fen-input"
                      label="FEN"
                      autocomplete="off"
                      spellcheck="false"
                      hint={
                        gettext(
                          "Taken from the board: a side may castle wherever its king and rook stand on their home squares, and the side to move is the one whose clock runs (White without a clock). Change the text if the game says otherwise."
                        )
                      }
                    />
                    <div class="row">
                      <.button
                        :if={@may_arbiter}
                        id="tool-fen-from-board"
                        type="button"
                        small
                        phx-click="use_board_fen"
                      >{gettext("Take it from the board")}</.button>
                      <.button
                        id="tool-fen"
                        type="submit"
                        data-confirm={gettext("Replace the game by this position?")}
                      >{gettext("Set position")}</.button>
                    </div>
                  </.form>
                </div>

                <div class="tool">
                  <b>{gettext("This board")}</b>
                  <.button
                    :if={@may_arbiter and !@simple? and !@view.snap[:paused]}
                    id="tool-pause"
                    phx-click="pause"
                    phx-value-paused="true"
                  >{gettext("Pause sending")}</.button>
                  <.button
                    :if={@may_arbiter and !@simple? and @view.snap[:paused]}
                    id="tool-resume"
                    variant="primary"
                    phx-click="pause"
                    phx-value-paused="false"
                  >{gettext("Resume sending")}</.button>
                  <.button :if={@may_arbiter} id="tool-flip" icon="flip" phx-click="flip">{gettext(
                    "Turn the board round"
                  )}</.button>
                  <%= if @view.snap[:player] && !@simple? do %>
                    <.button
                      :if={@may_arbiter and !@view.snap.player.paused?}
                      id="tool-sim-pause"
                      phx-click="player"
                      phx-value-do="pause"
                    >{gettext("Stop the simulated game")}</.button>
                    <.button
                      :if={@may_arbiter and @view.snap.player.paused?}
                      id="tool-sim-resume"
                      phx-click="player"
                      phx-value-do="resume"
                    >{gettext("Let the simulated game go on")}</.button>
                  <% end %>
                </div>
              </div>

              <p :if={@simple?} id="more-tools-note" class="note">
                {gettext(
                  "More repair tools (start from a position, pause sending) are part of the advanced features."
                )}
                <.button id="more-tools-switch" small phx-click="ui_mode" phx-value-mode="full">
                  {gettext("Show advanced features")}
                </.button>
              </p>
            </.panel>
          </div>

          <div
            :if={@board}
            id="pane-board"
            class={["stack tab-pane", @tab != "board" && "away"]}
            role="tabpanel"
          >
            <.panel id="board-settings-panel" title={gettext("Board settings & hardware")}>
              <:actions>
                <span class={["debug-pill", if(@view.snap.connected?, do: "ok", else: "bad")]}>
                  {if @view.snap.connected?, do: gettext("Connected"), else: gettext("Offline")}
                </span>
                <.button id="board-settings-all" small navigate={~p"/boards"}>
                  {gettext("All boards")}
                </.button>
              </:actions>

              <div class="board-settings-grid">
                <dl class="board-hw-specs">
                  <div>
                    <dt>{gettext("Driver")}</dt>
                    <dd class="mono">{Words.driver(@board.driver)}</dd>
                  </div>
                  <div>
                    <dt>{gettext("Port / address")}</dt>
                    <dd class="mono">
                      {@board.port || "—"}{if @view.snap[:address],
                        do:
                          " · 0x#{Integer.to_string(@view.snap.address, 16) |> String.pad_leading(4, "0")}",
                        else: ""}
                    </dd>
                  </div>
                  <div>
                    <dt>{gettext("Serial / firmware")}</dt>
                    <dd class="mono">
                      {@view.snap[:serial] || "—"} / {@view.snap[:firmware] || "—"}
                    </dd>
                  </div>
                  <div>
                    <dt>{gettext("Polls ok / missed")}</dt>
                    <dd class="mono">
                      {(@view.snap[:stats] && @view.snap.stats[:polls_ok]) || 0} / {(@view.snap[
                                                                                       :stats
                                                                                     ] &&
                                                                                       @view.snap.stats[
                                                                                         :polls_missed
                                                                                       ]) || 0}
                    </dd>
                  </div>
                  <div>
                    <dt>{gettext("Orientation")}</dt>
                    <dd class="mono">
                      {if @board.flipped, do: gettext("Flipped (180°)"), else: gettext("Standard")}
                    </dd>
                  </div>
                  <div>
                    <dt>{gettext("Last seen")}</dt>
                    <dd class="mono">
                      {if @view.snap[:last_seen], do: Words.time(@view.snap.last_seen), else: "—"}
                    </dd>
                  </div>
                </dl>

                <div :if={@may_arbiter} class="board-hw-actions">
                  <b>{gettext("Hardware controls")}</b>
                  <div class="row mt-2">
                    <.button
                      id="board-settings-toggle"
                      small
                      variant={if @board.enabled, do: nil, else: "primary"}
                      phx-click="board_toggle"
                    >
                      {if @board.enabled, do: gettext("Disconnect"), else: gettext("Connect")}
                    </.button>
                    <.button id="board-settings-flip" small icon="flip" phx-click="flip">
                      {gettext("Turn the board round")}
                    </.button>
                    <.button
                      :if={@view.snap[:clock]}
                      id="board-settings-clock"
                      small
                      phx-click="turn_clock"
                      data-confirm={
                        gettext(
                          "White's time shows on Black's side? The clock is read the other way round from now on, the times of the moves since it was last decided are swapped, and this board remembers it."
                        )
                      }
                    >
                      {gettext("Turn the clock round")}
                    </.button>
                    <.button
                      :if={!@view.snap[:paused]}
                      id="board-settings-pause"
                      small
                      phx-click="pause"
                      phx-value-paused="true"
                    >
                      {gettext("Pause sending")}
                    </.button>
                    <.button
                      :if={@view.snap[:paused]}
                      id="board-settings-resume"
                      small
                      variant="primary"
                      phx-click="pause"
                      phx-value-paused="false"
                    >
                      {gettext("Resume sending")}
                    </.button>
                    <.button id="board-settings-resync" small phx-click="resync">
                      {gettext("Resync from here")}
                    </.button>
                    <.button
                      :if={
                        Boards.local?() and not Alnasl.Accounts.server?() and
                          @board.driver in ["dgt_serial", "dgt_bus"]
                      }
                      id="board-settings-loop"
                      small
                      phx-click="board_read_as_loop"
                    >
                      {gettext("Read port as loop")}
                    </.button>
                  </div>
                </div>
              </div>

              <div :if={@may_arbiter} class="board-assign-forms mt-4">
                <.form
                  for={@board_rename_form}
                  id="board-rename-form"
                  phx-submit="board_rename"
                  class="board-inline-form"
                >
                  <.input
                    field={@board_rename_form[:name]}
                    id="board-rename-input"
                    label={gettext("Board name")}
                    maxlength="60"
                  />
                  <.button id="board-rename-save" small type="submit">
                    {gettext("Rename")}
                  </.button>
                </.form>

                <.form
                  for={@board_table_form}
                  id="board-table-form"
                  phx-submit="board_set_table"
                  class="board-inline-form"
                >
                  <.input
                    field={@board_table_form[:table_no]}
                    id="board-table-input"
                    type="number"
                    min="1"
                    max="9999"
                    label={gettext("Table number")}
                    hint={
                      gettext(
                        "Hall table sticker — automatically follows this table's pairing each round."
                      )
                    }
                    placeholder={gettext("none")}
                  />
                  <.button id="board-table-save" small type="submit">
                    {gettext("Set table")}
                  </.button>
                </.form>

                <.form
                  for={@board_link_form}
                  id="board-link-form"
                  phx-submit="board_relink"
                  class="board-inline-form"
                >
                  <.input
                    field={@board_link_form[:board_no]}
                    id="board-link-input"
                    type="number"
                    min="1"
                    max="9999"
                    label={gettext("Linked board number (round %{r})", r: @round)}
                    hint={
                      gettext(
                        "Override which round pairing this board records (normally matches its table)."
                      )
                    }
                  />
                  <.button id="board-link-save" small type="submit">
                    {gettext("Move to board")}
                  </.button>
                  <.button
                    id="board-unlink-btn"
                    small
                    type="button"
                    variant="danger"
                    phx-click="board_unlink"
                    data-confirm={gettext("Unlink this physical board from board %{n}?", n: @no)}
                  >
                    {gettext("Unlink")}
                  </.button>
                </.form>

                <div
                  :if={@relink_request}
                  id="relink-request"
                  class="callout"
                  role="alertdialog"
                >
                  <b>
                    {gettext("Board %{n} is already played on %{from}.",
                      n: @relink_request.board_no,
                      from: @relink_request.from
                    )}
                  </b>
                  <span>
                    {gettext("Move it to %{to}? %{from} is then linked to nothing.",
                      to: @relink_request.to,
                      from: @relink_request.from
                    )}
                  </span>
                  <div class="row">
                    <.button id="relink-confirm" small variant="primary" phx-click="relink_confirm">
                      {gettext("Move board %{n} here", n: @relink_request.board_no)}
                    </.button>
                    <.button id="relink-cancel" small phx-click="relink_cancel">
                      {gettext("Cancel")}
                    </.button>
                  </div>
                </div>

                <form
                  :if={@spare_boards != []}
                  id="board-replace-form"
                  phx-submit="board_replace"
                  class="board-inline-form"
                >
                  <div class="field">
                    <label for="board-replace-select">
                      {gettext("Replace with spare board")}
                    </label>
                    <select id="board-replace-select" name="replace[spare_id]" class="input">
                      <option value="">{gettext("choose spare board...")}</option>
                      <option :for={spare <- @spare_boards} value={spare.id}>
                        {spare.name}{if spare.board_no,
                          do: " (" <> gettext("board %{n}", n: spare.board_no) <> ")",
                          else: ""}
                      </option>
                    </select>
                    <p
                      :if={Enum.any?(@spare_boards, & &1.board_no)}
                      id="board-replace-note"
                      class="note"
                    >
                      {gettext(
                        "A board with a number in brackets is playing that board now, and will record nothing for it any more if you choose it."
                      )}
                    </p>
                  </div>
                  <.button
                    id="board-replace-submit"
                    small
                    type="submit"
                    variant="primary"
                    data-confirm={
                      gettext(
                        "Transfer this game, table number and settings to the chosen spare board and disable \"%{name}\"?",
                        name: @board.name
                      )
                    }
                  >
                    {gettext("Replace board")}
                  </.button>
                </form>
              </div>
            </.panel>
          </div>

          <div
            :if={@debug_on? and @board}
            id="pane-debug"
            class={["stack tab-pane", @tab != "debug" && "away"]}
            role="tabpanel"
          >
            <BoardDebugComponents.workbench
              board={@board}
              game={@game}
              view={@view}
              at={@at}
              proc={@debug_proc}
              tracker={@debug_tracker}
              outbox={@debug_outbox}
              log_count={@debug_log_count}
              debug_cat={@debug_cat}
              debug_level={@debug_level}
              debug_search={@debug_search}
              debug_expand_tech={@debug_expand_tech}
              debug_json={@debug_json}
              debug_timeline_mode={@debug_timeline_mode}
              debug_event_id={@debug_event_id}
              debug_event_ids={@debug_event_ids}
              debug_selected_event={@debug_selected_event}
              streams={@streams}
            />
          </div>

          <section id="finish" class="finish" aria-label={gettext("This game")}>
            <.panel
              id="pane-game"
              title={gettext("This game")}
              class={["tab-pane", @tab != "game" && "away"]}
            >
              <:actions>
                <span :if={length(@history) > 1} id="game-no" class="note">
                  {gettext("game %{n} on this board", n: @view.snap[:game_no] || length(@history))}
                </span>
              </:actions>

              <p :if={@site_url && !(@game && @game.local)} id="game-site" class="site-line">
                <.site_link id="game-site-link" href={@site_url}>
                  {gettext("This game on the results site")}
                </.site_link>
              </p>

              <p :if={@site_why} id="game-site-none" class="note">
                {no_site_reason(@site_why)}
              </p>

              <div :if={@may_arbiter and @view.snap[:game_status] != "finished"} class="row">
                <.button
                  id="result-none"
                  phx-click="result"
                  phx-value-result="*"
                  data-confirm={gettext("Close this game without a result?")}
                >
                  {gettext("No result")}
                </.button>
              </div>

              <p class="note">
                {gettext(
                  "Sent to the results site as provisional; the published result comes from the pairing program."
                )}
              </p>

              <div class="row mt-3">
                <.button
                  :if={(@may_arbiter and @board) && @new_kind}
                  id="new-game"
                  variant={
                    if @view.snap[:game_status] == "finished" and @new_kind == :replace,
                      do: "primary"
                  }
                  phx-click="new_game"
                  phx-value-kind={@new_kind}
                  data-confirm={
                    Words.new_game_confirm(@new_kind, @view.snap[:game_status] == "finished")
                  }
                >
                  {if @new_kind == :replace,
                    do: gettext("New game on this board"),
                    else: gettext("An extra game: it stays in Alnasl")}
                </.button>

                <.button
                  :if={@may_arbiter and (@board && @new_kind == :extra && @paired?)}
                  id="new-game-replace"
                  phx-click="new_game"
                  phx-value-kind="replace"
                  data-confirm={
                    Words.new_game_confirm(:replace_decided, @view.snap[:game_status] == "finished")
                  }
                >{gettext("It replaces the game of the pairing")}</.button>
                <.button
                  :if={@may_arbiter and @view.snap[:game_status] == "finished"}
                  id="tool-reopen"
                  phx-click="reopen"
                >{gettext("Reopen the game")}</.button>
                <.button
                  :if={@game && @may_owner}
                  id="delete-game"
                  variant="danger"
                  phx-click="delete_game"
                  disabled={reading?(assigns)}
                  data-confirm={delete_game_question(@game)}
                >{gettext("Delete this game")}</.button>
              </div>

              <p :if={@game && reading?(assigns)} id="delete-game-why" class="note">
                {gettext("To delete this game, disconnect its board first.")}
              </p>

              <.form
                :if={@may_arbiter and @tournament.kind == "local"}
                for={@names_form}
                id="names-form"
                phx-submit="save_names"
                class="stack mt-5"
              >
                <b>{gettext("Players")}</b>
                <div class="form-grid">
                  <.input field={@names_form[:white]} id="names-white" label={gettext("White")} />
                  <.input field={@names_form[:black]} id="names-black" label={gettext("Black")} />
                </div>

                <p class="note">
                  {gettext(
                    "This tournament has no pairing program to ask: say here who plays, or attach a PGN that says it."
                  )}
                </p>

                <div class="row">
                  <.button id="save-names" type="submit">{gettext("Save the names")}</.button>
                </div>
              </.form>

              <div :if={length(@history) > 1} id="games-here" class="games-here">
                <b>{gettext("Games on this board this round")}</b>
                <ol>
                  <li :for={game <- @history} id={"game-here-#{game.game_no}"}>
                    <span>{gettext("Game %{n}", n: game.game_no)}</span>
                    <span>{game.result || gettext("in play")}</span>
                    <span class="note">
                      {gettext("%{n} played", n: length(Games.sans(game)))}
                    </span>

                    <span id={"game-here-where-#{game.game_no}"} class="note">
                      {if game.local,
                        do: gettext("stays in Alnasl"),
                        else: gettext("is the one that leaves Alnasl")}
                    </span>

                    <.link
                      id={"game-here-pgn-#{game.game_no}"}
                      href={Scope.game_file(@tid, @round, @no, game.game_no)}
                      download
                    >PGN</.link>
                  </li>
                </ol>

                <p class="note">
                  {gettext(
                    "One game of a board goes to the results site, to Lichess and to the pairing program: they know a game by its round and board, or by its pairing. The others are kept here."
                  )}
                </p>
              </div>
            </.panel>

            <div
              :if={@may_arbiter or @view.snap[:game_status] == "finished"}
              id="result-bar"
              class="result-bar"
              role="group"
              aria-label={gettext("Result")}
            >
              <p :if={@view.snap[:game_status] == "finished"} id="finish-done">
                <b>{finished_word(@view.snap[:result])}</b>
              </p>

              <p :if={@view.snap[:official]} id="official-result" class="note">
                {gettext(
                  "The result in OpenPairings: %{result}. It closed the game here: the board is no longer read for it, and nothing it shows now changes it. It is changed in OpenPairings; taken away there, the game is open here again.",
                  result: @view.snap[:official]
                )}
              </p>

              <b :if={@may_arbiter and !@view.snap[:official]} class="result-what">
                {if @view.snap[:game_status] == "finished",
                  do: gettext("Change the result"),
                  else: gettext("Finish game")}
              </b>

              <div :if={@may_arbiter and !@view.snap[:official]} class="row finish-row">
                <.button
                  :for={{result, shown} <- [{"1-0", "1-0"}, {"1/2-1/2", "½-½"}, {"0-1", "0-1"}]}
                  id={"result-#{String.replace(result, "/", "")}"}
                  phx-click="result"
                  phx-value-result={result}
                  data-confirm={result_question(@view.snap[:game_status], @no, shown)}
                >
                  {shown}
                </.button>
              </div>
            </div>
          </section>
        </div>
      </div>
    </Layouts.app>
    """
  end

  attr :touch, :any, required: true

  defp touch_line(assigns) do
    ~H"""
    <span id={"touch-#{@touch.first.id}"} class="move-touch touch">
      <time datetime={DateTime.to_iso8601(@touch.first.at)}>{Words.time(@touch.first.at)}</time> {Words.touches(
        @touch
      )}
    </span>
    """
  end

  attr :ply, :any, required: true
  attr :last, :integer, required: true
  attr :at, :any, default: nil

  defp ply(%{ply: nil} = assigns) do
    ~H"""
    <span class="ply"></span>
    """
  end

  defp ply(assigns) do
    {ply, index} = assigns.ply
    # `:unseen` is said once, above the board, not beside every move made
    # while it lasted.
    assigns =
      assign(assigns,
        move: ply,
        index: index,
        # `:alone` and `:rewritten` are said in words: the notice, and
        # "read as d3" beside the move.
        flags: ply.flags -- [:long_gap, :unseen, :alone, :rewritten],
        mark: Enum.find([:guessed, :recovered, :took_unseen], &(&1 in ply.flags)),
        read: if(:rewritten in ply.flags, do: ply[:read])
      )

    ~H"""
    <button
      id={"ply-#{@index}"}
      type="button"
      class={[
        "ply",
        @index == @last && "last",
        @index == @at && "at",
        @flags != [] && "flagged",
        @mark == :guessed && "guess",
        @mark in [:recovered, :took_unseen] && "rec"
      ]}
      phx-click="goto"
      phx-value-ply={@index}
      aria-current={if @index == (@at || @last), do: "true"}
    >
      <.figurine san={@move.san} />
      <span
        :for={flag <- @flags}
        class={[
          "flag",
          flag == :guessed && "guess",
          flag == :recovered && "rec",
          flag == :memory && "plain"
        ]}
      >{Words.flag(flag)}</span>
      <span
        :if={@read}
        id={"ply-read-#{@index}"}
        class={["flag", if(@mark == :guessed, do: "guess", else: "rec")]}
      >{gettext("read as %{san}", san: @read)}</span>
    </button>
    """
  end

  # A result is one tap from every phone in the hall: it asks first.
  defp result_question("finished", no, result),
    do: gettext("Board %{n}: change the result to %{r}?", n: no, r: result)

  defp result_question(_live, no, result),
    do: gettext("Board %{n}: finish the game as %{r}?", n: no, r: result)

  defp finished_word("*"), do: gettext("Closed without a result")
  defp finished_word(nil), do: gettext("Finished")
  defp finished_word(result), do: gettext("Finished: %{r}", r: result)

  defp marked(plies, mark), do: Enum.count(plies, &(mark in &1.flags))

  # Guessed because several lines fit - or (not) because the one line found
  # cannot be vouched for.
  defp several?(plies),
    do: Enum.any?(plies, &(:guessed in &1.flags and :alone not in &1.flags))

  defp rewritten(plies) do
    for {ply, number} <- Enum.with_index(plies, 1),
        :rewritten in ply.flags and is_binary(ply[:read]),
        do: {ply, number}
  end

  defp first_marked(plies, mark),
    do: (Enum.find_index(plies, &(mark in &1.flags)) || 0) + 1

  # The question about guessed moves: the position before them, the
  # position after, and one move at a time.
  attr :choice, :map, required: true
  attr :line, :list, required: true
  attr :may_arbiter, :boolean, default: false

  defp choice(assigns) do
    %{alt: alt, picked: picked} = assigns.choice
    ask = Choice.ask(alt, picked)
    before = alt.fen |> Position.from_fen() |> Position.to_text()

    after_them =
      case Enum.at(assigns.line, alt.to) do
        {position, _squares} -> position
        nil -> nil
      end

    assigns =
      assign(assigns,
        alt: alt,
        ask: ask,
        picked: picked,
        before: before,
        after_them: after_them,
        total: length(alt.options),
        # The marked moves are the last of the game: they can be taken back.
        last?: alt.to == length(assigns.line) - 1
      )

    ~H"""
    <.panel id="choice" title={gettext("Which moves were played?")}>
      <p :if={@alt[:read]} id="choice-read" class="note">
        <b>{Words.read_as(
          elem(@alt.read, 0),
          elem(@alt.read, 1),
          Enum.at(@alt.current, elem(@alt.read, 0) - @alt.from)
        )}</b>
      </p>

      <p :if={@total > 1} id="choice-what" class="note">
        {gettext(
          "Moves %{from} to %{to} in the list: %{n} lines of moves lead from the first board to the second. One question at a time; moves that every line has are not asked about.",
          from: @alt.from,
          to: @alt.to,
          n: @total
        )}
      </p>

      <div :if={@total == 1} id="choice-none">
        <b>{gettext("No other line of the same moves fits what the board showed.")}</b>
        <p class="note">
          {gettext(
            "Moves %{from} to %{to} in the list are the only way Alnasl can find from the first board to the second. If the scoresheet says otherwise, a move before them was not what Alnasl has, or a move was made that the rules do not allow. Keep them (they become yours, and lose their mark), take them back, or type what was played.",
            from: @alt.from,
            to: @alt.to
          )}
        </p>
      </div>

      <div class="choice-ends">
        <figure>
          <figcaption>{gettext("Before them")}</figcaption>

          <.board
            id="choice-before"
            position={@before}
            label={gettext("The position before those moves")}
          />
        </figure>

        <figure>
          <figcaption>{gettext("After them")}</figcaption>

          <.board
            id="choice-after"
            position={@after_them}
            label={gettext("The position after those moves")}
          />
        </figure>
      </div>

      <p :if={@ask.settled != []} id="choice-settled" class="choice-line">
        <span class="note">{gettext("So far")}:</span>
        <span :for={san <- @ask.settled} class="choice-san"><.figurine san={san} /></span>
      </p>

      <div :if={@ask.line == nil} id="choice-question">
        <b id="choice-ask">
          {if @ask.white?,
            do:
              gettext("Move %{n} in the list, White: which was it?",
                n: @ask.number
              ),
            else:
              gettext("Move %{n} in the list, Black: which was it?",
                n: @ask.number
              )}
        </b>

        <figure id="choice-arrows-figure" class="choice-arrows">
          <figcaption>
            {gettext(
              "Each arrow is one of the moves it can have been, numbered as in the list below; the solid one is the likeliest. Tap an arrow or a move to answer."
            )}
          </figcaption>

          <.board
            id="choice-arrows"
            position={@ask.before}
            label={gettext("The position before this move, with an arrow for each move it can be")}
          >
            <.arrow
              :for={arrow <- arrows(@ask.options)}
              id={"choice-arrow-#{arrow.index}"}
              from={arrow.from}
              to={arrow.to}
              n={arrow.index + 1}
              tone={rem(arrow.index, 6)}
              primary={arrow.index == 0}
              nudge={arrow.nudge}
              shift={arrow.shift}
              event="pick"
              san={arrow.option.san}
              label={"#{arrow.index + 1}: #{arrow.option.san}"}
            />
          </.board>
        </figure>

        <div class="choice-options">
          <button
            :for={{option, index} <- Enum.with_index(@ask.options)}
            id={"choice-option-#{index}"}
            type="button"
            class={["choice-option", option.standing? && "standing"]}
            phx-click="pick"
            phx-value-san={option.san}
          >
            <span class={["arrow-key", "tone-#{rem(index, 6)}"]} aria-hidden="true">
              {index + 1}
            </span>

            <.board
              position={option.position}
              last={option.squares}
              label={gettext("The board after %{move}", move: option.san)}
            /> <span class="choice-san"><.figurine san={option.san} /></span>
            <span :if={option.standing?} class="flag plain">{gettext("as it stands")}</span>
            <span class="note">
              {ngettext("%{count} line left", "%{count} lines left", option.left)}
            </span>
          </button>
        </div>
      </div>

      <div :if={@ask.line} id="choice-answer">
        <b :if={@total > 1}>{gettext("That leaves one line:")}</b>
        <p class="choice-line">
          <span
            :for={{san, changed?} <- Enum.zip(@ask.line, @ask.changed)}
            class={["choice-san", changed? && "changed"]}
          ><.figurine san={san} /></span>
        </p>

        <p :if={Enum.any?(@ask.changed)} class="note">
          {gettext("The outlined moves differ from the game as it stands.")}
        </p>
      </div>

      <div class="row choice-actions mt-4">
        <.button
          :if={@may_arbiter and (@ask.line && @total > 1)}
          id="choice-apply"
          variant="primary"
          phx-click="choice_apply"
        >
          {gettext("Use this line")}
        </.button>

        <.button
          :if={@may_arbiter}
          id="choice-keep"
          variant={if @ask.line && @total > 1, do: nil, else: "primary"}
          phx-click="choice_keep"
        >
          {gettext("Keep it as it stands")}
        </.button>

        <.button
          :if={@may_arbiter and (@total == 1 and @last?)}
          id="choice-undo"
          phx-click="choice_undo"
          data-confirm={gettext("Take these moves back?")}
        >
          {gettext("Take them back")}
        </.button>

        <.button :if={@may_arbiter and @total == 1} id="choice-type" phx-click="choice_type">
          {gettext("Type the right moves")}
        </.button>

        <.button :if={@picked != []} id="choice-back" phx-click="choice_back">
          {gettext("One question back")}
        </.button>

        <.button id="choice-close" variant="ghost" phx-click="choice_close">
          {gettext("Not now")}
        </.button>
      </div>
    </.panel>
    """
  end

  # The board the arbiter plays a move on instead of typing it: a tap on a
  # piece, a tap on where it goes. Adding fills "Moves to add"; changing
  # fills "Should be". Either is then done with the button under it, the
  # same as typed - nothing reaches the game on a tap alone.
  attr :play, :map, required: true
  attr :play_on, :atom, required: true
  attr :tap, :map, required: true
  attr :edit_ply, :any, default: nil
  attr :typed, :string, default: nil

  defp play_tool(assigns) do
    %{play: play, tap: tap} = assigns
    fen = play.fen
    turn = Tap.turn(fen)

    assigns =
      assign(assigns,
        fen: fen,
        position: fen_text(fen),
        targets: Tap.targets(tap, fen),
        turn: turn,
        colour: if(turn == :b, do: "b", else: "w"),
        words: typed_words(assigns.typed)
      )

    ~H"""
    <div id="play-tool" class="tool play-tool">
      <b>{gettext("Play the moves on the board")}</b>
      <div class="seg play-seg" role="group" aria-label={gettext("What the taps do")}>
        <button
          id="play-on-append"
          type="button"
          aria-pressed={to_string(@play_on == :append)}
          phx-click="play_on"
          phx-value-on="append"
        >{gettext("Add moves at the end")}</button>
        <button
          id="play-on-edit"
          type="button"
          aria-pressed={to_string(@play_on == :edit)}
          disabled={@edit_ply == nil}
          phx-click="play_on"
          phx-value-on="edit"
        >
          {if @edit_ply,
            do: gettext("Change move %{n}", n: @edit_ply),
            else: gettext("Change a move")}
        </button>
      </div>

      <p :if={@play_on == :edit and @edit_ply == nil} id="play-no-ply">
        {gettext("Give the number of the move under \"Undo or change a move\" first.")}
      </p>

      <p :if={@fen}>
        {cond do
          @play_on == :edit ->
            gettext("Tap the piece that moved, then where it went: it becomes move %{n}.",
              n: @edit_ply
            )

          @turn == :b ->
            gettext("Black to move. Tap a piece, then where it goes.")

          true ->
            gettext("White to move. Tap a piece, then where it goes.")
        end}
      </p>

      <div :if={@fen} class="play-board">
        <.board
          id="play-board"
          class="tappable"
          position={@position}
          last={@play.last}
          label={gettext("The board to play the moves on")}
        >
          <rect
            :if={@tap.selected}
            x={rem(@tap.selected, 8)}
            y={div(@tap.selected, 8)}
            width="1"
            height="1"
            class="tap-sel"
          />
          <%= for {square, capture?} <- @targets do %>
            <circle
              :if={!capture?}
              cx={rem(square, 8) + 0.5}
              cy={div(square, 8) + 0.5}
              r="0.16"
              class="tap-dot"
            />
            <circle
              :if={capture?}
              cx={rem(square, 8) + 0.5}
              cy={div(square, 8) + 0.5}
              r="0.44"
              class="tap-ring"
            />
          <% end %>

          <rect
            :for={square <- 0..63}
            id={"play-#{Chess.name(square)}"}
            x={rem(square, 8)}
            y={div(square, 8)}
            width="1"
            height="1"
            class="tap-hit"
            phx-click="tap"
            phx-value-sq={square}
          />
        </.board>
      </div>

      <div :if={@tap.promo} id="play-promo" class="promo-pick" role="group">
        <span>{gettext("Promote to")}</span>
        <button
          :for={{letter, name} <- promo_pieces()}
          id={"play-promo-#{letter}"}
          type="button"
          class="promo-piece"
          aria-label={name}
          title={name}
          phx-click="promote"
          phx-value-piece={letter}
        >
          <svg viewBox="0 0 1 1" aria-hidden="true">
            <use href={"/pieces/cburnett.svg#" <> @colour <> String.upcase(letter)} />
          </svg>
        </button>
      </div>

      <p :if={@tap.note} id="play-note" class="play-note" role="status">
        {tap_note(@tap.note)}
      </p>

      <p :if={@play.stopped} id="play-stopped" class="play-note" role="status">
        {gettext("\"%{move}\" in the field is not legal there; the board shows the moves before it.",
          move: @play.stopped
        )}
      </p>

      <div class="row">
        <.button
          :if={@play_on == :append and @words != []}
          id="play-commit"
          variant="primary"
          phx-click="play_commit"
        >{ngettext("Add this move", "Add these %{count} moves", length(@words))}</.button>
        <.button
          :if={@play_on == :edit and @play.last}
          id="play-commit"
          variant="primary"
          phx-click="play_commit"
        >{gettext("Change that move")}</.button>
        <.button
          :if={@play_on == :append and @words != []}
          id="play-back"
          phx-click="play_back"
        >{gettext("One move back")}</.button>
      </div>
    </div>
    """
  end

  defp promo_pieces do
    [
      {"q", gettext("Queen")},
      {"r", gettext("Rook")},
      {"b", gettext("Bishop")},
      {"n", gettext("Knight")}
    ]
  end

  defp tap_note(:empty), do: gettext("Nothing stands there. Tap a piece of the side to move.")
  defp tap_note(:theirs), do: gettext("That piece is not the side to move.")
  defp tap_note(:stuck), do: gettext("That piece has no legal move.")
  defp tap_note(:illegal), do: gettext("That is not a legal move. Nothing was added.")
  defp tap_note(_other), do: gettext("There is no position to play in.")

  # The candidates of a question as arrows on one board: numbered as in the
  # list, coloured, the likeliest solid and on top. The same piece's moves
  # along one line (d3 and d4) are set side by side, or the longer hides
  # the shorter; two numbers that would sit on each other are pushed apart.
  defp arrows(options) do
    indexed =
      for {option, index} <- Enum.with_index(options), match?({_, _}, option.squares) do
        {from, to} = option.squares
        %{option: option, index: index, from: from, to: to}
      end

    shifts =
      indexed
      |> Enum.group_by(&{&1.from, direction(&1.from, &1.to)})
      |> Enum.flat_map(fn {_line, along} ->
        count = length(along)

        along
        |> Enum.sort_by(& &1.index)
        |> Enum.with_index()
        |> Enum.map(fn {arrow, i} -> {arrow.index, (i - (count - 1) / 2) * 0.34} end)
      end)
      |> Map.new()

    {placed, _points} =
      Enum.map_reduce(indexed, [], fn arrow, taken ->
        arrow = Map.put(arrow, :shift, shifts[arrow.index] * 1.0)
        {x, y} = arrow_label_point(arrow.from, arrow.to, arrow.shift)
        crowded = Enum.count(taken, fn {tx, ty} -> abs(tx - x) < 0.5 and abs(ty - y) < 0.5 end)

        nudge =
          if crowded == 0,
            do: 0.0,
            else: 0.5 * crowded * if(rem(crowded, 2) == 1, do: 1, else: -1)

        {Map.put(arrow, :nudge, nudge), [{x, y} | taken]}
      end)

    # The likeliest is drawn last, so it is on top.
    Enum.sort_by(placed, &(-&1.index))
  end

  # Which way a move goes, reduced: e2-e3 and e2-e4 go the same way.
  defp direction(from, to) do
    {dx, dy} = {rem(to, 8) - rem(from, 8), div(to, 8) - div(from, 8)}
    g = max(Integer.gcd(dx, dy), 1)
    {div(dx, g), div(dy, g)}
  end

  # What is wrong with the start: a setup mistake by name when there is
  # one, else what differs from it.
  defp start_findings(%{wrong_start: [_ | _] = findings}), do: findings
  defp start_findings(snap), do: snap[:problems] || []

  # The confirm dialog says what is unusual about the start, and how the
  # box will read it.
  defp start_here_confirm(findings) do
    unusual = findings |> Enum.take(3) |> Enum.map_join(" ", &Words.problem/1)

    more =
      if length(findings) > 3, do: " " <> gettext("...and %{n} more", n: length(findings) - 3)

    gettext(
      "This is not the starting position: %{unusual}%{more} Start the game from it anyway, White to move? The half of the clock that runs from then on is White's.",
      unusual: unusual,
      more: more || ""
    )
  end

  # What the sentence under the state is about: for a clock alarm the side
  # that runs.
  defp help_detail(%{status: :clock_alarm} = snap), do: snap[:clock_alarm]

  # A game that starts from a position of its own is not waiting for "the
  # starting position".
  defp help_detail(%{status: :waiting_start, standard_start?: false} = snap),
    do: {:own_start, snap[:detail]}

  defp help_detail(snap), do: snap[:detail]

  # What the board shows may be one move too late: one before it was not read.
  defp missing_move?({kind, _what}) when kind in [:out_of_turn, :illegal], do: true
  defp missing_move?(_detail), do: false

  attr :state, :atom, required: true
  attr :detail, :any, default: nil
  attr :may_arbiter, :boolean, default: false

  defp help_box(assigns) do
    {headline, text} = Words.state_help(assigns.state, assigns.detail)
    assigns = assign(assigns, headline: headline, text: text)

    ~H"""
    <div
      :if={
        @headline &&
          @state in [:out_of_sync, :wrong_start, :no_signal, :recovered, :clock_alarm, :clock_lost]
      }
      id="state-help"
      class={["alarm", @state == :recovered && "warn"]}
      role={if @state == :recovered, do: "status", else: "alert"}
    >
      <.icon name={if @state == :recovered, do: "warning", else: "error"} />
      <div>
        <b>{@headline}</b>
        <p>{@text}</p>

        <div
          :if={@may_arbiter and (missing_move?(@detail) or @state == :out_of_sync)}
          class="row mt-3"
        >
          <.button
            :if={missing_move?(@detail)}
            id="alarm-missing-move"
            variant="primary"
            phx-click="missing_move"
          >{gettext("A move is missing before this")}</.button>
          <.button :if={@state == :out_of_sync} id="alarm-resync" phx-click="resync">
            {gettext("The board is right")}
          </.button>
        </div>
      </div>
    </div>

    <p
      :if={
        @headline &&
          @state not in [
            :out_of_sync,
            :wrong_start,
            :no_signal,
            :recovered,
            :clock_alarm,
            :clock_lost
          ]
      }
      id="state-help"
      class="note"
    >
      <b>{@headline}{if not String.ends_with?(@headline, "?"), do: "."}</b> {@text}
      <.button
        :if={@may_arbiter and @state == :settling and @detail == :analysis}
        id="analysis-ended"
        small
        phx-click="analysis_ended"
      >{gettext("The game ended here")}</.button>
    </p>
    """
  end
end
