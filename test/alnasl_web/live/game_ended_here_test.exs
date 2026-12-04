defmodule AlnaslWeb.GameEndedHereTest do
  @moduledoc """
  "The game ended here": a move picked in the list of a board's page, and
  everything after it - the pieces put away after the game, read as moves -
  taken off, the game sent again, and the result next. Put back as it was
  while the game has not changed since.
  """

  use AlnaslWeb.SiteCase

  alias Alnasl.{Games, Tournaments}

  describe "a board that is reading the game" do
    setup %{conn: conn} do
      board = fake_dgt("FAKE1", %{round: 1, board_no: 3})
      eventually(fn -> Boards.snapshot(board.id).connected? end)
      play_on("FAKE1", board.id, ~w(d4 d5 Nc3 Nf6 Nf3))
      {:ok, view, _html} = live(conn, ~p"/round/1/board/3")
      {:ok, board: board, view: view}
    end

    test "is offered over a move picked in the list, not over the game as it stands", %{
      view: view
    } do
      refute has_element?(view, "#end-here")

      view |> element("#ply-3") |> render_click()
      assert has_element?(view, "#end-here[data-confirm*='2. Nc3']")
      assert has_element?(view, "#end-here-row", "2 moves after 2. Nc3")

      # The arrows pick the same way.
      render_hook(view, "nav", %{"to" => "back"})
      assert has_element?(view, "#end-here-row", "3 moves after 1... d5")

      render_hook(view, "nav", %{"to" => "live"})
      refute has_element?(view, "#end-here")
    end

    test "takes off what came after, sends the game again, and can put it back", %{
      view: view,
      board: board
    } do
      game = Games.current(Tournaments.default_id(), 1, 3)

      view |> element("#ply-3") |> render_click()
      view |> element("#end-here") |> render_click()

      assert sans(board.id) == ~w(d4 d5 Nc3)
      after_cut = Games.current(Tournaments.default_id(), 1, 3)
      assert Games.sans(after_cut) == ~w(d4 d5 Nc3)
      assert after_cut.seq > game.seq
      refute has_element?(view, "#looking-back")
      assert has_element?(view, "#result-bar")
      assert "repair.ended_here" in log_kinds()

      view |> element("#end-undo") |> render_click()
      assert sans(board.id) == ~w(d4 d5 Nc3 Nf6 Nf3)
      assert Games.sans(Games.current(Tournaments.default_id(), 1, 3)) == ~w(d4 d5 Nc3 Nf6 Nf3)
      refute has_element?(view, "#end-undo")
      assert "repair.put_back" in log_kinds()
    end

    test "is put back only while the game is where the cut left it", %{
      view: view,
      board: board
    } do
      view |> element("#ply-3") |> render_click()
      view |> element("#end-here") |> render_click()
      :ok = Boards.append(board.id, ~w(Bf5))

      eventually_html(view, fn _ -> not has_element?(view, "#end-undo") end)
      # Asked all the same (a second browser): refused, nothing changed.
      render_hook(view, "end_undo", %{})
      assert sans(board.id) == ~w(d4 d5 Nc3 Bf5)
    end
  end

  test "a finished game no board is reading: cut, sent again, and its result can be changed",
       %{conn: conn} do
    {[game], []} = Alnasl.Pgn.load("1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 1-0")
    {:ok, _} = Boards.attach_pgn(1, 4, game)
    {:ok, view, _html} = live(conn, ~p"/round/1/board/4")
    assert has_element?(view, "#game-state[data-state=finished]")

    view |> element("#ply-4") |> render_click()
    view |> element("#end-here") |> render_click()

    game = Games.get(1, 4)
    assert Games.sans(game) == ~w(e4 e5 Nf3 Nc6)
    assert game.result == "1-0"
    assert has_element?(view, "#result-bar #result-12-12")

    view |> element("#end-undo") |> render_click()
    assert Games.sans(Games.get(1, 4)) == ~w(e4 e5 Nf3 Nc6 Bb5 a6)
  end
end
