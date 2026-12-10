defmodule Alnasl.ProvisionalMoveTest do
  @moduledoc """
  The last move is the mover's until the mover presses.

  Table 2, 2026-12-04, move 19: after Black's e5 White set the bishop from
  f4 down on h6, left it there two seconds, put it back on f4, thought, and
  played Be3 - and only then pressed. The box took Bh6 as played; the
  bishop going back read as White moving twice ("out of turn", twice, as
  errors), and the press made Be3 a guess, marked so.

  The clock that night counted presses the players never made (its flag named
  the waiting side), so the box believed the clock had been pressed for a
  move the game did not have - and a position come round again is not a
  takeback then. With the mover's own clock still running, nobody has
  pressed for that move: it is still being decided, and taking the piece
  back, or moving it elsewhere, replaces it without a word.

  The recording is `test/fixtures/clock/provisional-1204-table2.jsonl`:
  the readings of those forty seconds, pieces and clock, nothing else.
  """

  use ExUnit.Case, async: true

  alias Alnasl.{Recorder, Tracker}

  # The game before Black's e5.
  @before ~w(e4 c5 Nf3 Nc6 Bc4 e6 Nc3 a6 d3 b5 Bb3 Qc7 Be3 Nf6 h3 Be7 a4 b4 Ne2
             Bb7 Bf4 d6 O-O O-O Qd2 Rad8 Rfe1 Qb6 Rad1 Na5 Nc1 Bc6 Na2 Nxb3 cxb3)

  # Plays the recording through a tracker restored to `@before`, the clock's
  # presses counted from `presses` on, every change of side one press -
  # as `Alnasl.Session` tells the tracker.
  defp play(presses) do
    {:ok, capture} = Recorder.read("test/fixtures/clock/provisional-1204-table2.jsonl")
    tr = Tracker.restore([], @before) |> Tracker.presses(presses, 0)

    {tr, _running, presses, out} =
      Enum.reduce(capture.events, {tr, nil, presses, []}, fn {t, event},
                                                             {tr, running, presses, out} ->
        {tr, out} = tick_until(tr, t, out)

        case event do
          {:position, board} ->
            {tr, events} = Tracker.observe(tr, t, board)
            {tr, running, presses, out ++ events}

          {:clock, %{running: now}} when running != nil and now != running ->
            presses = presses + 1
            {tr, events} = tr |> Tracker.presses(presses, t) |> Tracker.press(t)
            {tr, now, presses, out ++ events}

          {:clock, %{running: now}} ->
            {tr, now, presses, out}
        end
      end)

    {tr, out} = tick_until(tr, 10_000_000, out)
    {tr, presses, out}
  end

  defp tick_until(tr, t, out) do
    case Tracker.deadline(tr) do
      due when is_integer(due) and due < t ->
        {tr, events} = Tracker.tick(tr, due)
        tick_until(tr, t, out ++ events)

      _none ->
        {tr, out}
    end
  end

  defp out_of_turn?(events),
    do: Enum.any?(events, &match?({:status, :out_of_sync, {:out_of_turn, _}}, &1))

  for {what, extra} <- [
        {"counted right", 0},
        {"counted two too many", 2},
        {"counted three too many", 3}
      ] do
    test "Bh6, back to f4, Be3, press - with the presses #{what}: the game is e5 Be3, unmarked" do
      {tr, _presses, events} = play(length(@before) + unquote(extra))

      assert Enum.drop(Tracker.sans(tr), length(@before)) == ~w(e5 Be3)
      assert List.last(tr.plies).flags == []
      refute out_of_turn?(events)
    end
  end

  test "the mover's until pressed for: provisional while the mover's clock runs, not after" do
    count = length(@before) + 1
    tr = Tracker.restore([], @before ++ ~w(e5)) |> Tracker.presses(count, 0)
    bh6 = Tracker.restore([], @before ++ ~w(e5 Bh6)).phys

    {tr, _} = Tracker.observe(tr, 1_000, bh6)
    {tr, _} = Tracker.tick(tr, 5_000)
    assert List.last(Tracker.sans(tr)) == "Bh6"
    assert Tracker.provisional?(tr)

    {tr, _} = tr |> Tracker.presses(count + 1, 6_000) |> Tracker.press(6_000)
    refute Tracker.provisional?(tr)

    # No clock at all: nothing is provisional, as before.
    tr = Tracker.restore([], @before ++ ~w(e5))
    {tr, _} = Tracker.observe(tr, 1_000, bh6)
    {tr, _} = Tracker.tick(tr, 5_000)
    refute Tracker.provisional?(tr)
  end
end
