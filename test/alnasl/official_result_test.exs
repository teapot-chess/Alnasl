defmodule Alnasl.OfficialResultTest do
  @moduledoc """
  A result entered in OpenPairings is final: the game of that pairing is
  closed with it on the box, its board no longer read for it, the box's own
  idea of the result gone, and that result - and no other - reported back.
  Taken away again (entered on the wrong board), the game is open as it was.
  Only the same pairing's result does it; a forfeit closes a game with its
  moves as they are, a postponement closes nothing.
  """

  use Alnasl.HallCase

  import Alnasl.LinkHelpers

  alias Alnasl.{FakeOpenPairings, Tables, Tournaments}
  alias Alnasl.Destination.OpenPairings, as: Report

  setup do
    pairing_program()
    open = linked(17, name: "Open", boards: 2)

    boards =
      for n <- 1..2 do
        board = fake_dgt("FAKE#{n}")
        {:ok, board} = Tables.set_table(board, n)
        board
      end

    {:ok, _} = Tournaments.assign_tables(open, 1, 2)
    for board <- boards, do: eventually(fn -> Boards.snapshot(board.id).connected? end)
    [a, b] = Enum.map(boards, &Boards.get!(&1.id))
    eventually(fn -> Boards.snapshot(a.id).white == "IM Open Player 1" end)
    {:ok, open: open, a: a, b: b}
  end

  # The arbiter enters `result` for board `no` of round 1 in OpenPairings
  # (`nil` takes it away), and the box hears of it.
  defp enter(no, result) do
    FakeOpenPairings.boards(17, 1, fn boards ->
      Enum.map(boards, &if(&1["board"] == no, do: Map.put(&1, "result", result), else: &1))
    end)

    poll()
  end

  defp game(open, no), do: Games.current(open.id, 1, no)

  # Waits until the board has read `position`, whatever it makes of it.
  defp shown(port, board_id, position) do
    set_pieces(port, position)
    eventually(fn -> Boards.snapshot(board_id)[:raw] == Alnasl.Position.to_text(position) end)
  end

  test "closes the game with it; what the board shows afterwards changes nothing", ctx do
    %{open: open, a: a} = ctx
    play_on("FAKE1", a.id, ~w(e4 e5 Nf3))

    enter(1, "1-0")

    game = game(open, 1)
    assert {game.status, game.result, game.official} == {"finished", "1-0", "1-0"}
    assert game.suggestion == nil
    assert Games.sans(game) == ~w(e4 e5 Nf3)
    eventually(fn -> Boards.snapshot(a.id).game_status == "finished" end)
    # Moves were still being made a moment ago: followed, and said.
    assert "result.official_early" in log_kinds()

    # The players go over it: nothing is added.
    [_, _, _, after_nc6, after_bb5] = boards_after(~w(e4 e5 Nf3 Nc6 Bb5))
    shown("FAKE1", a.id, after_nc6)
    shown("FAKE1", a.id, after_bb5)
    assert Games.sans(game(open, 1)) == ~w(e4 e5 Nf3)
    assert sans(a.id) == ~w(e4 e5 Nf3)
    assert Boards.snapshot(a.id).game_status == "finished"

    # Another result on the box is refused; the same one is not.
    assert {:error, :official} = Boards.set_result(a.id, "0-1")
    assert game(open, 1).result == "1-0"

    # And that result is what goes back.
    Report.deliver()
    assert %{"status" => "finished", "result" => "1-0"} = FakeOpenPairings.game(17, "g17r1b1s0")
  end

  test "a forfeit closes the game as it is, without a result of its own", ctx do
    %{open: open, b: b} = ctx

    enter(2, "1-0FF")

    game = game(open, 2)
    assert {game.status, game.result, game.official} == {"finished", "*", "1-0FF"}
    assert Games.sans(game) == []
    eventually(fn -> Boards.snapshot(b.id).game_status == "finished" end)
    assert "result.official" in log_kinds()
  end

  test "a game half recorded keeps its moves as they are", ctx do
    %{open: open, a: a} = ctx
    play_on("FAKE1", a.id, ~w(d4 d5))

    enter(1, "1/2-1/2")

    game = game(open, 1)
    assert {game.result, Games.sans(game)} == {"1/2-1/2", ~w(d4 d5)}
  end

  test "a postponed game is not closed", ctx do
    %{open: open, a: a} = ctx
    play_on("FAKE1", a.id, ~w(e4))

    enter(1, "*")

    game = game(open, 1)
    assert {game.status, game.official} == {"live", nil}
    play_on("FAKE1", a.id, ~w(e5), ~w(e4))
  end

  test "only that pairing's result: another board's, or a pairing changed under the game", ctx do
    %{open: open, a: a} = ctx
    play_on("FAKE1", a.id, ~w(c4))

    enter(2, "0-1")
    assert game(open, 1).status == "live"
    assert game(open, 2).official == "0-1"

    # Board 1 is paired again, the colours the other way round, and a result
    # entered for that: the game on the board is not that pairing's.
    FakeOpenPairings.boards(17, 1, fn boards ->
      Enum.map(boards, fn board ->
        if board["board"] == 1,
          do: %{board | "white" => 17_002, "black" => 17_001, "result" => "1-0"},
          else: board
      end)
    end)

    poll()

    game = game(open, 1)
    assert game.status == "live" and game.official == nil
    assert game.pairing_flag == "changed"
  end

  test "taken away again: the game is open as it was, and goes on with a move pressed for", ctx do
    %{open: open, a: a} = ctx
    set_clock("FAKE1", :white)
    play_on("FAKE1", a.id, ~w(e4))
    set_clock("FAKE1", :black)
    play_on("FAKE1", a.id, ~w(e5), ~w(e4))
    set_clock("FAKE1", :white)

    enter(1, "0-1")
    assert game(open, 1).status == "finished"

    # Gone over meanwhile: two moves further.
    [_, _, nf3, nc6] = boards_after(~w(e4 e5 Nf3 Nc6))
    shown("FAKE1", a.id, nc6)

    enter(1, nil)

    game = game(open, 1)
    assert {game.status, game.result, game.official} == {"live", nil, nil}
    assert Games.sans(game) == ~w(e4 e5)
    assert "result.official_removed" in log_kinds()
    assert sans(a.id) == ~w(e4 e5)

    # The board put back to the game and a move on, pressed for: followed.
    shown("FAKE1", a.id, nf3)
    set_clock("FAKE1", :black)
    eventually(fn -> sans(a.id) == ~w(e4 e5 Nf3) end)
  end
end
