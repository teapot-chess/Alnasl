defmodule Alnasl.TouchesTest do
  @moduledoc "A piece lifted and put back: what counts as one, and what is only a move in progress."

  use ExUnit.Case, async: true

  alias Alnasl.{Chess, Position, Touches}

  defp sq(name), do: Position.square_index(name)
  defp without(board, names), do: Enum.reduce(names, board, &put_elem(&2, sq(&1), nil))
  defp put(board, name, piece), do: put_elem(board, sq(name), piece)

  # Reads each `{ms, board}` after the starting position, against a game that
  # has `plies` and stands on `game_board` at that moment.
  defp run(readings, start \\ Position.start()) do
    {_air, _before, back} =
      Enum.reduce(readings, {%{}, start, []}, fn reading, {air, before, back} ->
        {t, seen, plies, game_board} =
          case reading do
            {t, seen} -> {t, seen, [], start}
            {t, seen, plies, game_board} -> {t, seen, plies, game_board}
          end

        {air, found} =
          Touches.read(air, before, seen, %{t: t, game: 1, plies: plies, board: game_board})

        {air, seen, back ++ found}
      end)

    back
  end

  defp ply(from, to), do: %{from: sq(from), to: sq(to)}

  test "lifted and put back" do
    start = Position.start()
    g1 = sq("g1")

    assert [%{square: ^g1, piece: {:w, :n}, ms: 2_000}] =
             run([{0, without(start, ["g1"])}, {2_000, start}])
  end

  test "a flicker is not a touch" do
    start = Position.start()
    assert run([{0, without(start, ["g1"])}, {100, start}]) == []
  end

  test "a piece lifted and moved is not a touch" do
    start = Position.start()
    moved = start |> without(["e2"]) |> put("e4", {:w, :p})

    assert run([
             {0, without(start, ["e2"])},
             {800, moved, [ply("e2", "e4")], moved}
           ]) == []
  end

  test "touched, put back, and another piece moved: one touch" do
    start = Position.start()
    d2 = sq("d2")
    moved = start |> without(["e2"]) |> put("e4", {:w, :p})

    assert [%{square: ^d2}] =
             run([
               {0, without(start, ["d2"])},
               {900, start},
               {2_000, without(start, ["e2"])},
               {2_600, moved, [ply("e2", "e4")], moved}
             ])
  end

  test "a knight that goes out and comes home has not been put back" do
    start = Position.start()
    out = start |> without(["g1"]) |> put("f3", {:w, :n})
    away = [ply("g1", "f3")]
    home = away ++ [ply("f3", "g1")]

    assert run([
             {0, without(start, ["g1"])},
             {500, out, away, out},
             {5_000, without(out, ["f3"]), away, out},
             {5_600, start, home, start}
           ]) == []
  end

  test "a move taken back is the tracker's business" do
    start = Position.start()
    moved = start |> without(["e2"]) |> put("e4", {:w, :p})
    played = [ply("e2", "e4")]

    assert run([
             {0, without(start, ["e2"])},
             {500, moved, played, moved},
             {3_000, without(moved, ["e4"]), played, moved},
             {3_600, start, [], start}
           ]) == []
  end

  test "lifted the moment it arrived, before the move was read" do
    {:ok, plies} = Chess.replay(Chess.start_fen(), ["e4"])
    after_e4 = Position.from_fen(List.last(plies).fen)
    start = Position.start()
    e4 = sq("e4")

    assert [%{square: ^e4}] =
             run([
               {0, without(start, ["e2"])},
               {400, after_e4, [], start},
               {500, without(after_e4, ["e4"]), [], start},
               {1_500, after_e4, [ply("e2", "e4")], after_e4}
             ])
  end

  test "a piece taken off and replaced by the taker is not a touch" do
    start = Position.start()
    taken = put(start, "e7", {:w, :p})

    assert run([{0, without(start, ["e7"])}, {900, taken}]) == []
  end

  test "half the board in the air is somebody tidying up" do
    start = Position.start()
    names = ~w(a2 b2 c2 d2 e2)

    {readings, _board} =
      Enum.map_reduce(Enum.with_index(names), start, fn {name, i}, board ->
        board = without(board, [name])
        {{i * 100, board}, board}
      end)

    assert run(readings ++ [{3_000, start}]) == []
  end
end
