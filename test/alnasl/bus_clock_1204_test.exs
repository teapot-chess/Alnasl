defmodule Alnasl.BusClock1204Test do
  @moduledoc """
  Ten boards on one bus, 2026-12-04, round 2 of a club evening, 90 min +
  30 s. Every clock's flag named the waiting side from the first reading to
  the last. The box took the flag's word before the first move, turned the
  clocks of tables 3, 6 and 9 round, and only turned them back after Black's
  second press - many minutes on the results site with White's time
  counting down while Black thought. The same flag made the first press
  read as three, so "Move missing?" came up on most boards at move one and
  stayed on two of them all game.

  The recordings in `test/fixtures/clock/bus-1204-*.jsonl` are three of
  those boards (pieces, clock readings and the link line, cut to the
  opening). Table 3 and table 7 had White move and press within seconds of
  the clock being started; table 5 had a reading in between.
  """

  use ExUnit.Case, async: true

  alias Alnasl.{Clock, Recorder, Session, Tracker}

  @base 5_430_000

  defp play(name, opts \\ []) do
    {:ok, capture} = Recorder.read("test/fixtures/clock/#{name}.jsonl")
    {session, out} = Session.run(Session.new(opts), capture.events, tail_ms: 2_000)

    # Each move's two times as they end up: restamped where the session said so.
    stamps =
      Enum.reduce(out, [], fn
        {_t, {:moves, plies}}, acc ->
          acc ++ Enum.map(plies, &{&1.clock.white_ms, &1.clock.black_ms})

        {_t, {:clock_swapped, from}}, acc ->
          {kept, turned} = Enum.split(acc, from)
          kept ++ Enum.map(turned, fn {w, b} -> {b, w} end)

        _other, acc ->
          acc
      end)

    events = Enum.map(out, &elem(&1, 1))
    {session, events, stamps}
  end

  # A move is stamped as it is accepted, the mover's time still running.
  # Since the move before, the mover's time can only have gone down; the
  # other side's has gone UP, by the increment of the press that ended its
  # own move (30 s, against a second or two between that stamp and that
  # press). The first move: White's time down, Black's untouched.
  defp every_time_its_players?([{w0, b0} | _] = stamps) do
    w0 <= @base and b0 == @base and
      stamps
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.with_index(1)
      |> Enum.all?(fn {[{pw, pb}, {w, b}], i} ->
        if rem(i, 2) == 0, do: w <= pw and b > pb, else: b <= pb and w > pw
      end)
  end

  for table <- [3, 5, 7] do
    test "table #{table}: one press a move, no warning, every time its player's" do
      {session, events, stamps} = play("bus-1204-table#{unquote(table)}")

      assert length(session.tracker.plies) >= 4
      assert Clock.sure_presses(session.clock) == length(session.tracker.plies)
      refute Enum.any?(events, &(elem(&1, 0) == :warning))
      assert session.clock.crossed?
      refute session.swapped?
      assert every_time_its_players?(stamps)

      # Black to move or White to move: the clock runs for the side to move.
      to_move = if rem(length(session.tracker.plies), 2) == 0, do: :white, else: :black
      assert session.clock.running == to_move

      # Settled, and said so once, for the board to remember.
      assert session.settled?
      assert Enum.count(events, &match?({:clock_settled, false}, &1)) == 1
    end
  end

  test "table 3: turned on the flag's word, turned back at White's first press, not Black's second" do
    {_session, events, _stamps} = play("bus-1204-table3")

    swaps = for {:clock_swapped, from} <- events, do: from
    assert swaps == [0]

    # The swap comes with the first move, before any of Black's.
    before = Enum.take_while(events, &(not match?({:clock_swapped, _}, &1)))
    sans = for {:moves, plies} <- before, ply <- plies, do: ply.san
    assert sans == ["d4"]
  end

  test "remembered the right way round, the flag turns nothing at all" do
    for table <- [3, 5, 7] do
      {session, events, stamps} = play("bus-1204-table#{table}", clock_turned: false)

      refute Enum.any?(events, &match?({:clock_swapped, _}, &1))
      refute Enum.any?(events, &(elem(&1, 0) == :warning))
      assert every_time_its_players?(stamps)
      assert Tracker.sans(session.tracker) != []
    end
  end

  test "remembered the wrong way round, the times put it right before the first move" do
    {session, events, stamps} = play("bus-1204-table5", clock_turned: true)

    refute session.swapped?
    refute Enum.any?(events, &match?({:clock_swapped, _}, &1))
    assert every_time_its_players?(stamps)
    assert [{:clock_settled, false}] = for({:clock_settled, _} = e <- events, do: e)
  end
end
