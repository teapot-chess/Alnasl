defmodule Alnasl.CrossedClockTest do
  @moduledoc """
  A clock whose flag names the side that is WAITING. Seen in the hall on
  2026-11-30 on both boards of a daisy chain: the lever and the times agreed,
  the "who is to move" bits said the opposite, all game. The box found that
  out again after every press and counted two phantom presses each time, so
  it warned of a missing move after nearly every move and, on one board, gave
  every time to the wrong player.

  The recordings in `test/fixtures/clock/` are those boards, pieces and clock
  readings only, cut to the opening. `single-3` is the board beside them, on
  a cable of its own, whose flag was right.
  """

  use ExUnit.Case, async: true

  alias Alnasl.{Clock, Recorder, Session, Tracker}

  defp play(name) do
    {:ok, capture} = Recorder.read("test/fixtures/clock/#{name}.jsonl")
    {session, out} = Session.run(Session.new([]), capture.events, tail_ms: 5_500)

    # Each move's two times as they end up: restamped where the session said so.
    stamps =
      Enum.reduce(out, [], fn
        {_t, {:moves, plies}}, acc ->
          acc ++ Enum.map(plies, &{div(&1.clock.white_ms, 1000), div(&1.clock.black_ms, 1000)})

        {_t, {:clock_swapped, from}}, acc ->
          {kept, turned} = Enum.split(acc, from)
          kept ++ Enum.map(turned, fn {w, b} -> {b, w} end)

        _other, acc ->
          acc
      end)

    warnings =
      Enum.filter(out, fn
        {_t, event} -> elem(event, 0) == :warning
      end)

    {session, warnings, stamps}
  end

  # {White's seconds, Black's seconds} as each move is accepted: the mover's
  # time is the one that has just gone down.
  @games %{
    # The clock stands the other way round from DGT's own convention.
    "bus-turned-1" =>
      {~w(d4 d5 Bf4 Nc6 Nc3 e5 dxe5),
       [
         {5416, 5430},
         {5444, 4984},
         {5413, 5014},
         {5441, 5009},
         {5436, 5039},
         {5466, 5016},
         {5462, 5045}
       ]},
    # It stands as DGT has it, and a pawn is missing from the start.
    "bus-turned-2" =>
      {~w(e4 e5 Nf3 Nc6 Nc3 a5 b3),
       [
         {5233, 5430},
         {5233, 5193},
         {5158, 5223},
         {5187, 5220},
         {5180, 5249},
         {5210, 5199},
         {5203, 5229}
       ]},
    "single-3" =>
      {~w(e4 e5 Nf3 Nf6 Nxe5),
       [{5420, 5430}, {5450, 4976}, {5438, 5007}, {5468, 5003}, {5464, 5034}]}
  }

  for {name, {sans, times}} <- @games do
    test "#{name}: one press a move, no warning, every time its player's" do
      {session, warnings, stamps} = play(unquote(name))

      assert Tracker.sans(session.tracker) == unquote(sans)
      assert warnings == []
      assert session.clock.presses == length(unquote(sans))
      assert stamps == unquote(Macro.escape(times))
    end
  end

  defp read(clock, readings) do
    Enum.reduce(readings, clock, fn {w, b, running}, clock ->
      {clock, _pressed?} = Clock.update(clock, 0, %{white_ms: w, black_ms: b, running: running})
      clock
    end)
  end

  # The flag says White, Black's time goes down.
  @crossed [{60_000, 60_000, :white}, {60_000, 59_000, :white}, {60_000, 58_000, :white}]

  test "learned once: the next press is one press, and the right side runs at once" do
    clock = read(Clock.new(), @crossed)
    assert {clock.running, clock.presses, clock.crossed?} == {:black, 0, true}

    clock = read(clock, [{60_000, 60_000, :black}])
    assert {clock.running, clock.presses} == {:white, 1}

    clock = read(clock, [{59_000, 60_000, :black}, {58_000, 60_000, :black}])
    assert {clock.running, clock.presses} == {:white, 1}
  end

  test "one contradiction is counted, but nobody is warned about it yet" do
    clock = read(Clock.new(), Enum.take(@crossed, 2))
    assert clock.presses == 2
    assert Clock.sure_presses(clock) == 0

    # The flag's own side runs after all: it was two presses.
    clock = read(clock, [{59_000, 59_000, :white}])
    assert Clock.sure_presses(clock) == 2
    refute clock.crossed?
  end

  test "unlearned when the times say the flag is right again" do
    clock = read(Clock.new(), @crossed)
    clock = read(clock, [{59_000, 58_000, :white}, {58_000, 58_000, :white}])
    # Turned, the flag now says Black while White's time goes: twice.
    clock = read(clock, [{57_000, 58_000, :white}])

    refute clock.crossed?
    assert {clock.running, clock.presses} == {:white, 0}
  end

  test "a clock switched off forgets what it had learned" do
    clock = Clock.new() |> read(@crossed) |> Clock.off(0)
    refute clock.crossed?
  end
end
