defmodule AlnaslWeb.PhoneActions do
  @moduledoc """
  What the phone API changes. Each action is a button of the web interface
  and goes the same way: the same function of `Alnasl`, the same permission
  (`AlnaslWeb.Permit.allowed?/5`, asked about the page and the event of that
  button), the same sentence afterwards.

  Answers: `{:ok, map}`, or `{:error, reason}` where reason is an atom,
  `{code, sentence}` or `{:occupied, name_of_the_other_board}`.
  """

  use Gettext, backend: AlnaslWeb.Gettext

  alias Alnasl.{Boards, Finder, Games, Halls, Loops, OpenPairings, Placements}
  alias Alnasl.{Seating, Tables, Tournaments}
  alias AlnaslWeb.{BoardsLive, GameLive, LinkWords, Permit, RoundLive, SetupLive, WalkLive}

  import AlnaslWeb.PhoneState, only: [int: 1, here: 1]

  alias AlnaslWeb.PhoneState

  @undo_salt "phone undo"
  @undo_age 3600

  # The web's event behind each board action: what may do the one may do
  # the other.
  @board_events %{
    "link" => {BoardsLive, "link"},
    "unlink" => {BoardsLive, "link"},
    "table" => {BoardsLive, "table"},
    "rename" => {BoardsLive, "rename"},
    "enable" => {BoardsLive, "toggle"},
    "restart" => {BoardsLive, "toggle"},
    "flip" => {BoardsLive, "flip"},
    "back_to_table" => {BoardsLive, "back_to_table"},
    "read_as_loop" => {BoardsLive, "read_as_loop"},
    "delete" => {BoardsLive, "delete"}
  }

  # Needing the game of a board that is being read.
  @reading ~w(resync undo type_moves edit_move start_from_board set_fen dismiss_missing
              turn_clock missing_ack play_without new_game pause reopen draft choose)
  # About the game on the board's pairing, read or not.
  @game ~w(result end_here put_back adopt_pairing set_aside send_this)

  # --- one board ---------------------------------------------------------------

  def board(scope, id, action, params) do
    with %{} = board <- PhoneState.find_board(scope, id) || {:error, :not_found},
         :ok <- allowed_board(scope, board, action),
         :ok <- same_game(board, action, params) do
      run(action, board, scope, params)
    end
  end

  defp allowed_board(scope, board, action) when is_map_key(@board_events, action) do
    {view, event} = @board_events[action]
    allowed(scope, view, event, %{"board_id" => board.id}, %{})
  end

  defp allowed_board(scope, board, action) when action in @reading or action in @game do
    tournament = Tournaments.get(board.tournament_id)

    assigns = %{
      tournament: tournament || Tournaments.default(),
      no: board.board_no
    }

    allowed(scope, GameLive, action, %{"board_id" => board.id}, assigns)
  end

  defp allowed_board(_scope, _board, _action), do: {:error, :not_found}

  defp allowed(scope, view, event, params, assigns) do
    if Permit.allowed?(scope, view, event, params, assigns),
      do: :ok,
      else: {:error, :forbidden}
  end

  # The phone says which game it was looking at; the hall may have moved on
  # since, and a repair meant for one game is not for the next.
  defp same_game(board, action, %{"game_no" => game_no})
       when (action in @reading or action in @game) and is_integer(game_no) do
    case current(board) do
      %{game_no: ^game_no} -> :ok
      _other -> {:error, {:changed, changed()}}
    end
  end

  defp same_game(_board, _action, _params), do: :ok

  defp current(%{round: round, board_no: no} = board) when is_integer(round) and is_integer(no),
    do: Games.current(board.tournament_id, round, no)

  defp current(_unlinked), do: nil

  # --- linking, numbering, the board itself ------------------------------------

  defp run("link", board, _scope, %{"board_no" => no} = params)
       when is_integer(no) and no in 1..9999 do
    tournament = Tournaments.get(board.tournament_id)
    round = params["round"] || (tournament && tournament.round)

    cond do
      not (is_integer(round) and round in 1..999) ->
        {:error, :bad_args}

      other = occupant(board, round, no) ->
        # As the web asks first: a board number is not taken from another
        # table without being told to.
        if params["move"] == true,
          do: link(board, round, no),
          else: {:error, {:occupied, other.name}}

      true ->
        link(board, round, no)
    end
  end

  defp run("unlink", board, _scope, _params), do: updated(Boards.unlink(board))

  defp run("table", board, _scope, %{"table_no" => nil}) do
    if board.table_no, do: Tables.set_table(board, nil)
    ok()
  end

  defp run("table", board, _scope, %{"table_no" => number})
       when is_integer(number) and number in 1..9999 do
    before = Map.new(Boards.list(), &{&1.id, &1})
    Tables.set_table(board, number)

    lines =
      for other <- Boards.list(),
          other.id != board.id,
          was = before[other.id],
          line <- side_effects(was, other, number),
          do: line

    if lines == [], do: ok(), else: ok(Enum.join(lines, " "))
  end

  defp run("rename", board, _scope, %{"name" => name}) when is_binary(name) do
    name = String.trim(name)

    cond do
      name == "" or String.length(name) > 60 ->
        {:error, {:refused, gettext("A board's name is one to 60 characters.")}}

      name == board.name ->
        ok()

      true ->
        updated(Boards.update(board, %{name: name}))
    end
  end

  defp run("enable", board, _scope, %{"on" => on}) when is_boolean(on) do
    updated(if on, do: Boards.connect(board), else: Boards.disconnect(board))
  end

  defp run("restart", %{enabled: false}, _scope, _params), do: {:error, not_running()}

  defp run("restart", board, _scope, _params) do
    case Boards.restart(board) do
      {:ok, _pid} -> ok()
      _other -> {:error, not_running()}
    end
  end

  defp run("flip", board, _scope, _params) do
    case Boards.flip(board, not board.flipped) do
      :ok -> ok(gettext("The board is now read the other way up."))
      _not_running -> {:error, {:not_running, gettext("Connect the board first.")}}
    end
  end

  defp run("back_to_table", board, _scope, _params) do
    Tables.clear_remap(board)
    ok()
  end

  defp run("read_as_loop", board, _scope, _params) do
    case Loops.read_as_loop(board) do
      {:ok, _boards} ->
        ok()

      {:error, :not_a_loop} ->
        {:error,
         {:refused,
          gettext("Only one board answers on that port now. It is read as one board again.")}}

      {:error, _reason} ->
        {:error, {:refused, gettext("The port could not be opened. Try again in a moment.")}}
    end
  end

  defp run("delete", board, _scope, _params) do
    Alnasl.Bridges.forget_board(board)
    Boards.delete(board)
    ok(gettext("\"%{name}\" removed. Its game is kept.", name: board.name))
  end

  # --- the repair tools --------------------------------------------------------

  defp run("resync", board, _scope, _params) do
    case Boards.resync(board.id, 6) do
      {:ok, {:accepted, sans}} ->
        ok(gettext("Found and added: %{moves}", moves: Enum.join(sans, " ")))

      {:ok, {:guessed, sans, others}} ->
        ok(
          gettext(
            "Added: %{moves}. %{n} other line(s) lead to the same board, so these are marked as a guess - check them.",
            moves: Enum.join(sans, " "),
            n: others
          )
        )

      {:ok, {:rejected, sans}} ->
        refused(
          gettext(
            "The board still shows the moves you took back (%{moves}), and nothing else leads to what it reads. Put the pieces right, type the moves, or set the position.",
            moves: Enum.join(sans, " ")
          )
        )

      {:ok, :none} ->
        refused(
          gettext(
            "No sequence of up to 6 moves leads to what the board reads. Type the moves, or set the position."
          )
        )

      {:ok, :budget} ->
        refused(
          gettext(
            "The search took too long and was stopped. Type the moves, or set the position."
          )
        )

      other ->
        failed(other)
    end
  end

  defp run("undo", board, _scope, _params) do
    board.id
    |> Boards.undo()
    |> done(
      gettext("The last move was taken back. The board is read again when it next changes.")
    )
  end

  defp run("type_moves", board, _scope, %{"moves" => text}) when is_binary(text) do
    sans =
      text |> String.replace(~r/\d+\.+/, " ") |> String.split(~r/[\s,]+/, trim: true)

    if sans == [] do
      refused(gettext("Type one or more moves, like: Nf3 Nc6 Bb5"))
    else
      case Boards.append(board.id, sans) do
        :ok ->
          ok(gettext("%{n} move(s) added.", n: length(sans)))

        {:error, {index, _message}} ->
          refused(
            gettext("\"%{move}\" is not a legal move there. Nothing was added.",
              move: Enum.at(sans, index - 1)
            )
          )

        other ->
          failed(other)
      end
    end
  end

  defp run("edit_move", board, _scope, %{"ply" => number, "san" => san})
       when is_integer(number) and number in 1..10_000 and is_binary(san) do
    case Boards.edit(board.id, number, String.trim(san)) do
      {:ok, 0} ->
        ok(gettext("Move %{n} changed. The moves after it still fit.", n: number))

      {:ok, dropped} ->
        ok(
          gettext("Move %{n} changed. %{dropped} later move(s) no longer fit and were removed.",
            n: number,
            dropped: dropped
          )
        )

      {:error, :not_running} ->
        {:error, not_running()}

      {:error, _message} ->
        refused(
          gettext("\"%{move}\" is not a legal move at that point. Nothing was changed.",
            move: san
          )
        )
    end
  end

  defp run("start_from_board", board, _scope, _params) do
    case Boards.start_here(board.id) do
      :ok ->
        ok(
          gettext(
            "The game starts from the position on the board, White to move. The half of the clock that runs now is White's."
          )
        )

      {:error, :not_running} ->
        {:error, not_running()}

      {:error, _message} ->
        refused(
          gettext(
            "That position cannot be played with White to move: each side needs one king, and Black's must not be in check."
          )
        )
    end
  end

  defp run("set_fen", board, _scope, %{"fen" => fen}) when is_binary(fen) do
    case Boards.set_fen(board.id, String.trim(fen)) do
      :ok -> ok(gettext("The game now starts from that position."))
      {:error, :not_running} -> {:error, not_running()}
      {:error, _message} -> refused(gettext("That is not a position (FEN) Alnasl can use."))
    end
  end

  defp run("dismiss_missing", board, _scope, _params),
    do: done(Boards.dismiss_missing(board.id), gettext("Noted: no move is missing."))

  defp run("turn_clock", board, _scope, _params) do
    done(
      Boards.turn_clock(board.id),
      gettext("The clock is read the other way round from now on.")
    )
  end

  defp run("missing_ack", board, _scope, _params) do
    case Boards.missing_ack(board.id) do
      :ok ->
        ok(
          gettext("Noted: the piece was not detected, and the game goes on as if it stood there.")
        )

      {:error, :not_running} ->
        {:error, not_running()}

      {:error, _other} ->
        refused(gettext("No piece is missing from the start of this game any more."))
    end
  end

  defp run("play_without", board, _scope, _params) do
    case Boards.play_without(board.id) do
      :ok ->
        ok(
          gettext(
            "The game now starts without that piece. Its moves are kept, and the results site, OpenPairings and the PGN file get the new start."
          )
        )

      {:error, {ply, san}} when is_integer(ply) ->
        refused(
          gettext(
            "Nothing changed: without that piece, move %{n} (%{move}) is not legal, so the game cannot have been played without it.",
            n: div(ply + 1, 2),
            move: san
          )
        )

      {:error, :not_running} ->
        {:error, not_running()}

      {:error, _other} ->
        refused(gettext("No piece is missing from the start of this game any more."))
    end
  end

  defp run("new_game", board, _scope, params) do
    kind =
      case params["kind"] do
        "replace" -> :replace
        "extra" -> :extra
        _auto -> :auto
      end

    done(
      Boards.new_game(board.id, kind),
      gettext(
        "A new game on this board. Set up the pieces; the first move starts it. The game before it is kept below."
      )
    )
  end

  defp run("pause", board, _scope, %{"paused" => paused}) when is_boolean(paused) do
    reading(board, fn ->
      Boards.pause(board.id, paused)

      ok(
        if paused,
          do: gettext("Nothing is sent for this board until you resume."),
          else: gettext("Sending resumed. The game was sent in full.")
      )
    end)
  end

  defp run("reopen", board, _scope, _params) do
    reading(board, fn ->
      Boards.reopen(board.id)
      ok(gettext("The game is open again."))
    end)
  end

  defp run("draft", board, _scope, %{"do" => action, "draft" => draft})
       when action in ["accept", "dismiss"] and is_integer(draft) and draft in 0..1_000_000_000 do
    reply =
      if action == "accept",
        do: Boards.accept_draft(board.id, draft),
        else: Boards.dismiss_draft(board.id, draft)

    case {action, reply} do
      {"accept", :ok} ->
        ok(gettext("The moves from the board's memory are in the game now."))

      {"dismiss", :ok} ->
        ok(gettext("The game stays as it was. The board's version is set aside."))

      {_action, {:error, :overtaken}} ->
        refused(
          gettext(
            "The game has changed since the board's memory was read, so this version no longer fits. Dismiss it."
          )
        )

      {_action, {:error, :not_running}} ->
        {:error, not_running()}

      {_action, _gone} ->
        refused(gettext("That version is no longer waiting: it was dealt with already."))
    end
  end

  # A guessed move: the line that is right, picked from the ones
  # `alternatives/3` offers (or the current one: "Keep it").
  defp run("choose", board, _scope, %{"ply" => ply, "moves" => line})
       when is_integer(ply) and ply in 1..10_000 and is_list(line) do
    with true <- Enum.all?(line, &is_binary/1),
         {:ok, dropped} <- Boards.choose(board.id, ply, line) do
      moves = Enum.join(line, " ")

      if dropped == 0,
        do: ok(gettext("Settled: %{moves}", moves: moves)),
        else:
          ok(
            gettext("Settled: %{moves}. %{dropped} later move(s) no longer fit and were removed.",
              moves: moves,
              dropped: dropped
            )
          )
    else
      {:error, :not_running} -> {:error, not_running()}
      _other -> refused(gettext("Those moves no longer fit the game. Nothing was changed."))
    end
  end

  # --- the game on the pairing -------------------------------------------------

  defp run(action, %{round: round, board_no: no}, _scope, _params)
       when action in @game and (is_nil(round) or is_nil(no)),
       do:
         {:error,
          {:no_game, gettext("No board is linked to this game. Link one on the Boards page.")}}

  defp run("result", board, _scope, %{"result" => result})
       when result in ["1-0", "0-1", "1/2-1/2", "*"] do
    case Boards.set_game_result(board.tournament_id, board.round, board.board_no, result) do
      :ok when result == "*" -> ok(gettext("The game is closed without a result."))
      :ok -> ok(gettext("Result set: %{r}", r: result))
      _error -> refused(gettext("The result could not be set."))
    end
  end

  # "The game ended here". What was taken off comes back to the phone sealed,
  # so that it can ask for it to be put back, and for nothing else.
  defp run("end_here", board, _scope, %{"keep" => keep})
       when is_integer(keep) and keep in 1..10_000 do
    %{tournament_id: tid, round: round, board_no: no} = board

    case Boards.end_game_at(tid, round, no, keep) do
      {:ok, removed} ->
        undo =
          Phoenix.Token.sign(AlnaslWeb.Endpoint, @undo_salt, {tid, round, no, keep, removed})

        {:ok, %{ok: true, removed: length(removed), undo: undo}}

      {:error, :not_running} ->
        {:error, not_running()}

      _error ->
        {:error, {:changed, gettext("The game has changed since: pick the move again.")}}
    end
  end

  defp run("put_back", board, _scope, %{"undo" => sealed}) when is_binary(sealed) do
    %{tournament_id: tid, round: round, board_no: no} = board

    with {:ok, {^tid, ^round, ^no, keep, removed}} <-
           Phoenix.Token.verify(AlnaslWeb.Endpoint, @undo_salt, sealed, max_age: @undo_age),
         :ok <- Boards.put_back(tid, round, no, keep, removed) do
      ok(gettext("The moves are back, and the game was sent again."))
    else
      _changed ->
        {:error,
         {:changed, gettext("The game has changed since, so the moves cannot simply go back on.")}}
    end
  end

  defp run("adopt_pairing", board, _scope, _params) do
    case current(board) do
      nil ->
        refused(gettext("That could not be done."))

      game ->
        Boards.adopt_pairing(game)

        ok(
          gettext(
            "The moves stand. The game now carries the names of the pairing as it is, and is sent again."
          )
        )
    end
  end

  defp run("set_aside", board, _scope, _params) do
    with %{} = game <- current(board),
         result when result != nil <- Boards.set_aside(game),
         false <- match?({:error, _}, result) do
      ok(
        gettext(
          "The game is set aside and kept below. Set up the pieces: the board begins again for the pairing as it is now."
        )
      )
    else
      _no -> refused(gettext("That could not be done."))
    end
  end

  # "Send this one instead": `game` is the number of the game that leaves.
  defp run("send_this", board, _scope, %{"game" => number})
       when is_integer(number) and number in 1..1_000_000 do
    with %{} = game <- Games.fetch(board.tournament_id, board.round, board.board_no, number),
         :ok <- Boards.send_this(game) do
      ok(
        gettext(
          "This game is the one that leaves Alnasl now. The results site, OpenPairings and Lichess are sent it in full; the game before it is kept below."
        )
      )
    else
      _nothing -> refused(gettext("That could not be done."))
    end
  end

  defp run(_action, _board, _scope, _params), do: {:error, :bad_args}

  # --- a guessed move ------------------------------------------------------------

  def alternatives(scope, id, ply) do
    with %{} = board <- PhoneState.find_board(scope, id) || {:error, :not_found},
         number when is_integer(number) <- int(ply) || {:error, :bad_args} do
      case Boards.alternatives(board.id, number) do
        %{current: current, options: options, from: from, to: to} ->
          {:ok, %{ply: number, from: from, to: to, current: current, options: options}}

        {:error, :not_running} ->
          {:error, not_running()}

        _not_marked ->
          {:error,
           {:not_guessed,
            gettext("Move %{n} is not a guessed or rewritten move any more.", n: number)}}
      end
    end
  end

  # --- a tournament ------------------------------------------------------------

  @tournament_events %{
    "start_round" => {RoundLive, "next_round"},
    "follow" => {RoundLive, "follow"},
    "no_clock" => {RoundLive, "no_clock"},
    "refresh" => {RoundLive, "refresh"},
    "adopt_all_pairings" => {RoundLive, "adopt_all_pairings"},
    "assign_tables" => {SetupLive, "assign_tables"}
  }

  def tournament(scope, id, action, params) do
    with %{} = t <- PhoneState.find_tournament(scope, id) || {:error, :not_found},
         {:ok, {view, event}} <- Map.fetch(@tournament_events, action),
         named = if(view == SetupLive, do: %{"id" => t.id}, else: %{"t" => t.id}),
         :ok <- allowed(scope, view, event, named, %{}) do
      run_tournament(action, t, scope, params)
    else
      :error -> {:error, :not_found}
      refused -> refused
    end
  end

  defp run_tournament("start_round", t, _scope, %{"round" => round})
       when is_integer(round) and round in 1..999 do
    Boards.start_round(t.id, round)
    ok(gettext("The boards now follow round %{n}.", n: round))
  end

  defp run_tournament("follow", %{remote_round: round} = t, _scope, _params)
       when is_integer(round) do
    Boards.start_round(t.id, round)
    ok(gettext("The boards now follow round %{n}.", n: round))
  end

  defp run_tournament("no_clock", t, _scope, %{"on" => on}) when is_boolean(on) do
    Tournaments.set_no_clock(t.id, on)

    ok(
      if on,
        do: gettext("Boards without a clock play without one."),
        else: gettext("Boards without a clock wait for one again.")
    )
  end

  defp run_tournament("refresh", t, _scope, _params) do
    case Tournaments.link_of(t) do
      nil ->
        ok()

      link ->
        case OpenPairings.poll(link, force: true) do
          {:ok, _link} -> ok(gettext("OpenPairings was asked: this is what it has."))
          {:error, reason} -> refused(LinkWords.error(reason))
        end
    end
  end

  defp run_tournament("adopt_all_pairings", t, scope, _params) do
    only =
      for %{board_no: no} <- Boards.pairing_changes(t.id, t.round),
          in_hall?(scope, t, no),
          do: no

    count = Boards.adopt_all_pairings(t.id, t.round, only)

    ok(
      ngettext(
        "%{count} game now carries the names of its new pairing, and is sent again.",
        "%{count} games now carry the names of their new pairings, and are sent again.",
        count
      )
    )
  end

  # A range of table numbers for this tournament, in the hall one is in; no
  # `from` takes the range away.
  defp run_tournament("assign_tables", t, scope, params) do
    from = params["from"]
    to = params["to"] || from

    result =
      cond do
        from == nil ->
          Tournaments.assign_tables(t, nil, nil, here(scope))

        is_integer(from) and is_integer(to) and from in 1..9999 and to in 1..9999 ->
          Seating.assign_range(t, from, to, here(scope))

        true ->
          {:error, :range}
      end

    case result do
      {:ok, _tournament} -> ok()
      {:ok, _tournament, _carried} -> ok()
      _error -> refused(gettext("That could not be done."))
    end
  end

  defp run_tournament(_action, _t, _scope, _params), do: {:error, :bad_args}

  # A board number of a tournament is played where its placement puts it.
  defp in_hall?(%{open?: true}, _t, _no), do: true

  defp in_hall?(scope, t, no) do
    case Placements.place_of(t, no) do
      {hall_id, _table} -> hall_id == here(scope)
      nil -> Halls.of(t) == here(scope)
    end
  end

  # --- the hall ----------------------------------------------------------------

  def hall(scope, "number_in_order", %{"first" => first} = params)
      when is_integer(first) and first in 1..9999 do
    tournament =
      PhoneState.find_tournament(scope, params["tournament"]) ||
        List.first(PhoneState.tournaments(scope))

    with :ok <- allowed(scope, BoardsLive, "link_in_order", %{}, %{}),
         %{} <- tournament || {:error, :not_found} do
      Tables.number_in_order(tournament.round, first, Halls.filter_id(scope), tournament.id)
      ok()
    end
  end

  def hall(scope, "clear_remaps", _params) do
    with :ok <- allowed(scope, BoardsLive, "clear_remaps", %{}, %{}) do
      Tables.clear_remaps(Halls.filter_id(scope))
      ok(gettext("Every board feeds the board of its table number again."))
    end
  end

  def hall(scope, "swap", %{"a" => a, "b" => b}) do
    with %{} = first <- PhoneState.find_board(scope, a) || {:error, :not_found},
         %{} = second <- PhoneState.find_board(scope, b) || {:error, :not_found},
         true <- first.id != second.id || {:error, :bad_args},
         :ok <- allowed(scope, BoardsLive, "swap", %{"a" => first.id, "b" => second.id}, %{}) do
      case Tables.swap(first, second) do
        {:error, _other} ->
          refused(gettext("Choose two different boards to swap."))

        _done ->
          ok(
            gettext("\"%{a}\" and \"%{b}\" changed places for this round.",
              a: first.name,
              b: second.name
            )
          )
      end
    end
  end

  # Numbering by touch: the run is kept on the box (`Alnasl.Finder`), so the
  # phone that walks the hall may lose the network between two tables.
  def hall(scope, "walk", %{"do" => step} = params) when step in ~w(start undo skip stop) do
    with :ok <- allowed(scope, WalkLive, step, %{}, %{}) do
      case step do
        "start" ->
          first = params["first"] || 1

          if is_integer(first) and first in 1..9999 do
            Finder.start_wizard(first, Halls.filter_id(scope))
            ok()
          else
            {:error, :bad_args}
          end

        "undo" ->
          Finder.undo(Halls.filter_id(scope))
          ok()

        "skip" ->
          Finder.skip(Halls.filter_id(scope))
          ok()

        "stop" ->
          Finder.stop(Halls.filter_id(scope))
          ok()
      end
    end
  end

  # A serial board plugged into the box.
  def hall(scope, "add_board", %{"port" => port} = params) when is_binary(port) do
    with :ok <- allowed(scope, BoardsLive, "add", %{}, %{}) do
      name =
        case if(is_binary(params["name"]), do: String.trim(params["name"]), else: "") do
          "" -> gettext("Board %{n}", n: length(Boards.list()) + 1)
          name -> String.slice(name, 0, 60)
        end

      case Loops.add(String.trim(port), name) do
        {:ok, _kind, boards} ->
          ok(
            gettext("\"%{name}\" added and connected.",
              name: Enum.map_join(boards, ", ", & &1.name)
            )
          )

        _error ->
          refused(gettext("That board could not be added. Check the fields."))
      end
    end
  end

  # An OpenPairings connect code, scanned or pasted on the phone. It is a
  # secret: nothing here puts it in an answer or a log.
  def hall(scope, "add_code", %{"code" => code}) when is_binary(code) do
    with :ok <- allowed(scope, SetupLive, "add_code", %{}, %{}) do
      case OpenPairings.add_code(code, here(scope)) do
        {:ok, _link, tournaments} ->
          Seating.after_code(tournaments)

          {:ok,
           %{
             ok: true,
             tournaments: Enum.map(tournaments, &(Tournaments.title(&1) || ""))
           }}

        {:pending, _link, reason} ->
          {:ok,
           %{
             ok: true,
             tournaments: [],
             message:
               gettext(
                 "The code is kept, but could not be checked: %{why} Alnasl asks again by itself.",
                 why: LinkWords.error(reason)
               )
           }}

        {:error, reason} ->
          refused(LinkWords.code_error(reason))
      end
    end
  end

  def hall(_scope, _action, _params), do: {:error, :bad_args}

  # The serial ports of the box's own, for adding a board.
  def ports(scope) do
    with :ok <- allowed(scope, BoardsLive, "add", %{}, %{}) do
      found = Boards.discover()

      {:ok,
       %{
         serial: found.serial?,
         ports:
           for p <- found.ports do
             %{port: p.port, description: p.description, used_by: p.used_by}
           end
       }}
    end
  end

  # --- helpers -----------------------------------------------------------------

  defp occupant(board, round, no) do
    Enum.find(Boards.list(), fn other ->
      other.id != board.id and other.tournament_id == board.tournament_id and
        other.round == round and other.board_no == no
    end)
  end

  defp link(board, round, no), do: updated(Boards.link(board, round, no))

  defp updated({:ok, _board}), do: ok()
  defp updated(_other), do: refused(gettext("That could not be done."))

  # A repair tool that answers nothing worth reading when the board is not
  # connected is asked whether it is, first.
  defp reading(board, fun) do
    if Boards.running?(board.id), do: fun.(), else: {:error, not_running()}
  end

  defp done(:ok, message), do: ok(message)
  defp done(other, _message), do: failed(other)

  defp failed({:error, :not_running}), do: {:error, not_running()}
  defp failed(_other), do: refused(gettext("That could not be done."))

  defp not_running,
    do: {:not_running, gettext("The board is not connected. Connect it on the Boards page.")}

  defp changed, do: gettext("The game has changed since: pick the move again.")

  defp refused(message), do: {:error, {:refused, message}}

  defp ok, do: {:ok, %{ok: true}}
  defp ok(message), do: {:ok, %{ok: true, message: message}}

  # What a table number given here took from another board: said, as the
  # Boards page says it.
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
end
