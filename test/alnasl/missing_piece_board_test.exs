defmodule Alnasl.MissingPieceBoardTest do
  @moduledoc """
  A piece missing from the start, on a board: "Wrong start position" until
  a move is made, then the game is followed as if the piece stood there,
  with a warning that stays until the arbiter answers - "Piece not
  detected", or "Played without this piece (odds)".
  """

  use Alnasl.HallCase

  defp sq(name), do: Position.square_index(name)
  defp lift(board, square), do: put_elem(board, sq(square), nil)

  defp without_b2(sans) do
    board = if sans == [], do: Position.start(), else: List.last(boards_after(sans))
    lift(board, "b2")
  end

  # The clock started on White's half over the board without b2, and 1.e4
  # played and pressed.
  defp first_move do
    board = fake_dgt("FAKE1", %{round: 1, board_no: 1})
    set_pieces("FAKE1", without_b2([]))
    eventually(fn -> Boards.snapshot(board.id).status == :wrong_start end)
    set_clock("FAKE1", :white, 5_400_000, 5_400_000)
    eventually(fn -> "game.wrong_start" in log_kinds() end, 12_000)

    set_pieces("FAKE1", without_b2(~w(e4)))
    set_clock("FAKE1", :black, 5_390_000, 5_400_000)
    eventually(fn -> sans(board.id) == ~w(e4) end)
    board
  end

  test "before the first move: wrong start, nothing saved" do
    board = fake_dgt("FAKE1", %{round: 1, board_no: 1})
    set_pieces("FAKE1", without_b2([]))
    eventually(fn -> Boards.snapshot(board.id).status == :wrong_start end)
    snapshot = Boards.snapshot(board.id)
    assert snapshot.missing == [] and snapshot.plies == []
    assert Games.get(1, 1).start_fen == nil
  end

  test "once played: followed with the pawn assumed, warned, kept, and answered" do
    board = first_move()
    b2 = sq("b2")

    snapshot =
      eventually(fn ->
        s = Boards.snapshot(board.id)
        s.missing != [] && s
      end)

    assert [%{square: ^b2, piece: {:w, :p}, ack: false}] = snapshot.missing
    assert snapshot.unseen == []
    assert snapshot.status == :live and snapshot.wrong_start == []
    assert "piece.missing" in log_kinds()
    assert [%{square: ^b2, ack: false}] = Games.missing(Games.get(1, 1))
    assert Games.get(1, 1).start_fen == nil

    # "Piece not detected": still there, no longer a warning.
    assert Boards.missing_ack(board.id) == :ok
    assert [%{square: ^b2, ack: true}] = Boards.snapshot(board.id).missing
    assert "repair.missing_ack" in log_kinds()

    # "Played without this piece (odds)": the start has no b2 pawn.
    assert Boards.play_without(board.id) == :ok
    fen = Position.fen(lift(Position.start(), "b2"), :w)
    game = Games.get(1, 1)
    assert game.start_fen == fen and game.start_chosen
    assert Games.missing(game) == [] and Games.sans(game) == ~w(e4)
    snapshot = Boards.snapshot(board.id)
    assert snapshot.missing == [] and snapshot.start_fen == fen
    assert "repair.play_without" in log_kinds()
    assert Games.pgn(game) =~ fen
  end

  test "the pawn put on b2: there all along, the warning goes" do
    board = first_move()
    eventually(fn -> Boards.snapshot(board.id).missing != [] end)
    set_pieces("FAKE1", List.last(boards_after(~w(e4))))
    eventually(fn -> Boards.snapshot(board.id).missing == [] end)
    assert sans(board.id) == ~w(e4)
    assert Games.missing(Games.get(1, 1)) == []
  end

  test "the box restarts: the pawn is still assumed" do
    board = first_move()
    eventually(fn -> Games.missing(Games.get(1, 1)) != [] end)
    Boards.restart(board)
    eventually(fn -> Boards.snapshot(board.id).missing != [] end)
    assert sans(board.id) == ~w(e4)

    # And the game goes on as before: 1...e5 over the board without b2.
    set_pieces("FAKE1", without_b2(~w(e4 e5)))
    set_clock("FAKE1", :white, 5_390_000, 5_380_000)
    eventually(fn -> sans(board.id) == ~w(e4 e5) end)
    snapshot = Boards.snapshot(board.id)
    assert snapshot.status == :live and snapshot.unseen == []
  end
end
