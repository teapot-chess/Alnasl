defmodule Alnasl.Finder do
  @moduledoc """
  "Which board is this?" - answered by touching it.

  A board reports the whole position whenever a piece is lifted or put down.
  That is all this needs: the board that just reported a change is the board
  somebody just touched. So nobody has to follow a cable.

  ## Finding

  Every touch is remembered with its time and announced (`subscribe/0`,
  `{:finder, {:touch, board_id, at}}`). The Boards page lights up the row;
  with several boards being touched, the newest wins and each keeps its time.

  ## Numbering a hall by touching

  `start_wizard/1`, then lift a piece on table 1's board, then on table 2's,
  and so on: each board touched for the first time gets the next table
  number (`Alnasl.Tables.set_table/2`). Putting the piece back is a touch
  too, and touching a board twice is easy; a board that already got its
  number in this run is not given another. `undo/1` takes the last number
  back (and gives a board that lost it to this one its own again), `skip/1`
  leaves a number out (an empty table), `stop/1` ends it.

  A run is a hall's (`hall_id`), and each hall of a server can have one at the
  same time. A run without a hall numbers every board the box knows, so it is
  the only one there is while it lasts.

  The run lives **here, on the box** - not in a browser. The arbiter walks
  the hall with a phone; the phone may lose the network between two tables,
  and the page may be open on the box's own screen as well. Whoever looks,
  from wherever, sees the same run and can carry on with it. It ends by
  itself when every board has a number, or after a quarter of an hour in
  which nothing was touched - so it cannot still be handing out numbers
  when the round has started and forty hands are on the boards.

  The numbers themselves are in the database the moment they are given; the
  run is only the question "what is the next number", and is not kept across
  a restart of the box.
  """

  use GenServer

  alias Alnasl.{Boards, Tables}

  @topic "finder"
  @idle_ms 15 * 60 * 1000

  def start_link(_opts \\ []), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  def subscribe, do: Phoenix.PubSub.subscribe(Alnasl.PubSub, @topic)

  # --- from the boards ---------------------------------------------------------

  @doc "A board read `new` where it read `old` before. Called by the board's own process."
  def reading(_board_id, nil, _new), do: :ok
  def reading(_board_id, same, same), do: :ok

  def reading(board_id, _old, _new),
    do: GenServer.cast(__MODULE__, {:touch, board_id, System.system_time(:millisecond)})

  @doc """
  The board on `board`'s port has said it is `serial`. It may be one the box
  knows from another port, or not the board this row is
  (`Alnasl.Tables.recognise/4`). Sorted out here and not in the board's own
  process, because sorting it out may stop that process.
  """
  def identified(%{id: id, port: port, address: address}, serial),
    do: GenServer.cast(__MODULE__, {:identified, id, port, address, serial})

  @doc """
  The board on `board`'s port has gone. If the same board is being read on
  another port already - replugged faster than the old port noticed - the
  two rows become one now (`Alnasl.Tables.settle/1`).
  """
  def gone(%{serial: serial} = board) when is_binary(serial) and serial != "",
    do: GenServer.cast(__MODULE__, {:gone, board})

  def gone(_board), do: :ok

  @doc "A touch from outside a board process: the tests, and nothing else."
  def touch(board_id, at \\ System.system_time(:millisecond)),
    do: GenServer.cast(__MODULE__, {:touch, board_id, at})

  # --- for the site ------------------------------------------------------------

  @doc """
  `%{last, touches, wizard}`: the newest touch (`%{board_id, at}` or `nil`),
  every board's last touch (`%{board_id => at}`, wall-clock ms), and the run
  of that hall (`nil`, or `%{next, first, done, skipped, started_at, hall_id}`
  with `done` the boards numbered so far, newest first:
  `%{board_id, table, name, serial, at}`). Without a hall it is the run that
  was busy last, whichever hall's it is.
  """
  def state(hall_id \\ nil), do: GenServer.call(__MODULE__, {:state, hall_id})

  @doc """
  Starts a run. With a `hall_id` the run is that hall's: a board of another
  hall that feels a piece lift is not numbered by it, and the run is over
  when every board of the hall has its number.
  """
  def start_wizard(first \\ 1, hall_id \\ nil) when is_integer(first) and first > 0,
    do: GenServer.call(__MODULE__, {:start, first, hall_id})

  @doc "Takes back the last thing done in the run `state/1` shows for that hall."
  def undo(hall_id \\ nil), do: GenServer.call(__MODULE__, {:undo, hall_id})
  def skip(hall_id \\ nil), do: GenServer.call(__MODULE__, {:skip, hall_id})
  def stop(hall_id \\ nil), do: GenServer.call(__MODULE__, {:stop, hall_id})

  @doc "Forgets everything: for the tests."
  def reset, do: GenServer.call(__MODULE__, :reset)

  # --- the process -------------------------------------------------------------

  @impl true
  def init(_arg), do: {:ok, fresh()}

  # `runs`: `%{hall_id | nil => run}`.
  defp fresh, do: %{last: nil, touches: %{}, runs: %{}}

  @impl true
  def handle_call({:state, hall_id}, _from, s) do
    s = expire(s)
    {:reply, public(s, hall_id), s}
  end

  def handle_call({:start, first, hall_id}, _from, s) do
    now = System.system_time(:millisecond)

    run = %{
      next: first,
      first: first,
      hall_id: hall_id,
      done: [],
      skipped: [],
      started_at: now,
      active_at: now
    }

    # A run of the whole box and one of a hall would number the same boards.
    runs = if hall_id, do: s.runs |> Map.delete(nil) |> Map.put(hall_id, run), else: %{nil => run}
    s = %{s | runs: runs}

    announce(:wizard)
    {:reply, public(s, hall_id), s}
  end

  def handle_call({:undo, hall_id}, _from, s) do
    s =
      case run(s, hall_id) do
        # The last thing done was a skip: that is what is undone.
        %{skipped: [n | rest], next: next} = w when n == next - 1 ->
          put_run(s, %{w | skipped: rest, next: n})

        %{done: [entry | rest]} = w ->
          safely(fn -> Enum.each(entry.undo, &give_back/1) end)
          put_run(s, %{w | done: rest, next: entry.table})

        _nothing ->
          s
      end

    {:reply, public(s, hall_id), s}
  end

  def handle_call({:skip, hall_id}, _from, s) do
    s =
      case run(s, hall_id) do
        %{next: next} = w -> put_run(s, %{w | next: next + 1, skipped: [next | w.skipped]})
        nil -> s
      end

    {:reply, public(s, hall_id), s}
  end

  def handle_call({:stop, hall_id}, _from, s) do
    s =
      case run(s, hall_id) do
        %{hall_id: id} -> %{s | runs: Map.delete(s.runs, id)}
        nil -> s
      end

    announce(:wizard)
    {:reply, public(s, hall_id), s}
  end

  def handle_call(:reset, _from, _s), do: {:reply, :ok, fresh()}

  @impl true
  def handle_cast({:touch, board_id, at}, s) do
    s =
      expire(%{
        s
        | last: %{board_id: board_id, at: at},
          touches: Map.put(s.touches, board_id, at)
      })

    announce({:touch, board_id, at})
    {:noreply, number(s, board_id, at)}
  end

  def handle_cast({:identified, id, port, address, serial}, s) do
    result = safely(fn -> Tables.recognise(id, port, address, serial) end)
    {:noreply, merged(s, [{id, result}])}
  end

  def handle_cast({:gone, board}, s) do
    case safely(fn -> Tables.settle(board) end) do
      results when is_list(results) -> {:noreply, merged(s, results)}
      _failed -> {:noreply, s}
    end
  end

  # Two rows of one board became one: a run that numbered the row that went
  # numbered the board, which is the row that stayed.
  defp merged(s, results) do
    moved = for {id, {:recognised, %{id: kept}}} <- results, id != kept, into: %{}, do: {id, kept}
    now_is = &Map.get(moved, &1, &1)

    runs =
      Map.new(s.runs, fn {hall_id, w} ->
        done =
          Enum.map(w.done, fn entry ->
            undo = Enum.map(entry.undo, fn {id, was, is} -> {now_is.(id), was, is} end)
            %{entry | board_id: now_is.(entry.board_id), undo: undo}
          end)

        {hall_id, %{w | done: done}}
      end)

    %{s | runs: runs}
  end

  # The run a hall sees: its own, or the one of the whole box. Without a hall
  # (a box without accounts, the phone at such a box) the one busy last.
  defp run(s, nil),
    do: s.runs[nil] || s.runs |> Map.values() |> Enum.max_by(& &1.active_at, fn -> nil end)

  defp run(s, hall_id), do: s.runs[hall_id] || s.runs[nil]

  defp put_run(s, w) do
    announce(:wizard)
    %{s | runs: Map.put(s.runs, w.hall_id, active(w))}
  end

  # The run: a board touched for the first time gets the next number.
  defp number(%{runs: runs} = s, _board_id, _at) when runs == %{}, do: s

  defp number(s, board_id, at) do
    case safely(fn -> run_of(s, board_id) end) do
      %{} = w ->
        case Enum.find(w.done, &(&1.board_id == board_id)) do
          %{} = entry ->
            announce({:already, entry})
            s

          nil ->
            assign_or_skip(s, w, board_id, at)
        end

      _none ->
        s
    end
  end

  # A run of one hall keeps to that hall's boards.
  defp run_of(%{runs: %{nil => run}}, _board_id), do: run

  defp run_of(%{runs: runs}, board_id) do
    if board = Boards.get(board_id), do: runs[Alnasl.Halls.of(board)]
  end

  defp assign_or_skip(s, w, board_id, at) do
    case safely(fn -> assign_next(board_id, w.next, at) end) do
      %{} = entry ->
        w = active(%{w | done: [entry | w.done], next: w.next + 1})
        announce({:assigned, entry})
        finish(%{s | runs: Map.put(s.runs, w.hall_id, w)}, w)

      _failed ->
        s
    end
  end

  defp assign_next(board_id, table, at) do
    with %{} = board <- Boards.get(board_id) do
      before = placed()
      Tables.set_table(board, table)
      now = placed()

      %{
        board_id: board.id,
        table: table,
        name: board.name,
        serial: board.serial,
        at: at,
        undo: for({id, was} <- before, is = now[id], is != was, do: {id, was, is})
      }
    end
  end

  # Where every board stands. Giving a number can take it, or the pairing it
  # goes with, from another board; undoing gives that back as well.
  defp placed,
    do:
      Map.new(
        Boards.list(),
        &{&1.id, Map.take(&1, [:tournament_id, :table_no, :round, :board_no])}
      )

  # Only what nobody has changed since.
  defp give_back({id, was, is}) do
    case Boards.get(id) do
      %{} = board -> if Map.take(board, Map.keys(is)) == is, do: Boards.update(board, was)
      nil -> nil
    end
  end

  # Every board the box knows has its number: there is nothing left to touch.
  defp finish(s, w) do
    ids = MapSet.new(w.done, & &1.board_id)

    if safely(fn -> Enum.all?(boards_of(w), &(&1.id in ids)) end) == true do
      announce({:complete, w.hall_id})
      %{s | runs: Map.delete(s.runs, w.hall_id)}
    else
      s
    end
  end

  defp boards_of(%{hall_id: nil}), do: Boards.list()

  defp boards_of(%{hall_id: hall_id}),
    do: Enum.filter(Boards.list(), &(Alnasl.Halls.of(&1) == hall_id))

  defp active(w), do: %{w | active_at: System.system_time(:millisecond)}

  defp expire(s) do
    now = System.system_time(:millisecond)
    runs = Map.reject(s.runs, fn {_hall_id, run} -> now - run.active_at > idle_ms() end)
    if map_size(runs) < map_size(s.runs), do: announce(:wizard)
    %{s | runs: runs}
  end

  defp idle_ms, do: Application.get_env(:alnasl, :finder_idle_ms, @idle_ms)

  defp public(s, hall_id) do
    run = run(s, hall_id)

    %{
      last: s.last,
      touches: s.touches,
      wizard: run && Map.take(run, [:next, :first, :done, :skipped, :started_at, :hall_id])
    }
  end

  defp announce(event), do: Phoenix.PubSub.broadcast(Alnasl.PubSub, @topic, {:finder, event})

  # The database being busy must not end the run, or this process.
  defp safely(fun) do
    fun.()
  rescue
    _error -> :error
  catch
    :exit, _reason -> :error
  end
end
