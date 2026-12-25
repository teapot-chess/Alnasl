defmodule Alnasl.Boards do
  @moduledoc """
  The boards the box knows, and everything the site does with one.

  A board is a row (`Alnasl.Boards.Board`) and, while it is connected, a
  process (`Alnasl.BoardServer`). This module is the one door to both:
  adding and removing boards, connecting and disconnecting them, linking
  them to the games of the round, and the arbiter's repair tools.

  The round model in short:

  - a board plays in a tournament (`tournament_id`; the box's own unless
    its table was given to another), and round and board numbers are that
    tournament's;
  - the arbiter **links** a physical board to "board N of round R". The game
    is `(R, N)`, whichever physical board feeds it;
  - a board linked to a game another board already has takes it over - a
    board carried to another table mid-round, or a broken board swapped for a
    spare. The game continues from the moves it has;
  - a board linked late is caught up by the tracker if it can be (a few
    moves in), and by the arbiter if not (the repair tools);
  - a game that does not start from the standard position gets a FEN before
    the first move (`set_fen/2`).
  """

  import Ecto.Query, only: [order_by: 3]

  alias Alnasl.{BoardServer, Games, Log, Outbox, Pgn, Repo, Tables, Tournaments}
  alias Arkab.Transport
  alias Alnasl.Boards.Board

  def subscribe, do: BoardServer.subscribe()
  def unsubscribe, do: BoardServer.unsubscribe()
  def subscribe(id), do: BoardServer.subscribe(id)
  def unsubscribe(id), do: BoardServer.unsubscribe(id)

  # --- rows --------------------------------------------------------------------

  def list, do: Board |> order_by([b], [b.board_no, b.id]) |> Repo.all()

  @doc """
  A name for a board nobody named: `name.(n)` for the lowest `n` no board has.
  Not one more than there are boards: with the first of three removed, that
  named the next one after the third.
  """
  def free_name(name) when is_function(name, 1) do
    taken = MapSet.new(list(), & &1.name)
    1 |> Stream.iterate(&(&1 + 1)) |> Stream.map(name) |> Enum.find(&(&1 not in taken))
  end

  @doc """
  Which way `board`'s clock probably stands, from the OTHER boards of its
  hall whose clocks have said so (`clock_turned`): `true` (its "white" half
  is Black's), `false`, or `nil` when the hall shows no pattern.

  Halls set their clocks one of two ways: all alike, or alternating from
  table to table so that both players of neighbouring games see them. So:
  at least two other boards, and either all alike, or alike within odd
  tables and within even tables and different between the two. A board
  that has said nothing of its own is guessed by this until its clock
  speaks (`Alnasl.Session`); a guess never outranks the clock.
  """
  def clock_pattern(%Board{} = board) do
    others =
      for other <- list(),
          other.id != board.id,
          other.hall_id == board.hall_id,
          is_boolean(other.clock_turned),
          no = table_of(other),
          is_integer(no),
          do: {no, other.clock_turned}

    mine = table_of(board)
    values = others |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    {odd, even} = Enum.split_with(others, fn {no, _} -> rem(no, 2) == 1 end)
    odd_v = odd |> Enum.map(&elem(&1, 1)) |> Enum.uniq()
    even_v = even |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    cond do
      length(others) < 2 ->
        nil

      match?([_], values) ->
        hd(values)

      not is_integer(mine) ->
        nil

      match?([_], odd_v) and match?([_], even_v) and odd_v != even_v ->
        if rem(mine, 2) == 1, do: hd(odd_v), else: hd(even_v)

      true ->
        nil
    end
  end

  # Where the board stands: its table number, else the board it plays.
  defp table_of(%Board{table_no: no}) when is_integer(no), do: no
  defp table_of(%Board{board_no: no}), do: no
  def get(id), do: Repo.get(Board, id)
  def get!(id), do: Repo.get!(Board, id)

  def create(attrs) do
    attrs = Map.new(attrs)
    hall_id = attrs[:hall_id] || attrs["hall_id"] || Alnasl.Halls.own_id()

    attrs =
      attrs |> Map.drop([:hall_id, "hall_id"]) |> encode_options() |> in_a_tournament(hall_id)

    with {:ok, board} <- %Board{hall_id: hall_id} |> Board.changeset(attrs) |> Repo.insert() do
      Log.add(:info, "board.added", %{name: board.name, driver: board.driver}, %{
        board_id: board.id
      })

      if board.enabled, do: start(board)
      notify(board.id)
      Tournaments.notify(board.tournament_id)
      {:ok, board}
    end
  end

  def update(%Board{} = board, attrs) do
    attrs = attrs |> Map.new() |> encode_options()

    with {:ok, updated} <- board |> Board.changeset(attrs) |> Repo.update() do
      rewired? =
        {updated.driver, updated.port, updated.address, updated.options} !=
          {board.driver, board.port, board.address, board.options}

      cond do
        not updated.enabled -> stop(updated)
        rewired? or not running?(updated.id) -> restart(updated)
        true -> call(updated.id, {:reload, updated})
      end

      notify(updated.id)
      {:ok, updated}
    end
  end

  def delete(%Board{} = board) do
    stop(board)
    Repo.delete(board)
    Alnasl.Recorder.remember_hall(board.id, board.hall_id)
    Log.add(:info, "board.removed", %{name: board.name}, %{board_id: board.id})
    Alnasl.BoardLog.clear(board.id)
    notify(board.id)
    Tournaments.notify(board.tournament_id)
    :ok
  end

  # A board belongs to a tournament from the start: the one whoever adds it
  # names; else the only linked tournament there is, while the box's own has
  # never been used (`Alnasl.Seating.default_tournament/0`); else the box's
  # own. A board in another hall than the box's own (a bridge's) plays in
  # that hall's tournament: a hall's boards do not wander into another's.
  defp in_a_tournament(attrs, hall_id) do
    cond do
      attrs[:tournament_id] || attrs["tournament_id"] ->
        attrs

      hall_id == Alnasl.Halls.own_id() ->
        tournament = Alnasl.Seating.default_tournament() || Tournaments.default()
        Map.put(attrs, :tournament_id, tournament.id)

      true ->
        Map.put(attrs, :tournament_id, Alnasl.Halls.local_tournament(hall_id).id)
    end
  end

  defp encode_options(attrs) do
    case attrs[:options] || attrs["options"] do
      %{} = options -> attrs |> Map.delete("options") |> Map.put(:options, Jason.encode!(options))
      _other -> attrs
    end
  end

  # --- processes ---------------------------------------------------------------

  def running?(id), do: BoardServer.whereis(id) != nil

  @doc """
  Whether this box reads boards of its own: serial ports, loops,
  simulators, replays. Not on a box set up with `ALNASL_NO_LOCAL_BOARDS`
  (the hosted server), which has no hall attached and nothing to plug in;
  its boards arrive from bridges (`Alnasl.Driver.Remote`) and nothing else
  is started, whatever an old row says.
  """
  def local?, do: Alnasl.edition() == :box

  @doc "Connects a board: starts its process and its driver."
  def start(%Board{driver: driver} = board) when driver != "remote" do
    if local?(), do: start_server(board), else: {:error, :no_local_boards}
  end

  def start(%Board{} = board), do: start_server(board)

  # A spare box, or one another box took over from, reads no boards
  # (`Alnasl.Takeover`): the hall is somebody else's to run.
  defp start_server(%Board{} = board) do
    if Alnasl.Takeover.driving?(), do: start_child(board), else: {:error, :standing_by}
  end

  defp start_child(board) do
    case DynamicSupervisor.start_child(Alnasl.BoardSupervisor, {BoardServer, board}) do
      {:ok, pid} -> {:ok, pid}
      {:error, {:already_started, pid}} -> {:ok, pid}
      error -> error
    end
  end

  @doc "Disconnects a board. Its game stays as it is."
  def stop(%Board{id: id}) do
    case BoardServer.whereis(id) do
      nil ->
        :ok

      pid ->
        DynamicSupervisor.terminate_child(Alnasl.BoardSupervisor, pid)
        notify(id)
        :ok
    end
  end

  def restart(%Board{} = board) do
    stop(board)
    start(get!(board.id))
  end

  @doc "Starts every enabled board. Called when the application starts."
  def start_all do
    switch_over()
    for board <- list(), board.enabled, do: start(board)
    :ok
  end

  def connect(%Board{} = board), do: update(board, %{enabled: true})
  def disconnect(%Board{} = board), do: update(board, %{enabled: false})

  defp call(id, message, default \\ {:error, :not_running}) do
    case BoardServer.whereis(id) do
      nil ->
        default

      pid ->
        wrapped =
          case Log.current_actor() do
            nil -> message
            actor -> {:as, actor, message}
          end

        GenServer.call(pid, wrapped, 15_000)
    end
  catch
    :exit, _reason -> default
  end

  defp notify(id) do
    Phoenix.PubSub.broadcast(Alnasl.PubSub, "boards", {:board, id})
    Phoenix.PubSub.broadcast(Alnasl.PubSub, BoardServer.topic(id), {:board, id})
  end

  # --- what the site shows -----------------------------------------------------

  @doc "The board as the site shows it. A board that is not connected has a short snapshot."
  def snapshot(%Board{} = board), do: shown(board, call(board.id, :snapshot, nil))

  def snapshot(id) when is_integer(id) do
    case get(id) do
      nil -> nil
      board -> snapshot(board)
    end
  end

  @doc """
  Every board, for deciding something: each process is waited for, up to
  fifteen seconds. A page uses `page_snapshots/0`.
  """
  def snapshots, do: Enum.map(list(), &snapshot/1)

  # How long a page gives the boards, all of them together.
  @page_wait_ms 500

  @doc """
  `snapshots/0` for drawing a page, which does not wait on a busy board:
  all of them are asked at once, and one that has not answered in half a
  second is shown as it last told the site it was. Its next message brings
  the page up to date.
  """
  def page_snapshots, do: at_once(list())

  @doc "`snapshot/1` for drawing a page: see `page_snapshots/0`."
  def page_snapshot(%Board{} = board), do: hd(at_once([board]))

  def page_snapshot(id) when is_integer(id) do
    case get(id) do
      nil -> nil
      board -> page_snapshot(board)
    end
  end

  @doc """
  Live BEAM process telemetry for a running `BoardServer`, or `nil` when the
  board process is not running.
  """
  def process_stats(id) when is_integer(id) do
    case BoardServer.whereis(id) do
      nil ->
        nil

      pid ->
        case Process.info(pid, [:memory, :message_queue_len, :reductions, :heap_size, :status]) do
          nil ->
            nil

          info ->
            %{
              pid: inspect(pid),
              memory_kb: Float.round(info[:memory] / 1024, 1),
              queue_len: info[:message_queue_len],
              reductions: info[:reductions],
              heap_words: info[:heap_size],
              status: info[:status]
            }
        end
    end
  end

  def process_stats(_id), do: nil

  defp at_once(boards) do
    asked = Enum.map(boards, &{&1, ask(&1.id)})
    deadline = System.monotonic_time(:millisecond) + @page_wait_ms

    Enum.map(asked, fn {board, request} ->
      shown(board, answer(request, deadline) || BoardServer.last_told(board.id))
    end)
  end

  defp ask(id) do
    case BoardServer.whereis(id) do
      nil -> nil
      pid -> :gen_server.send_request(pid, :snapshot)
    end
  end

  # An answer that comes after the deadline is dropped, not left in the
  # caller's mailbox.
  defp answer(nil, _deadline), do: nil

  defp answer(request, deadline) do
    case :gen_server.receive_response(request, {:abs, deadline}) do
      {:reply, snapshot} -> snapshot
      _late_or_gone -> nil
    end
  end

  # The hall from the row, not the server's copy: a bridge moved to another
  # hall is there at once.
  defp shown(board, snapshot),
    do: Map.put(snapshot || offline(board), :hall_id, board.hall_id)

  defp offline(board) do
    game =
      board.round && board.board_no &&
        Games.current(board.tournament_id, board.round, board.board_no)

    %{
      id: board.id,
      name: board.name,
      driver: board.driver,
      port: board.port,
      address: board.address,
      tournament_id: board.tournament_id,
      round: board.round,
      board_no: board.board_no,
      table_no: board.table_no,
      flipped: board.flipped,
      serial: board.serial,
      firmware: board.firmware,
      running?: false,
      connected?: false,
      last_seen: nil,
      stats: %{positions: 0, polls_ok: 0, polls_missed: 0},
      info: %{},
      raw: nil,
      warning: nil,
      player: nil,
      linked?: game != nil,
      status: if(game && game.status == "finished", do: :finished, else: :no_signal),
      detail: nil,
      plies:
        if(game, do: Enum.map(Games.plies(game), &Map.take(&1, [:san, :flags, :read])), else: []),
      unseen: [],
      clock: nil,
      clock_check: nil,
      clock_alarm: nil,
      problems: [],
      white: game && game.white,
      black: game && game.black,
      result: game && game.result,
      suggestion: game && game.suggestion,
      paused: game && game.paused,
      game_status: game && game.status,
      official: game && game.official,
      game_id: game && game.id,
      game_no: game && game.game_no,
      local: game && game.local,
      pairing_flag: game && game.pairing_flag,
      fen: game && elem(Games.position(game), 0),
      certain: nil,
      last_move: game && elem(Games.position(game), 1)
    }
  end

  @doc """
  What could be connected: every serial port the machine offers (with a note
  when a board already uses it), and whether the serial library is there at
  all.
  """
  def discover(known \\ nil) do
    if local?() do
      boards = known || list()
      used = Map.new(boards, &{&1.port, &1.name})
      ports = Transport.ports()

      %{
        serial?: Transport.Uart.available?(),
        ports: Enum.map(ports, &Map.put(&1, :used_by, used[&1.port])),
        games: Pgn.bundled_count()
      }
    else
      %{serial?: false, ports: [], games: 0}
    end
  end

  # --- linking -----------------------------------------------------------------

  @doc "The board other than `board` that plays that board number of that round, or `nil`."
  def occupant(%Board{id: id}, tournament_id, round, board_no) do
    Enum.find(list(), fn other ->
      other.id != id and other.tournament_id == tournament_id and
        other.round == round and other.board_no == board_no
    end)
  end

  @doc """
  Links a board to board `board_no` of `round` of its tournament. A board
  that had that game lets go of it.
  """
  def link(%Board{} = board, round, board_no) when is_integer(round) and is_integer(board_no) do
    for other <- list(),
        other.id != board.id,
        other.tournament_id == board.tournament_id,
        other.round == round,
        other.board_no == board_no do
      Log.add(:info, "board.moved", %{from: other.name, to: board.name}, %{
        round: round,
        board_no: board_no
      })

      update(other, %{round: nil, board_no: nil})
    end

    Log.add(:info, "board.linked", %{name: board.name}, %{
      board_id: board.id,
      round: round,
      board_no: board_no
    })

    case update(board, %{round: round, board_no: board_no}) do
      {:ok, linked} = ok ->
        maybe_refresh_pairings(linked, round, board_no)
        ok

      error ->
        error
    end
  end

  defp maybe_refresh_pairings(%Board{tournament_id: tid}, round, board_no)
       when is_integer(tid) do
    if Alnasl.Tournaments.board(tid, round, board_no) == nil do
      with %{} = tournament <- Alnasl.Tournaments.get(tid),
           %{} = link <- Alnasl.Tournaments.link_of(tournament),
           true <- Alnasl.OpenPairings.polled?(link) do
        Alnasl.OpenPairings.Poller.poll_link(link.id)
      end
    end

    :ok
  rescue
    _error -> :ok
  end

  defp maybe_refresh_pairings(_board, _round, _board_no), do: :ok

  def unlink(%Board{} = board) do
    Log.add(:info, "board.unlinked", %{name: board.name}, %{
      board_id: board.id,
      round: board.round,
      board_no: board.board_no
    })

    update(board, %{round: nil, board_no: nil})
  end

  @doc """
  Atomically replaces a broken physical board with a spare board without
  losing any moves in the live game:

  - Transfers `tournament_id`, `round`, `board_no`, `table_no`, `flipped`, and
    `clock_turned` to `spare_id` and enables it.
  - Clears `table_no`, `board_no`, `round` and sets `enabled: false` on `broken_id`.
  - Stops the broken board's process and reloads/starts the spare board's process
    so it seamlessly resumes tracking the existing game.
  """
  def replace_board(broken_id, spare_id, actor \\ nil)

  def replace_board(id, id, _actor), do: {:error, :same_board}

  def replace_board(broken_id, spare_id, actor)
      when is_integer(broken_id) and is_integer(spare_id) do
    result =
      Repo.transaction(
        fn ->
          with %Board{} = broken <- Repo.get(Board, broken_id) || {:error, :not_found},
               %Board{} = spare <- Repo.get(Board, spare_id) || {:error, :not_found} do
            transfer = %{
              tournament_id: broken.tournament_id,
              round: broken.round,
              board_no: broken.board_no,
              table_no: broken.table_no,
              flipped: broken.flipped,
              clock_turned: broken.clock_turned,
              enabled: true
            }

            updated_broken =
              broken
              |> Ecto.Changeset.change(%{
                table_no: nil,
                board_no: nil,
                round: nil,
                enabled: false
              })
              |> Repo.update!()

            updated_spare =
              spare
              |> Ecto.Changeset.change(transfer)
              |> Repo.update!()

            %{
              broken: updated_broken,
              spare: updated_spare,
              round: broken.round,
              board_no: broken.board_no,
              tournament_id: broken.tournament_id
            }
          else
            {:error, reason} -> Repo.rollback(reason)
          end
        end,
        mode: :immediate
      )

    case result do
      {:ok, %{broken: broken, spare: spare, round: round, board_no: board_no} = moved} ->
        stop(broken)

        if running?(spare.id) do
          call(spare.id, {:reload, spare})
        else
          start(spare)
        end

        Log.add(
          :info,
          "board.replaced",
          %{from: broken.name, to: spare.name},
          %{board_id: spare.id, round: round, board_no: board_no},
          actor
        )

        notify(broken.id)
        notify(spare.id)
        if moved.tournament_id, do: Tournaments.notify(moved.tournament_id)
        {:ok, %{broken: broken, spare: spare}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  def replace_board(_broken_id, _spare_id, _actor), do: {:error, :invalid}

  @doc """
  Links the boards, in the order they are listed, to boards `first`,
  `first + 1`, ... of `round`: twelve boards set out in a row are one click.
  """
  def link_in_order(round, first \\ 1) do
    list()
    |> Enum.sort_by(& &1.id)
    |> Enum.with_index(first)
    |> Enum.each(fn {board, number} -> link(board, round, number) end)
  end

  @doc """
  Moves every linked board of a tournament on to another round: the next
  round begins. A board with a table number feeds the board its table
  stands for; one without keeps the board number it had. A board the
  arbiter had remapped in the round before keeps its remap
  (`Alnasl.Tables.begin_round/3`). The boards of the other tournaments are
  not touched, and beginning the same round twice changes nothing the second
  time.
  """
  def move_to_round(tournament_id, round) do
    known = tournament_id |> Tournaments.boards(round) |> Enum.map(& &1.board)

    # The boards that follow their table go first, the carried remaps last:
    # where the two meet, what the arbiter said wins.
    {carried, homes} =
      for board <- list(), board.tournament_id == tournament_id, reduce: {[], []} do
        {carried, homes} ->
          case Tables.begin_round(board, round, known) do
            {:carry, number} -> {[{board, number} | carried], homes}
            {:home, number} -> {carried, [{board, number} | homes]}
            :unlink -> {carried, [{board, nil} | homes]}
          end
      end

    for {board, number} <- Enum.reverse(homes) ++ Enum.reverse(carried) do
      cond do
        number == nil and board.round == round -> :ok
        number == nil and board.table_no != nil and board.board_no != nil -> unlink(board)
        number == nil -> :ok
        {board.round, board.board_no} == {round, number} -> :ok
        true -> link(board, round, number)
      end
    end

    Tournaments.set_round(tournament_id, round)
    # A LiveChess board plays the pairing its players have in this round.
    Alnasl.LiveChessMatch.again()
    :ok
  end

  @doc "`move_to_round/2` for the box's own tournament."
  def move_to_round(round), do: move_to_round(Tournaments.default_id(), round)

  def flip(%Board{id: id}, flipped?), do: call(id, {:flip, flipped?})
  def pause_player(%Board{id: id}), do: call(id, {:driver, :pause})
  def resume_player(%Board{id: id}), do: call(id, {:driver, :resume})
  def note(%Board{id: id}, text), do: call(id, {:note, text})

  # --- the repair tools --------------------------------------------------------

  @doc """
  Takes the last move back. `plies` is how many moves the game had when that
  was decided: with another number by now - somebody else took it back
  already, or a move was played - nothing is done, `{:error, :moved_on}`.
  """
  def undo(id, plies \\ nil), do: call(id, {:repair, :undo, plies})

  @doc """
  Takes plies `from` to `to` back, which have to be the last of the game:
  `:ok`, or `{:error, :moved_on}` and nothing done when they are not (any more).
  """
  def take_back(id, from, to) when is_integer(from) and is_integer(to) and from <= to,
    do: call(id, {:repair, :take_back, {from, to}})

  def append(id, sans), do: call(id, {:repair, :append, sans})
  def edit(id, number, san), do: call(id, {:repair, :edit, {number, san}})
  def set_fen(id, fen), do: call(id, {:repair, :set_fen, fen})
  def start_here(id), do: call(id, {:repair, :start_here, nil})

  @doc "\"Piece not detected\": the pieces missing from the start stay assumed, seen to."
  def missing_ack(id), do: call(id, {:repair, :missing_ack, nil})

  @doc """
  "The moves are complete": the arbiter dismisses "Move missing?". The
  presses counted so far are taken as matching the moves; a move missed
  later is still noticed.
  """
  def dismiss_missing(id), do: call(id, {:repair, :dismiss_missing, nil})

  @doc """
  "Turn the clock round": its halves are read the other way from now on,
  the moves since it was last decided restamped, and the board keeps it.
  """
  def turn_clock(id), do: call(id, {:repair, :turn_clock, nil})

  @doc """
  "Played without this piece (odds)": the game starts without the pieces
  missing from the start, with its moves. `:ok`, or `{:error, {ply, san}}`
  when a move is not legal from there (and nothing changed).
  """
  def play_without(id), do: call(id, {:repair, :play_without, nil})
  def resync(id, depth \\ 6), do: call(id, {:repair, :resync, depth})

  @doc "The other ways the reconstructed moves around ply `number` can have gone (`Alnasl.Tracker.alternatives/2`)."
  def alternatives(id, number) do
    case call(id, {:repair, :alternatives, number}) do
      {:ok, found} -> found
      {:error, :not_running} = down -> down
      _error -> nil
    end
  end

  @doc "The arbiter picks one of them: the game is rewritten from there and sent again."
  def choose(id, number, sans), do: call(id, {:repair, :choose, {number, sans}})
  def pause(id, paused?), do: call(id, {:repair, :pause, paused?})
  def reopen(id), do: call(id, {:repair, :reopen, nil})

  @doc "Plays the board's memory's version of the game into it (`Alnasl.MemoryDrafts`)."
  def accept_draft(id, draft_id), do: call(id, {:repair, :accept_draft, draft_id})

  @doc "Leaves the game as it is and the board's memory's version unused."
  def dismiss_draft(id, draft_id), do: call(id, {:repair, :dismiss_draft, draft_id})

  @doc """
  A new game on that board, in the same round: the game there is closed
  (without a result, if it had none) and kept, and the board begins again.
  """
  def new_game(id, kind \\ :auto) when kind in [:auto, :extra, :replace],
    do: call(id, {:repair, :new_game, kind})

  @doc """
  The game on the board leaves the box from now on, and the one that was
  leaving stays here. Without a running board, the game is switched directly.
  """
  def send_this(%Games.Game{} = game) do
    case linked_running(game.tournament_id, game.round, game.board_no) do
      nil ->
        switched = Games.make_sendable(game)

        Log.add(:info, "game.switched", %{game: switched.game_no}, %{
          round: game.round,
          board_no: game.board_no
        })

        Outbox.enqueue(switched, nil, true)
        :ok

      board ->
        call(board.id, {:repair, :send_this, nil})
    end
  end

  @doc "Run at start-up: see `Alnasl.Games.switch_over/0`."
  def switch_over, do: Games.switch_over()

  @doc """
  Starts round `round` of a tournament: every board of that tournament
  moves to that round (`move_to_round/2`) and takes the names the pairings
  give its board. What "Start round N" on the Round page does, and what
  happens by itself when the pairing program pairs a round
  (`Alnasl.OpenPairings.Sync`).
  """
  def start_round(tournament_id, round) when is_integer(round) and round >= 1 do
    move_to_round(tournament_id, round)

    Log.add(:info, "round.started", %{
      round: round,
      tournament: tournament_name(tournament_id)
    })

    :ok
  end

  @doc "`start_round/2` for the box's own tournament."
  def start_round(round) when is_integer(round), do: start_round(Tournaments.default_id(), round)

  defp tournament_name(id) do
    case Tournaments.get(id) do
      nil -> ""
      tournament -> Tournaments.title(tournament) || ""
    end
  end

  @doc """
  The games of a tournament changed behind the boards' backs - names, a
  pairing flag: every board of it reads its game again.
  """
  def refresh_games(tournament_id) do
    for board <- list(), board.tournament_id == tournament_id do
      call(board.id, :reload_game, :ok)
      notify(board.id)
    end

    :ok
  end

  # --- a pairing that changed under a game -------------------------------------

  @doc """
  The game is the new pairing's: the moves stand, the names and the pairing
  become what the pairing program now says for that board, and every
  destination is told again, in full.
  """
  def adopt_pairing(%Games.Game{} = game) do
    pairing = Tournaments.board(game.tournament_id, game.round, game.board_no)
    game = game |> Games.adopt(pairing) |> Outbox.enqueue(nil, true)
    Log.add(:info, "pairing.adopted", %{}, %{round: game.round, board_no: game.board_no})
    refresh_games(game.tournament_id)
    {:ok, game}
  end

  @doc """
  The games of a round whose pairing changed under them, board by board:
  the names the game carries (`was`), the names the pairing program has
  now (`now`, `nil` when the board has no game there any more), and
  whether "These moves are that game" can be said for it (`adoptable?`).
  A pairing that is gone has nothing to adopt: that board is the
  arbiter's to settle on its own page.
  """
  def pairing_changes(tournament_id, round) do
    for %Games.Game{pairing_flag: flag} = game <- Games.list(tournament_id, round),
        flag in ["changed", "gone"] do
      pairing = Tournaments.board(tournament_id, round, game.board_no)
      now = if pairing, do: {pairing[:white], pairing[:black]}

      %{
        game_id: game.id,
        board_no: game.board_no,
        was: {game.white, game.black},
        now: now,
        adoptable?: flag == "changed" and now != nil
      }
    end
  end

  @doc """
  "These moves are that game" for every board of the round whose pairing
  changed and still has a game in the pairing program. The boards whose
  pairing is gone are left alone. With `only`, a list of board numbers,
  just those (the boards of one hall). Returns how many were adopted.
  """
  def adopt_all_pairings(tournament_id, round, only \\ nil) do
    adopted =
      for %{adoptable?: true, game_id: id, board_no: no} <-
            pairing_changes(tournament_id, round),
          only == nil or no in only do
        id |> Games.get!() |> adopt_pairing()
      end

    length(adopted)
  end

  @doc """
  The game is set aside (kept on the box, with its PGN) and a new one
  begins on that board for the pairing as it is now.
  """
  def set_aside(%Games.Game{} = game) do
    case linked_running(game.tournament_id, game.round, game.board_no) do
      nil ->
        pairing = Tournaments.board(game.tournament_id, game.round, game.board_no)
        {_aside, fresh} = Games.set_aside(game, pairing)
        Log.add(:info, "pairing.set_aside", %{}, %{round: game.round, board_no: game.board_no})
        {:ok, Outbox.enqueue(fresh, nil, true)}

      board ->
        call(board.id, {:repair, :set_aside, nil})
    end
  end

  @doc "Sets the result of the game on a board. The arbiter's word."
  def set_result(id, result, by \\ "arbiter", actor \\ nil) do
    if actor,
      do: Log.with_actor(actor, fn -> call(id, {:repair, :result, {result, by}}) end),
      else: call(id, {:repair, :result, {result, by}})
  end

  # --- games without a board ---------------------------------------------------

  @doc """
  Sets the result of a game no connected board is feeding (one attached from
  a PGN, or whose board is switched off).
  """
  def set_game_result(round, board_no, result),
    do: set_game_result(Tournaments.default_id(), round, board_no, result, nil)

  def set_game_result(tournament_id, round, board_no, result, actor \\ nil) do
    case linked_running(tournament_id, round, board_no) do
      nil ->
        with %{} = game <- Games.current(tournament_id, round, board_no),
             true <- (game.official == nil or result == game.result) || {:error, :official} do
          Log.add(
            :info,
            "result.set",
            %{result: result, by: "arbiter"},
            %{round: round, board_no: board_no},
            actor
          )

          game |> Games.finish(result) |> Outbox.enqueue(nil, false)
          :ok
        end

      board ->
        set_result(board.id, result, "arbiter", actor)
    end
  end

  @doc """
  The result the pairing program has for the pairing of `game`, as entered
  there (`"1-0"`, `"0-1FF"`, ...), or `nil` now that it has none: a result
  there is final. The game is closed with it (`Alnasl.Games.close_official/2`)
  and its board stops reading it - what the players look at afterwards adds
  and takes nothing - and the box's own suggestion goes. `nil` over a game
  it closed opens it again, its moves as they were and nothing added until
  a move is pressed for. The game's board does it when it is reading it.
  """
  def official(%Games.Game{} = game, raw) do
    board = linked_running(game.tournament_id, game.round, game.board_no)

    case board && call(board.id, {:repair, :official, {game.id, raw}}) do
      {:ok, %Games.Game{} = game} -> game
      _not_there -> official_stored(game, raw)
    end
  end

  defp official_stored(game, raw) do
    where = %{round: game.round, board_no: game.board_no}

    cond do
      raw == game.official ->
        game

      raw != nil and Games.closed_as?(game, raw) ->
        Games.close_official(game, raw)

      raw == nil ->
        Log.add(:warn, "result.official_removed", %{result: game.official}, where)
        game |> Games.reopen_official() |> Outbox.enqueue(nil, true)

      true ->
        if Games.being_played?(game, System.os_time(:millisecond)),
          do: Log.add(:warn, "result.official_early", %{result: raw}, where),
          else: Log.add(:info, "result.official", %{result: raw}, where)

        game |> Games.close_official(raw) |> Outbox.enqueue(nil, false)
    end
  end

  @doc """
  "The game ended here": the game on board `board_no` of `round` keeps its
  first `keep` moves and loses the rest, and is sent again in full - to
  the results site and the pairing program alike. The game's board does it
  when it is reading; otherwise the stored game is cut, finished or not.
  `{:ok, removed}`, the moves taken off as they were stored (for
  `put_back/5`), or `{:error, :no_such_move}` when `keep` is not a move
  of the game with one after it.
  """
  def end_game_at(tournament_id, round, board_no, keep) do
    case linked_running(tournament_id, round, board_no) do
      nil ->
        with %Games.Game{} = game <- Games.current(tournament_id, round, board_no),
             count = length(Games.sans(game)),
             true <- is_integer(keep) and keep >= 1 and keep < count do
          {game, removed} = Games.cut(game, keep)
          where = %{round: round, board_no: board_no}

          Log.add(
            :info,
            "repair.ended_here",
            %{keep: keep, removed: length(removed), by: "arbiter"},
            where
          )

          Outbox.enqueue(game, nil, true)
          {:ok, removed}
        else
          _no -> {:error, :no_such_move}
        end

      board ->
        call(board.id, {:repair, :end_at, keep})
    end
  end

  @doc """
  Undoes `end_game_at/4`: the moves it took off go back on, as they were,
  while the game still has the `keep` moves the cut left. `:ok` or
  `{:error, :changed}`.
  """
  def put_back(tournament_id, round, board_no, keep, removed) do
    case linked_running(tournament_id, round, board_no) do
      nil ->
        with %Games.Game{} = game <- Games.current(tournament_id, round, board_no),
             {:ok, game} <- Games.uncut(game, keep, removed) do
          Log.add(:info, "repair.put_back", %{moves: length(removed), by: "arbiter"}, %{
            round: round,
            board_no: board_no
          })

          Outbox.enqueue(game, nil, true)
          :ok
        else
          _changed -> {:error, :changed}
        end

      board ->
        call(board.id, {:repair, :put_back, {keep, removed}})
    end
  end

  @doc """
  Attaches a game from a PGN to board `board_no` of `round` - a game that was
  played but not captured. It replaces what the box and the server hold for
  that board. A connected board linked to it lets go. A result that came from
  the pairing program stays: compare the stored game's with the PGN's.
  """
  def attach_pgn(round, board_no, %{moves: _} = pgn_game),
    do: attach_pgn(Tournaments.default_id(), round, board_no, pgn_game)

  def attach_pgn(tournament_id, round, board_no, %{moves: moves} = pgn_game) do
    if board = linked_running(tournament_id, round, board_no), do: unlink(board)

    for board <- list(),
        board.tournament_id == tournament_id,
        board.round == round,
        board.board_no == board_no do
      update(board, %{round: nil, board_no: nil})
    end

    pairing = Tournaments.board(tournament_id, round, board_no)
    names = pairing || %{}

    game =
      Games.ensure(
        tournament_id,
        round,
        board_no,
        Map.merge(Games.pairing_attrs(pairing), %{
          white: names[:white] || pgn_game.headers["White"],
          black: names[:black] || pgn_game.headers["Black"]
        })
      )

    result = if pgn_game.result in ["1-0", "0-1", "1/2-1/2"], do: pgn_game.result, else: "*"

    game =
      game
      |> Games.pause(false)
      |> Games.attach(moves, result, pgn_game[:start_fen], pgn_game[:clocks] || [])

    Log.add(
      :info,
      "pgn.attached",
      %{moves: length(moves), result: game.result, by: "arbiter"},
      %{round: round, board_no: board_no}
    )

    {:ok, Outbox.enqueue(game, nil, true)}
  end

  defp linked_running(tournament_id, round, board_no) do
    Enum.find(
      list(),
      &(&1.tournament_id == tournament_id and &1.round == round and &1.board_no == board_no and
          running?(&1.id))
    )
  end

  # --- demonstrations ----------------------------------------------------------

  @doc """
  Adds `count` simulator boards playing bundled games (or `games`, a list of
  `Alnasl.Pgn` games), linked to boards 1..count of `round`. Returns them.
  """
  def add_simulators(count, round, opts \\ []) do
    games = Keyword.get(opts, :games)
    faults = Keyword.get(opts, :faults, %{})
    profile = Keyword.get(opts, :profile)
    speed = Keyword.get(opts, :speed, 20)
    first = Keyword.get(opts, :first, 1)
    tournament_id = Keyword.get(opts, :tournament_id) || Tournaments.default_id()
    existing = length(list())

    for i <- 1..count do
      options =
        %{
          "speed" => speed,
          "faults" => faults,
          "profile" => profile,
          "seed" => existing + i,
          "start_delay_ms" => 3_000 * i
        }
        |> Map.merge(
          case games && Enum.at(games, i - 1) do
            %{moves: moves} = game -> %{"moves" => moves, "start_fen" => game[:start_fen]}
            nil -> %{"game" => existing + i}
          end
        )

      {:ok, board} =
        create(%{
          name: "Sim #{existing + i}",
          driver: "simulator",
          port: "sim-#{existing + i}",
          options: options,
          tournament_id: tournament_id,
          round: round,
          board_no: first + i - 1
        })

      board
    end
  end
end
