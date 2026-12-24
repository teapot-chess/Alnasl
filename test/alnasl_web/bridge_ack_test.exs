defmodule AlnaslWeb.BridgeAckTest do
  @moduledoc """
  What an acknowledgement means: saved. The bridge deletes an event once it
  is acknowledged, so a move confirmed and not saved is a move nobody has.
  Here a board's process is away while its moves come in, the way it is
  while a board starts, restarts or has fallen over.
  """

  use Alnasl.HallCase, async: false

  @moduletag :capture_log

  alias Alnasl.{Bridges, Log}
  alias Alnasl.Bridges.Waiting
  alias AlnaslWeb.BridgeSocket
  alias Arkab.Protocol

  defmodule Fussy do
    @moduledoc "Stands in for a board's process: falls over on one clock reading, every time."
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(opts) do
      Process.flag(:trap_exit, true)
      {:ok, _driver} = Alnasl.Driver.Remote.start_link(owner: self(), id: 0, port: opts[:port])
      {:ok, opts}
    end

    @impl true
    def handle_info({:driver, 0, {:at, _t, _speed, _next, {:clock, %{white_ms: 13}}}}, _opts),
      do: exit(:fell_over)

    def handle_info({:driver, 0, {:at, _t, _speed, _next, {:clock, %{white_ms: ms}}}}, opts) do
      Agent.update(opts[:took], &[ms | &1])
      {:noreply, opts}
    end

    def handle_info(_other, opts), do: {:noreply, opts}

    @impl true
    def handle_call(:sync, _from, opts), do: {:reply, :ok, opts}
  end

  @sans ~w(e4 e5 Nf3 Nc6 Bb5 a6 Ba4 Nf6 O-O Be7)

  setup do
    {:ok, join} = Bridges.create_join()

    {:ok, %{key: key, bridge: bridge}} =
      Bridges.redeem(join.code, %{
        "v" => 1,
        "bridge" => "uid-ack",
        "name" => "Hall Pi",
        "software" => "arkab"
      })

    rows =
      for n <- 1..2 do
        {:ok, row} = Bridges.board_row(bridge, "COM#{n}")
        {:ok, row} = Boards.update(row, %{table_no: n, round: 1, board_no: n})
        row
      end

    %{bridge: bridge, key: key, rows: rows}
  end

  # A line, a new one when there was one already: both live in the test's
  # own process, so the old one is let go first.
  defp link(%{bridge: bridge, key: key}) do
    Registry.unregister(Alnasl.BridgeRegistry, bridge.id)
    {:ok, state} = BridgeSocket.connect(%{})
    {:ok, state} = BridgeSocket.init(state)
    hello = Protocol.encode(Protocol.hello(bridge.uid, key, "Hall Pi", "arkab"))

    {:reply, :ok, {:text, welcome}, state} =
      BridgeSocket.handle_in({hello, [opcode: :text]}, state)

    {Jason.decode!(welcome)["seen"], state}
  end

  # The game as a board tells it, on both boards at once: `[{seq, name, t, event}]`.
  defp game(names) do
    script = Alnasl.Simulator.Script.build(@sans, %{seed: 1, think_ms: {2_000, 4_000}})
    events = [{0, :connected} | script.events]
    all = for {t, event} <- events, name <- names, do: {name, 1_000_000 + t, event}
    for {{name, t, event}, seq} <- Enum.with_index(all, 1), do: {seq, name, t, event}
  end

  # Sends `events` in frames of up to 200, as a bridge does; the last number acknowledged.
  defp send_events(state, events) do
    events
    |> Enum.chunk_every(200)
    |> Enum.reduce({0, state}, fn chunk, {_acked, state} ->
      frame =
        chunk
        |> Enum.map(fn {seq, name, t, event} -> Protocol.encode_event(seq, name, t, event) end)
        |> Protocol.events()
        |> Protocol.encode()

      {:reply, :ok, {:text, ack}, state} =
        BridgeSocket.handle_in({frame, [opcode: :text]}, state)

      {Jason.decode!(ack)["seq"], state}
    end)
  end

  test "a move that comes in while its board's process is down is not lost", context do
    [one, _two] = context.rows
    {0, state} = link(context)
    events = game(["COM1"])
    {first, rest} = Enum.split(events, div(length(events), 2))

    {_acked, state} = send_events(state, first)
    played = sans(one.id)
    assert played != [] and played != @sans

    Boards.stop(one)
    {acked, _state} = send_events(state, rest)
    {:ok, _pid} = Boards.start(Boards.get!(one.id))

    # Confirmed is what the bridge deletes: only the rest can be sent again.
    {_seen, state} = link(context)
    send_events(state, Enum.filter(events, fn {seq, _, _, _} -> seq > acked end))
    eventually(fn -> sans(one.id) == @sans end)
  end

  test "one board that is down does not hold up the others", context do
    [one, two] = context.rows
    {0, state} = link(context)
    Boards.stop(one)

    {took, _} = :timer.tc(fn -> send_events(state, game(["COM1", "COM2"])) end, :millisecond)
    assert sans(two.id) == @sans
    assert took < 10_000

    {:ok, _pid} = Boards.start(Boards.get!(one.id))
  end

  test "what a stopped board is sent is saved before it is confirmed, and gone once taken",
       context do
    [one, _two] = context.rows
    {0, state} = link(context)
    Boards.stop(one)
    events = game(["COM1"])
    {acked, _state} = send_events(state, events)

    assert acked == length(events)
    assert Waiting.count(context.bridge.id, "COM1") == length(events)

    # Without the bridge: it may have packed up.
    {:ok, _pid} = Boards.start(Boards.get!(one.id))
    eventually(fn -> sans(one.id) == @sans end)
    eventually(fn -> Waiting.count(context.bridge.id, "COM1") == 0 end)
  end

  test "moves that arrive twice count once", context do
    [one, _two] = context.rows
    {0, state} = link(context)
    events = game(["COM1"])
    send_events(state, events)
    assert sans(one.id) == @sans
    before = Boards.snapshot(one.id)

    # A server that took over with a copy a little behind on the numbers, and
    # a board's process that starts from the database.
    Repo.update_all(Bridges.Bridge, set: [seen_seq: div(length(events), 3)])
    {:ok, _pid} = Boards.restart(Boards.get!(one.id))
    {seen, state} = link(context)
    assert seen == div(length(events), 3)
    again = Enum.filter(events, fn {seq, _, _, _} -> seq > seen end)
    # The server asks for the board as it stands on every connect.
    {_, _, t, position} =
      events |> Enum.filter(&match?({_, _, _, {:position, _}}, &1)) |> List.last()

    n = length(events)
    now = [{n + 1, "COM1", t + 60_000, :connected}, {n + 2, "COM1", t + 60_000, position}]
    send_events(state, again ++ now)

    assert sans(one.id) == @sans
    after_ = Boards.snapshot(one.id)
    assert Enum.map(after_.plies, & &1.flags) == Enum.map(before.plies, & &1.flags)
    assert after_.game_id == before.game_id
    assert after_.status == before.status
  end

  test "an event a board falls over on is set aside, and the rest is taken in", context do
    [one, two] = context.rows
    Boards.stop(one)
    clock = fn ms -> {:clock, %{white_ms: ms, black_ms: 1, running: :none}} end
    events = for n <- 1..30, do: {n, "COM1", 1_000 * n, clock.(n)}

    {0, state} = link(context)
    {30, state} = send_events(state, events)
    took = start_supervised!({Agent, fn -> [] end})
    start_supervised!({Fussy, took: took, port: one.port}, restart: :permanent)

    eventually(fn -> Waiting.count(context.bridge.id, "COM1") == 0 end)
    taken = took |> Agent.get(&Enum.reverse/1) |> Enum.uniq()
    assert taken == Enum.reject(1..30, &(&1 == 13))

    assert [%{level: "error"} = event] =
             Repo.all(from e in Log.Event, where: e.kind == "bridge.event_set_aside")

    assert AlnaslWeb.Words.log(event) =~ one.name
    # Kept for whoever looks into it.
    assert [%{seq: 13}] = Repo.all(Waiting)

    # And the other board plays on.
    later = for {seq, name, t, event} <- game(["COM2"]), do: {seq + 30, name, t, event}
    send_events(state, later)
    assert sans(two.id) == @sans
  end

  test "a board down for hours loses clock readings first, not moves", context do
    Application.put_env(:alnasl, :bridge_waiting_most, 100)
    on_exit(fn -> Application.delete_env(:alnasl, :bridge_waiting_most) end)
    [one, _two] = context.rows
    {0, state} = link(context)
    Boards.stop(one)

    moves = game(["COM1"])
    last = length(moves)
    polls = for n <- 1..400, do: {last + n, "COM1", 9_000_000 + n, {:poll, :ok}}
    send_events(state, moves ++ polls)
    assert Waiting.count(context.bridge.id, "COM1") <= 100

    {:ok, _pid} = Boards.start(Boards.get!(one.id))
    eventually(fn -> sans(one.id) == @sans end)
  end

  test "a board removed or switched off takes what waited for it along", context do
    [one, two] = context.rows
    {0, state} = link(context)
    for row <- [one, two], do: Boards.stop(row)
    events = game(["COM1", "COM2"])
    {acked, state} = send_events(state, events)
    assert Waiting.count(context.bridge.id, "COM1") > 0

    {:ok, _off} = Boards.update(Boards.get!(one.id), %{enabled: false})
    send_events(state, [{acked + 1, "COM1", 9_000_000, {:poll, :ok}}])
    assert Waiting.count(context.bridge.id, "COM1") == 0

    assert Waiting.count(context.bridge.id, "COM2") > 0
    Bridges.forget(Repo.get!(Bridges.Bridge, context.bridge.id))
    assert Repo.aggregate(Waiting, :count) == 0
  end
end
