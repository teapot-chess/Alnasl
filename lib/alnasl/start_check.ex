defmodule Alnasl.StartCheck do
  @moduledoc """
  Is what stands on a board a starting position set up wrong?

  Pure. The question the box asks before it lets a game begin from the
  pieces as they stand (a clock started over them, or "Play without a
  clock" at the round's start time): a king and queen swapped is not a
  position anybody means to play, it is a setup to put right.

  ## The definition

  `mistake(expected, seen)` gives the findings - `Alnasl.Position.problems/2`
  entries, with a leading `:turned` when they read better on the board
  turned round - when ALL of these hold, and `nil` otherwise:

  1. `expected` is the standard starting position. A game the arbiter
     chose to start elsewhere (an odds game, a resumed one) has no
     "starting area" to compare with, and is left alone;
  2. `seen` is not `expected`, nor `expected` turned round (that is a board
     plugged in the other way, which `Alnasl.BoardServer` turns by itself);
  3. nothing looks like a game in progress: every piece standing on ranks
     3 to 6 is a piece the set has too many of. A pawn on e4 with all eight
     pawns there is 1.e4; a third knight on f3 is a spare one;
  4. only a few pieces are wrong: at most 8 missing and at most 2
     extra, counted by kind and colour. Swaps and misplacements inside the
     starting area cost nothing: a whole colour set up on the wrong ranks
     is still a setup, however many squares it differs on.

  Read on the board as it is and on the board turned round; the reading
  with fewer findings wins, the board as it is on a tie.

  ## What it is not

  A real game reaches a board with every piece back on ranks 1, 2, 7 and 8
  only by knights going out, taking a pawn on its home square and coming
  back: five plies at the least, and by then the board's memory or the
  box's recording has the moves (they are asked first). That is the one
  way this can call a game a setup, and the arbiter's "Start from this
  position" is the way out of it.
  """

  alias Alnasl.Position

  @max_missing 8
  @max_extra 2

  @type finding :: :turned | tuple()

  @doc "The most pieces that may be missing for a board to count as a setup."
  def max_missing, do: @max_missing

  @doc "The most extra pieces."
  def max_extra, do: @max_extra

  @doc """
  The findings when `seen` is a starting position set up wrong (see the
  module doc), `nil` when it is not one.
  """
  @spec mistake(tuple(), tuple()) :: [finding] | nil
  def mistake(expected, seen) do
    cond do
      expected != Position.start() -> nil
      seen == expected -> nil
      seen == Position.rotate(expected) -> nil
      true -> best(findings(expected, seen), findings(expected, Position.rotate(seen)))
    end
  end

  @doc "Is `seen` a starting position set up wrong? (`mistake/2`)"
  def mistake?(expected, seen), do: mistake(expected, seen) != nil

  defp best(nil, nil), do: nil
  defp best(direct, nil), do: direct
  defp best(nil, turned), do: [:turned | turned]

  defp best(direct, turned),
    do: if(length(turned) < length(direct), do: [:turned | turned], else: direct)

  defp findings(expected, seen) do
    want = tally(expected)
    have = tally(seen)
    kinds = Map.keys(want) ++ Map.keys(have)

    missing =
      Enum.sum(for k <- Enum.uniq(kinds), do: max(0, Map.get(want, k, 0) - Map.get(have, k, 0)))

    extra =
      Enum.sum(for k <- Enum.uniq(kinds), do: max(0, Map.get(have, k, 0) - Map.get(want, k, 0)))

    if missing <= @max_missing and extra <= @max_extra and no_game?(expected, seen, want, have),
      do: Position.problems(expected, seen)
  end

  # Ranks 3 to 6 are squares 16 to 47. A piece standing there that the
  # starting position does not have there must be a spare: more of its
  # kind on the board than the set has.
  defp no_game?(expected, seen, want, have) do
    16..47
    |> Enum.map(&elem(seen, &1))
    |> Enum.zip(Enum.map(16..47, &elem(expected, &1)))
    |> Enum.flat_map(fn
      {nil, _} -> []
      {piece, piece} -> []
      {piece, _other} -> [piece]
    end)
    |> Enum.frequencies()
    |> Enum.all?(fn {piece, n} -> n <= Map.get(have, piece, 0) - Map.get(want, piece, 0) end)
  end

  defp tally(board), do: board |> Tuple.to_list() |> Enum.reject(&is_nil/1) |> Enum.frequencies()
end
