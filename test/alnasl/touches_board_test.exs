defmodule Alnasl.TouchesBoardTest do
  @moduledoc "A touch on a board: logged for the arbiter once a game is under way, and not before."

  use Alnasl.HallCase

  alias Alnasl.{Log, Touches}

  defp lift(board, square), do: put_elem(board, Position.square_index(square), nil)

  defp touched do
    for e <- Enum.reverse(Log.list(kind: "touch.")), do: Log.data(e)
  end

  # Held long enough to count (`Alnasl.Touches`).
  defp touch(port, board_id, position, square) do
    set_pieces(port, lift(position, square))

    eventually(fn ->
      Boards.snapshot(board_id).raw == Position.to_text(lift(position, square))
    end)

    Process.sleep(450)
    set_pieces(port, position)
    eventually(fn -> Boards.snapshot(board_id).raw == Position.to_text(position) end)
  end

  test "setting up is not touching; a touch in the game is written down" do
    board = fake_dgt("FAKE1", %{round: 1, board_no: 1})
    set_pieces("FAKE1", Position.start())
    eventually(fn -> Boards.snapshot(board.id).raw == Position.to_text(Position.start()) end)

    # Before the clock runs: adjusting pieces is what that time is for.
    touch("FAKE1", board.id, Position.start(), "b1")
    assert touched() == []

    play_on("FAKE1", board.id, ["e4"])
    [after_e4] = boards_after(["e4"])
    touch("FAKE1", board.id, after_e4, "g8")

    line = eventually(fn -> List.first(touched()) end)

    assert %{
             "square" => "g8",
             "colour" => "b",
             "piece" => "n",
             "move" => 1,
             "turn" => "b"
           } = line

    game = Games.get(1, 1)
    assert [event] = Touches.list(game)
    assert event.kind == "touch.put_back"
    assert AlnaslWeb.Words.log(event) =~ "Black knight on g8 lifted and put back"

    # No move was made of it.
    assert sans(board.id) == ["e4"]

    # Left out of the log unless asked for, and asked for by arbiters only.
    refute "touch.put_back" in Enum.map(Log.list(except: "touch."), & &1.kind)
  end
end
