defmodule Alnasl.MissingFromStartTest do
  @moduledoc """
  A piece missing from the start: the hall, 2026-11-29, board 4. The b2
  pawn was never seen on the board; the game was played as if it stood
  there, and it turned up on b3 some twenty moves later. The tracker
  follows the game as if the piece were there, and nothing else is
  invented.
  """

  use ExUnit.Case, async: true

  alias Alnasl.{Chess, Position, Tracker}

  defp sq(name), do: Position.square_index(name)
  defp lift(board, square), do: put_elem(board, sq(square), nil)
  defp put(board, square, piece), do: put_elem(board, sq(square), piece)

  defp after_sans(sans, start \\ Chess.start_fen()) do
    case sans do
      [] ->
        Position.from_fen(start)

      _some ->
        {:ok, plies} = Chess.replay(start, sans)
        Position.from_fen(List.last(plies).fen)
    end
  end

  # Plays `sans` over a board that does not show `gone`, each move pressed
  # on the clock, and returns the tracker, the time and every event.
  defp play(gone, sans, opts \\ []) do
    hide = fn board -> Enum.reduce(gone, board, &lift(&2, &1)) end
    {tr, ev} = Tracker.observe(Tracker.new(opts), 0, hide.(Position.start()))
    {tr, more} = Tracker.tick(tr, 30_000)

    Enum.reduce(Enum.with_index(sans, 1), {tr, 30_000, ev ++ more}, fn {_san, i}, {tr, t, ev} ->
      board = hide.(after_sans(Enum.take(sans, i)))
      {tr, a} = Tracker.observe(tr, t + 1_000, board)
      {tr, b} = Tracker.press(tr, t + 1_500)
      {tr, t + 5_000, ev ++ a ++ b}
    end)
  end

  defp starts(tr), do: for(%{start: true, square: sq} <- Tracker.unseen(tr), do: sq)

  test "before the first move nothing is assumed and nothing begins" do
    {tr, _t, events} = play(["b2"], [])
    assert Tracker.sans(tr) == []
    assert Tracker.unseen(tr) == []
    refute Enum.any?(events, &match?({:moves, _}, &1))
  end

  test "once a move is made the missing pawn is taken to stand on b2" do
    {tr, _t, events} = play(["b2"], ~w(e4 e5 Nf3))
    assert Tracker.sans(tr) == ~w(e4 e5 Nf3)
    assert starts(tr) == [sq("b2")]

    assert [{:unseen, [%{square: square, piece: {:w, :p}, start: true}]} | _] =
             for({:unseen, _} = e <- events, do: e)

    assert square == sq("b2")
    assert tr.status == :live
  end

  test "two pieces missing, the first move lifting a third: both assumed, the move counts" do
    {tr, _t, _events} = play(["b2", "g8"], ~w(e4 e5 Nf3 Nc6))
    assert Tracker.sans(tr) == ~w(e4 e5 Nf3 Nc6)
    assert Enum.sort(starts(tr)) == Enum.sort([sq("b2"), sq("g8")])
  end

  test "three missing is a setup nobody finished: nothing is assumed" do
    {tr, _t, _events} = play(["b2", "g8", "a7"], ~w(e4))
    assert Tracker.sans(tr) == []
  end

  test "a king is never one missing from the start" do
    # (What an unseen king pressed over is, is "A piece not seen"'s business.)
    {tr, _t, _events} = play(["e8"], ~w(e4))
    assert starts(tr) == []
  end

  test "the pawn appears on b2: there all along, no move" do
    {tr, t, _} = play(["b2"], ~w(e4 e5))
    {tr, _} = Tracker.observe(tr, t, after_sans(~w(e4 e5)))
    {tr, _} = Tracker.tick(tr, t + 3_000)
    assert Tracker.sans(tr) == ~w(e4 e5)
    assert Tracker.unseen(tr) == []
  end

  test "the pawn appears on b3 on White's turn: that was the move" do
    {tr, t, _} = play(["b2"], ~w(e4 e5))
    {tr, _} = Tracker.observe(tr, t, after_sans(~w(e4 e5 b3)))
    {tr, _} = Tracker.press(tr, t + 500)
    assert Tracker.sans(tr) == ~w(e4 e5 b3)
    assert Tracker.unseen(tr) == []
  end

  test "a move only an empty b2 allows is named, not explained" do
    {tr, t, _} = play(["b2"], ~w(e3 e5))
    # The c1 bishop to a3: through b2, where the pawn is assumed.
    board = after_sans(~w(e3 e5)) |> lift("b2") |> lift("c1") |> put("a3", {:w, :b})
    {tr, _} = Tracker.observe(tr, t, board)
    {tr, _} = Tracker.press(tr, t + 500)
    {tr, events} = Tracker.tick(tr, t + 10_000)
    assert Tracker.sans(tr) == ~w(e3 e5)
    assert starts(tr) == [sq("b2")]

    assert {:out_of_sync, {:not_there, %{square: square, san: "Ba3"}}} =
             {tr.status, tr.detail}

    assert square == sq("b2")
    refute Enum.any?(events, &match?({:moves, _}, &1))
  end

  test "a bishop takes on b2: followed, marked, and said to read like a move to an empty square" do
    {tr, t, _} = play(["b2"], ~w(e4 g6 Nf3 Bg7 a3))
    board = after_sans(~w(e4 g6 Nf3 Bg7 a3 Bxb2))
    {tr, _} = Tracker.observe(tr, t, board)
    {tr, _} = Tracker.press(tr, t + 500)
    assert Tracker.sans(tr) == ~w(e4 g6 Nf3 Bg7 a3 Bxb2)
    last = List.last(tr.plies)
    assert :took_unseen in last.flags and :as_if_empty in last.flags
    assert Tracker.unseen(tr) == []
  end

  test "a pawn takes on b2: followed and marked, it cannot have gone there otherwise" do
    sans = ~w(Nf3 a5 Ng1 a4 Nf3 a3 Ng1)
    {tr, t, _} = play(["b2"], sans)
    {tr, _} = Tracker.observe(tr, t, after_sans(sans ++ ~w(axb2)))
    {tr, _} = Tracker.press(tr, t + 500)
    assert Tracker.sans(tr) == sans ++ ~w(axb2)
    flags = List.last(tr.plies).flags
    assert :took_unseen in flags and :as_if_empty not in flags
  end

  test "restored from a stored game, the missing pawn is still assumed" do
    {tr, _t, _} = play(["b2"], ~w(e4 e5))
    piece = %{square: sq("b2"), piece: {:w, :p}}
    again = Tracker.restore([missing: [piece]], tr.plies)
    assert starts(again) == [sq("b2")]
    assert Tracker.sans(again) == ~w(e4 e5)

    # Taken all the way back, nothing is assumed.
    {back, _} = Tracker.undo(again, 100_000, 2)
    assert Tracker.unseen(back) == []
  end

  test "played without the piece: the moves stay, and a move only that allows is found" do
    {tr, t, _} = play(["b2"], ~w(e3 e5))
    board = after_sans(~w(e3 e5)) |> lift("b2") |> lift("c1") |> put("a3", {:w, :b})
    {tr, _} = Tracker.observe(tr, t, board)
    {tr, _} = Tracker.tick(tr, t + 10_000)
    fen = Position.fen(lift(Position.start(), "b2"), :w)

    assert {:ok, {rebased, events}} = Tracker.rebase(tr, t + 10_000, fen, tr.plies)
    assert rebased.start_fen == Chess.to_fen(elem(Chess.parse_fen(fen), 1))
    assert Tracker.unseen(rebased) == []
    assert [{:moves, [%{san: "Ba3"}]} | _] = for({:moves, _} = e <- events, do: e)
    assert Tracker.sans(rebased) == ~w(e3 e5 Ba3)
  end

  test "played without the piece, when a move needs it: the move is named and nothing changes" do
    # Without the d2 pawn, 2...Bb4 is check and 3.a3 does not answer it.
    {tr, _t, _} = play(["d2"], ~w(e4 e5 Nf3 Bb4 a3))
    assert Tracker.sans(tr) == ~w(e4 e5 Nf3 Bb4 a3)
    fen = Position.fen(lift(Position.start(), "d2"), :w)
    assert {:error, {5, _message}} = Tracker.rebase(tr, 99_000, fen, tr.plies)
  end
end
