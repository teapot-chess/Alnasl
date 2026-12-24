defmodule AlnaslWeb.TouchesPageTest do
  @moduledoc "Where an arbiter sees pieces lifted and put back: the board's page, and the Log on request."

  use AlnaslWeb.SiteCase

  alias Alnasl.{Games, Position, Touches, Tournaments}

  defp touched(game) do
    {:ok, pos} = Alnasl.Chess.parse_fen(Alnasl.Chess.start_fen())

    Touches.record(
      %{square: Position.square_index("g1"), piece: {:w, :n}, ms: 2_400},
      pos,
      game.id,
      %{board_id: nil, round: game.round, board_no: game.board_no}
    )
  end

  test "the board's page lists the game's touches", %{conn: conn} do
    game = Games.ensure(Tournaments.default_id(), 1, 1, %{})
    {:ok, view, _html} = live(conn, ~p"/round/1/board/1")
    refute has_element?(view, "#touches")

    event = touched(game)
    {:ok, view, _html} = live(conn, ~p"/round/1/board/1")

    assert has_element?(
             view,
             "#touch-#{event.id}.touch",
             "White knight on g1 lifted and put back (2 s). Move 1, White to move."
           )
  end

  test "a sensor that blinks is one line with a count", %{conn: conn} do
    game = Games.ensure(Tournaments.default_id(), 1, 1, %{})
    [first | rest] = for _ <- 1..11, do: touched(game)
    {:ok, view, _html} = live(conn, ~p"/round/1/board/1")

    assert has_element?(
             view,
             "#touch-#{first.id}",
             "White knight on g1 lifted and put back 11 times"
           )

    for event <- rest, do: refute(has_element?(view, "#touch-#{event.id}"))
  end

  test "the Log keeps them out of the way until asked", %{conn: conn} do
    event = touched(Games.ensure(Tournaments.default_id(), 1, 1, %{}))
    {:ok, view, _html} = live(conn, ~p"/log")
    refute render(view) =~ "lifted and put back (2 s)"

    view |> form("#log-filter", filter: %{kind: "touch."}) |> render_change()
    assert has_element?(view, "#log-lines li.touch", "lifted and put back (2 s)")
    assert event.kind == "touch.put_back"
  end
end
