defmodule AlnaslWeb.GameMissingPieceTest do
  @moduledoc """
  The board's page for a game played over a piece the board never showed:
  the warning, and the arbiter's two answers.
  """

  use AlnaslWeb.SiteCase

  defp without_b2(sans), do: put_elem(List.last(boards_after(sans)), 49, nil)

  setup %{conn: conn} do
    board = fake_dgt("FAKE1", %{round: 1, board_no: 3})
    set_pieces("FAKE1", put_elem(Position.start(), 49, nil))
    eventually(fn -> Boards.snapshot(board.id).status == :wrong_start end)
    set_clock("FAKE1", :white)
    eventually(fn -> "game.wrong_start" in log_kinds() end, 12_000)
    set_pieces("FAKE1", without_b2(~w(e4)))
    set_clock("FAKE1", :black, 5_390_000, 5_400_000)
    eventually(fn -> Boards.snapshot(board.id).missing != [] end)
    {:ok, view, _html} = live(conn, ~p"/round/1/board/3")
    {:ok, board: board, view: view}
  end

  test "the warning says which piece, and \"Piece not detected\" calms it", %{view: view} do
    assert has_element?(view, "#missing-help.warn", "b2 pawn not detected; assumed to be there")
    assert has_element?(view, "#game-missing-49")
    assert has_element?(view, "#missing-ack[data-confirm]")
    assert has_element?(view, "#play-without[data-confirm]")

    view |> element("#missing-ack") |> render_click()
    eventually_html(view, fn _html -> not has_element?(view, "#missing-help.warn") end)
    assert has_element?(view, "#missing-help", "b2 pawn not detected")
    refute has_element?(view, "#missing-ack")
    assert has_element?(view, "#play-without")
  end

  test "\"Played without this piece (odds)\" starts the game without it", %{view: view} do
    view |> element("#play-without") |> render_click()
    eventually_html(view, fn _html -> not has_element?(view, "#missing-help") end)
    game = Games.get(1, 3)
    assert game.start_fen == Position.fen(put_elem(Position.start(), 49, nil), :w)
    assert Games.sans(game) == ~w(e4)
  end
end
