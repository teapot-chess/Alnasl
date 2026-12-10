defmodule AlnaslWeb.ArbiterScreensTest do
  @moduledoc """
  The three screens an arbiter works from: Live opens on what needs somebody,
  Boards on what is not ready yet, and a board's page on the problem, with
  the repair tools a tab away and the result at the foot.
  """

  use AlnaslWeb.SiteCase

  alias Alnasl.Tournaments
  alias AlnaslWeb.Scope

  defp board_on(number) do
    board = fake_dgt("FAKE1", %{round: 1, board_no: number})
    eventually(fn -> Boards.snapshot(board.id).connected? end)
    board
  end

  # A game that is over on the board and not yet in the books.
  defp mated(number) do
    board = board_on(number)
    play_on("FAKE1", board.id, ~w(f3 e5 g4 Qh4#))
    eventually(fn -> Boards.snapshot(board.id).suggestion == "0-1" end)
    board
  end

  defp need(no), do: "#need-#{Scope.dom(Tournaments.default_id(), no)}"

  describe "Live" do
    test "a quiet hall says that nothing needs anybody", %{conn: conn} do
      # A ready hall: board 1, the only one, numbered. (With the round not
      # ready, the readiness badge says what is missing instead.)
      board = board_on(1)
      {:ok, _} = Alnasl.Tables.set_table(board, 1)
      play_on("FAKE1", board.id, ~w(e4 e5))
      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#needs-nobody")
      refute has_element?(view, "#needs-you")
    end

    test "a suggested result stands in the queue and is confirmed there", %{conn: conn} do
      mated(3)
      {:ok, view, _html} = live(conn, ~p"/")
      confirm = "#need-confirm-#{Scope.dom(Tournaments.default_id(), 3)}"

      assert has_element?(view, "#needs-you " <> need(3), "0-1")
      assert has_element?(view, confirm <> "[data-confirm]")

      view |> element(confirm) |> render_click()
      assert %{status: "finished", result: "0-1"} = Games.get(1, 3)
      eventually_html(view, fn _ -> not has_element?(view, need(3)) end)
    end

    test "the filters show one group of boards", %{conn: conn} do
      mated(3)
      Games.ensure(Tournaments.default_id(), 1, 2, %{})
      {:ok, view, _html} = live(conn, ~p"/")
      tile = &"#tile-#{Scope.dom(Tournaments.default_id(), &1)}"

      view |> element("#show-needs") |> render_click()
      assert has_element?(view, tile.(3))
      refute has_element?(view, tile.(2))

      view |> element("#show-finished") |> render_click()
      refute has_element?(view, tile.(3))
      assert has_element?(view, "#filter-empty")

      view |> element("#show-all") |> render_click()
      assert has_element?(view, tile.(3))
      assert has_element?(view, tile.(2))
    end
  end

  describe "Boards now, the pop-up" do
    defp cell(number), do: "#wall-#{Scope.dom(Tournaments.default_id(), number)}"

    test "is drawn when asked for and gone when closed", %{conn: conn} do
      board = board_on(3)
      play_on("FAKE1", board.id, ~w(e4 e5))
      {:ok, view, _html} = live(conn, ~p"/")

      refute has_element?(view, "#live-wall")

      view |> element("#open-live-wall") |> render_click()
      assert has_element?(view, "#live-wall[role=dialog] #{cell(3)}.wall-live svg.board")

      view |> element("#wall-close") |> render_click()
      refute has_element?(view, "#live-wall")
    end

    test "shows each board's clock", %{conn: conn} do
      board = board_on(3)
      play_on("FAKE1", board.id, ~w(e4 e5))
      set_clock("FAKE1", :white, 5_400_000, 5_390_000)
      eventually(fn -> Boards.snapshot(board.id).clock != nil end)

      {:ok, view, _html} = live(conn, ~p"/")
      view |> element("#open-live-wall") |> render_click()

      assert has_element?(view, "#{cell(3)} .wall-clocks .clock.running")
      assert has_element?(view, "#{cell(3)} .wall-clocks", "1:29:50")
    end

    test "shows the clock of a board with no game, and keeps it current", %{conn: conn} do
      board = fake_dgt("FAKE1")
      eventually(fn -> Boards.snapshot(board.id).connected? end)
      set_clock("FAKE1", {:still, :white}, 5_400_000, 5_390_000)
      eventually(fn -> Boards.snapshot(board.id).board_clock != nil end)

      {:ok, view, _html} = live(conn, ~p"/")
      view |> element("#open-live-wall") |> render_click()
      assert has_element?(view, "#wall-clock-loose-#{board.id}", "1:30:00")

      set_clock("FAKE1", {:still, :white}, 3_600_000, 5_390_000)
      eventually_html(view, &(&1 =~ "1:00:00"))
    end

    test "hands its boards to the script that sizes them to the window", %{conn: conn} do
      board_on(3)
      {:ok, view, _html} = live(conn, ~p"/")
      view |> element("#open-live-wall") |> render_click()

      assert has_element?(view, "#wall-fit[phx-hook$='.WallFit'][data-count] .wall-boards")
    end

    test "frames moves reconstructed apart from a board in trouble", %{conn: conn} do
      board = board_on(3)
      play_on("FAKE1", board.id, ~w(e4 e5))
      set_pieces("FAKE1", List.last(boards_after(~w(e4 e5 Nf3 Nc6))))
      eventually(fn -> length(Boards.snapshot(board.id).plies) == 4 end)

      {:ok, view, _html} = live(conn, ~p"/")
      view |> element("#open-live-wall") |> render_click()
      assert has_element?(view, cell(3) <> ".wall-rebuilt", "2 moves reconstructed")

      # Nothing legal leads there: both knights gone from the board.
      {:ok, position} = Position.from_text(Boards.snapshot(board.id).raw)
      set_pieces("FAKE1", position |> put_elem(18, nil) |> put_elem(21, nil))
      eventually(fn -> Boards.snapshot(board.id).status == :out_of_sync end)

      eventually_html(view, fn _ -> has_element?(view, cell(3) <> ".wall-bad") end)
      assert has_element?(view, cell(3) <> " svg .diff")
      assert has_element?(view, cell(3) <> " .wall-marks", "2 moves reconstructed")
    end

    test "a suggested result is framed as one to confirm", %{conn: conn} do
      mated(3)
      {:ok, view, _html} = live(conn, ~p"/")

      view |> element("#open-live-wall") |> render_click()
      assert has_element?(view, cell(3) <> ".wall-ok", "0-1")
    end
  end

  describe "Boards" do
    test "opens on what is to be sorted out, with the table of boards below", %{conn: conn} do
      board = board_on(3)
      {:ok, view, _html} = live(conn, ~p"/boards")

      assert has_element?(view, "#round-checks #readiness-title", "of 1")
      assert has_element?(view, "#board-list #board-#{board.id}")
      refute has_element?(view, "#all-boards-toggle")
      refute has_element?(view, "#phone")
      assert has_element?(view, "#boards-setup #number-by-touch")
    end

    test "boards without a table number are one line, not two each", %{conn: conn} do
      one = board_on(3)
      two = fake_dgt("FAKE2", %{round: 1, board_no: 4})
      {:ok, view, _html} = live(conn, ~p"/boards")

      assert has_element?(view, "#check-unnumbered .sort-no", "2")
      assert has_element?(view, "#check-unnumbered #sort-number-touch")
      refute has_element?(view, "#checks-list", "no table number yet.\"")
      refute has_element?(view, "#checks-list", "feeds no board")

      view |> element("#sort-number-order") |> render_click()
      refute has_element?(view, "#check-unnumbered")
      assert Boards.get!(one.id).table_no == 1
      assert Boards.get!(two.id).table_no == 2
    end
  end

  describe "a board's page" do
    test "one pane at a time, all of them in the page", %{conn: conn} do
      board = board_on(3)
      play_on("FAKE1", board.id, ~w(e4 e5))
      {:ok, view, _html} = live(conn, ~p"/round/1/board/3")

      assert has_element?(view, "#tab-moves[aria-selected=true]")
      assert has_element?(view, "#pane-fix.away #tools")

      view |> element("#tab-fix") |> render_click()
      assert has_element?(view, "#tab-fix[aria-selected=true]")
      assert has_element?(view, "#pane-moves.away #move-list")
      refute has_element?(view, "#pane-fix.away")
    end

    test "every result asks first, and the header says the state", %{conn: conn} do
      board = board_on(3)
      play_on("FAKE1", board.id, ~w(e4 e5))
      {:ok, view, _html} = live(conn, ~p"/round/1/board/3")

      for id <- ~w(result-1-0 result-12-12 result-0-1) do
        assert has_element?(view, "#result-bar ##{id}[data-confirm*='Board 3']")
      end

      assert has_element?(view, "header #game-state")
    end

    test "leads to the next board that needs somebody", %{conn: conn} do
      mated(3)
      Games.ensure(Tournaments.default_id(), 1, 2, %{})

      {:ok, view, _html} = live(conn, ~p"/round/1/board/2")
      assert has_element?(view, "#next-needing[href='/round/1/board/3']", "3")

      # Its own trouble is not "next".
      {:ok, view, _html} = live(conn, ~p"/round/1/board/3")
      refute has_element?(view, "#next-needing")
      assert has_element?(view, "#board-needs #suggestion")
    end

    test "what the board reads is shown when asked for", %{conn: conn} do
      board = board_on(3)
      play_on("FAKE1", board.id, ~w(e4 e5))
      # Nothing legal leads there: both knights gone from the board.
      {:ok, position} = Position.from_text(Boards.snapshot(board.id).raw)
      set_pieces("FAKE1", position |> put_elem(1, nil) |> put_elem(6, nil))
      eventually(fn -> Boards.snapshot(board.id).status == :out_of_sync end)

      {:ok, view, _html} = live(conn, ~p"/round/1/board/3")
      assert has_element?(view, "#board-needs #state-help #alarm-resync")
      assert has_element?(view, "#twin.one")

      view |> element("#show-read") |> render_click()
      refute has_element?(view, "#twin.one")
      assert has_element?(view, "#twin #board-raw")
    end
  end
end
