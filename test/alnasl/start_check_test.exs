defmodule Alnasl.StartCheckTest do
  @moduledoc "What counts as a starting position set up wrong, and what does not."

  use ExUnit.Case, async: true

  alias Alnasl.{Chess, Position, StartCheck}

  @start Position.start()

  defp sq(name), do: Position.square_index(name)
  defp put(board, name, piece), do: put_elem(board, sq(name), piece)
  defp swap(board, a, b), do: board |> put(a, elem(board, sq(b))) |> put(b, elem(board, sq(a)))

  defp after_moves(sans) do
    {:ok, plies} = Chess.replay(Chess.start_fen(), sans)
    Position.from_fen(List.last(plies).fen)
  end

  defp mistake(board), do: StartCheck.mistake(@start, board)

  describe "a setup mistake" do
    test "Black's king and queen swapped (the hall, 2026-11-29)" do
      assert [{:swapped, {:b, :q}, _, {:b, :k}, _}] = mistake(swap(@start, "d8", "e8"))
    end

    test "a bishop and a knight swapped" do
      assert [{:swapped, {:w, :n}, _, {:w, :b}, _}] = mistake(swap(@start, "b1", "c1"))
    end

    test "a pawn missing" do
      assert mistake(put(@start, "e2", nil)) == [{:wrong, sq("e2"), {:w, :p}, nil}]
    end

    test "a pawn missing and a king and queen swapped" do
      assert [_, _] = mistake(@start |> put("f7", nil) |> swap("d1", "e1"))
    end

    test "an extra queen, on the board somewhere in the middle" do
      assert mistake(put(@start, "d4", {:w, :q})) == [{:wrong, sq("d4"), nil, {:w, :q}}]
    end

    test "a pawn missing and a queen standing in for it" do
      assert [{:wrong, _, {:b, :p}, {:b, :q}}] = mistake(put(@start, "c7", {:b, :q}))
    end

    test "a whole colour on the wrong ranks: pawns behind the pieces" do
      board =
        Enum.reduce(~w(a b c d e f g h), @start, fn file, board ->
          swap(board, file <> "1", file <> "2")
        end)

      findings = mistake(board)
      assert length(findings) == 8
      assert Enum.all?(findings, &match?({:swapped, _, _, _, _}, &1))
    end

    test "the two colours on each other's side" do
      board =
        @start
        |> Tuple.to_list()
        |> Enum.map(fn
          nil -> nil
          {:w, kind} -> {:b, kind}
          {:b, kind} -> {:w, kind}
        end)
        |> List.to_tuple()

      assert [_ | _] = mistake(board)
    end

    test "turned round and a king and queen swapped: read on the board turned back" do
      board = @start |> swap("d8", "e8") |> Position.rotate()
      assert [:turned, {:swapped, {:b, :q}, _, {:b, :k}, _}] = mistake(board)
    end
  end

  describe "not a setup mistake" do
    test "the starting position" do
      assert mistake(@start) == nil
    end

    test "the starting position turned round: the board server turns that by itself" do
      assert mistake(Position.rotate(@start)) == nil
    end

    test "a genuine first move" do
      assert mistake(after_moves(~w(e4))) == nil
      assert mistake(after_moves(~w(Nf3))) == nil
    end

    test "several first moves nobody saw" do
      assert mistake(after_moves(~w(e4 e5 Nf3 Nc6))) == nil
      assert mistake(after_moves(~w(Nf3 Nf6 Nc3))) == nil
    end

    test "a game in progress" do
      assert mistake(after_moves(~w(e4 e5 Nf3 Nc6 Bb5 a6 Ba4 Nf6 O-O Be7))) == nil
    end

    test "a first move over a setup mistake looks like a game: the board server keeps that red" do
      assert mistake(@start |> swap("d8", "e8") |> put("e2", nil) |> put("e4", {:w, :p})) == nil
    end

    test "a board half set up, and an endgame with the kings at home" do
      half = Enum.reduce(~w(a b c d e f g h), @start, &put(&2, &1 <> "7", nil))
      assert mistake(put(half, "a2", nil)) == nil
      assert mistake(Position.from_fen("4k3/8/8/8/8/8/8/R3K3 w Q - 0 1")) == nil
    end

    test "too many spare pieces is no setup" do
      board = @start |> put("d4", {:w, :q}) |> put("e4", {:w, :q}) |> put("d5", {:b, :q})
      assert mistake(board) == nil
    end

    test "a game that starts elsewhere has no starting area to compare with" do
      odds = put(@start, "d1", nil)
      assert StartCheck.mistake(odds, swap(odds, "b1", "c1")) == nil
    end
  end
end
