defmodule AlnaslWeb.BoardDebugLogTest do
  @moduledoc """
  The board debug log beside the board on its page: there only when Setup
  says so, only for whoever may arbitrate there, live, and filtered.
  """

  use AlnaslWeb.SiteCase, async: false

  @moduletag :capture_log

  import AlnaslWeb.AccountHelpers

  alias Alnasl.{BoardLog, Halls}

  setup do
    BoardLog.clear_all()
    Settings.put("board_debug_log", false)

    on_exit(fn ->
      BoardLog.clear_all()
      Settings.put("board_debug_log", false)
    end)

    :ok
  end

  describe "on a box without accounts" do
    test "off by default; on, it shows the board's lines and new ones as they come", %{
      conn: conn
    } do
      board = fake_dgt("FAKE1", %{round: 1, board_no: 2})
      eventually(fn -> Boards.snapshot(board.id).status == :waiting_start end)

      {:ok, view, _html} = live(conn, ~p"/round/1/board/2")
      refute has_element?(view, "#debug-log")

      Settings.put("board_debug_log", true)
      eventually_html(view, fn _ -> has_element?(view, "#debug-log-lines") end)
      assert has_element?(view, "#debug-log-lines .debug-line")
      assert has_element?(view, "#debug-cat-all[aria-pressed=true]")

      play_on("FAKE1", board.id, ~w(e4))
      eventually_html(view, &(&1 =~ "e4 recognised"))

      # The move's line says which move it made, for the page to mark it in
      # orange; the list says which move is on the board.
      eventually_html(view, fn _ ->
        has_element?(view, ~s(#debug-log-lines[data-ply="1"][data-looking="false"]))
      end)

      assert has_element?(view, ~s(#debug-log-lines li.debug-line[data-from="1"][data-to="1"]))

      # Its place in the PGN, and that of the readings before it.
      assert has_element?(view, ~s(#debug-log-lines li[data-from="1"] .move), "1.e4")
      assert has_element?(view, "#debug-log-lines li .move", "before move 1")

      # Stepping back to the start: no move is current, and the list knows
      # someone is looking back.
      render_click(view, "goto", %{"ply" => "0"})
      assert has_element?(view, ~s(#debug-log-lines[data-ply="0"][data-looking="true"]))

      # Results only: no moves.
      view |> element("#debug-cat-result") |> render_click()
      assert has_element?(view, "#debug-cat-result[aria-pressed=true]")
      refute render(view) =~ "e4 recognised"

      view |> element("#debug-cat-move") |> render_click()
      assert render(view) =~ "e4 recognised"

      Settings.put("board_debug_log", false)
      eventually_html(view, fn _ -> not has_element?(view, "#debug-log") end)
    end

    test "a board switched off before it had a game still has its page", %{conn: conn} do
      {:ok, board} = Boards.create(%{name: "Table A", driver: "simulator", enabled: false})
      Boards.link(board, 1, 3)

      {:ok, view, _html} = live(conn, ~p"/round/1/board/3")
      assert has_element?(view, "#position")
      refute has_element?(view, "#new-game")
    end

    test "Setup > Advanced switches it", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/setup/advanced")
      assert has_element?(view, "#setup-debug-log")

      view
      |> form("#debug-log-form", debug: %{board_debug_log: "true"})
      |> render_change()

      assert Settings.get("board_debug_log") == true
    end

    test "Boards overview toggles debug mode and shows the live hardware telemetry deck", %{
      conn: conn
    } do
      board = fake_dgt("FAKE1", %{round: 1, board_no: 2})
      eventually(fn -> Boards.snapshot(board.id).status == :waiting_start end)

      {:ok, view, _html} = live(conn, ~p"/boards")
      assert has_element?(view, "#boards-debug-toggle[aria-checked=false]")
      refute has_element?(view, "#boards-debug-deck")

      view |> element("#boards-debug-toggle") |> render_click()
      assert Settings.get("board_debug_log") == true
      assert has_element?(view, "#boards-debug-toggle[aria-checked=true]")
      assert has_element?(view, "#boards-debug-deck")
      assert has_element?(view, "#board-debug-row-#{board.id}")

      # Unlink all boards in one step
      assert has_element?(view, "#unlink-all-boards")
      view |> element("#unlink-all-boards") |> render_click()
      assert Boards.get!(board.id).board_no == nil
      refute has_element?(view, "#unlink-all-boards")

      view |> element("#boards-debug-toggle") |> render_click()
      assert Settings.get("board_debug_log") == false
      refute has_element?(view, "#boards-debug-deck")
    end

    test "GameLive Board settings tab and Debug workbench work end-to-end", %{conn: conn} do
      board = fake_dgt("FAKE1", %{round: 1, board_no: 2})
      eventually(fn -> Boards.snapshot(board.id).status == :waiting_start end)
      play_on("FAKE1", board.id, ~w(e4))

      {:ok, view, _html} = live(conn, ~p"/round/1/board/2")

      # Board settings tab is available when a physical board is linked
      assert has_element?(view, "#tab-board")
      view |> element("#tab-board") |> render_click()
      assert has_element?(view, "#tab-board[aria-selected=true]")
      assert has_element?(view, "#board-settings-panel")

      view
      |> form("#board-rename-form", board_rename: %{name: "Stage Board 2"})
      |> render_submit()

      assert Boards.get!(board.id).name == "Stage Board 2"

      view
      |> form("#board-table-form", board_table: %{table_no: "2"})
      |> render_submit()

      assert Boards.get!(board.id).table_no == 2

      # Toggle debug mode directly from the board page header
      view |> element("#game-debug-toggle") |> render_click()
      assert Settings.get("board_debug_log") == true
      assert has_element?(view, "#tab-debug[aria-selected=true]")
      assert has_element?(view, "#debug-workbench")
      assert has_element?(view, "#debug-kpis")
      assert has_element?(view, "#debug-sensor-matrix .sm-sq")
      assert has_element?(view, "#debug-wire-state #debug-vec-fen")
      assert has_element?(view, "#debug-delivery-trace")

      view |> element("#debug-lvl-warn") |> render_click()
      assert has_element?(view, "#debug-lvl-warn[aria-pressed=true]")

      view |> element("#debug-clear") |> render_click()
      assert BoardLog.count(board.id) == 0
    end

    test "Debug workbench scrubs through captured BoardLog snapshots and game plies", %{
      conn: conn
    } do
      board = fake_dgt("FAKE1", %{round: 1, board_no: 4})
      eventually(fn -> Boards.snapshot(board.id).status == :waiting_start end)
      play_on("FAKE1", board.id, ~w(e4 e5 Nf3))

      entries = BoardLog.list_chronological(board.id)
      assert length(entries) >= 3
      assert Enum.any?(entries, &is_map(&1.snap))

      Settings.put("board_debug_log", true)
      {:ok, view, _html} = live(conn, ~p"/round/1/board/4?tab=debug")

      # Starts in LIVE mode with Events timeline selected
      assert has_element?(view, "#debug-scrubber")
      assert has_element?(view, "#debug-state-badge", "LIVE")
      assert has_element?(view, "#debug-mode-events[aria-pressed=true]")

      # Step back to the first captured event -> HISTORY mode with earlier snapshot
      view |> element("#debug-step-first") |> render_click()
      assert has_element?(view, "#debug-state-badge", "HISTORY")
      assert has_element?(view, "#debug-scrubber.is-history")

      # Step forward one event
      view |> element("#debug-step-next") |> render_click()
      assert has_element?(view, "#debug-state-badge", "HISTORY")

      # Jump back to LIVE
      view |> element("#debug-step-live") |> render_click()
      assert has_element?(view, "#debug-state-badge", "LIVE")

      # Switch timeline source to Plies and scrub to ply 1 (1. e4)
      view |> element("#debug-mode-plies") |> render_click()
      assert has_element?(view, "#debug-mode-plies[aria-pressed=true]")

      view
      |> form("#debug-scrub-form", %{pos: "1"})
      |> render_change()

      assert has_element?(view, "#debug-state-badge", "HISTORY")
      assert has_element?(view, "#debug-scrub-summary", "1. e4")
      assert has_element?(view, "#debug-vec-fen", "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR")

      # Return to LIVE
      view |> element("#debug-step-live") |> render_click()
      assert has_element?(view, "#debug-state-badge", "LIVE")
    end

    test "Boards now wall supports filters, mode toggle, density, names, and telemetry", %{
      conn: conn
    } do
      board = fake_dgt("FAKE1", %{round: 1, board_no: 3})
      eventually(fn -> Boards.snapshot(board.id).status == :waiting_start end)
      play_on("FAKE1", board.id, ~w(e4 e5))

      {:ok, view, _html} = live(conn, ~p"/")
      view |> element("#open-live-wall") |> render_click()
      assert has_element?(view, "#wall-controls")

      view |> element("#wall-mode-game") |> render_click()
      assert has_element?(view, "#wall-mode-game[aria-pressed=true]")

      view |> element("#wall-cols-4") |> render_click()
      assert has_element?(view, ~s(#wall-fit[data-cols="4"]))

      view |> element("#wall-toggle-names") |> render_click()
      assert has_element?(view, "#wall-toggle-names[aria-pressed=false]")

      view |> element("#wall-toggle-debug") |> render_click()
      assert has_element?(view, "#wall-toggle-debug[aria-pressed=true]")
      assert has_element?(view, ".wall-debug")

      view |> element("#wall-filter-problems") |> render_click()
      assert has_element?(view, "#wall-empty")
    end
  end

  describe "with accounts" do
    setup do
      _admin = first_owner()
      hall = hall_fixture("Hall A")
      tournament = Halls.local_tournament(hall)

      {:ok, board} =
        Boards.create(%{
          name: "A-1",
          driver: "remote",
          port: "bridge-0:A-1",
          hall_id: hall.id,
          tournament_id: tournament.id,
          round: 1,
          board_no: 1
        })

      BoardLog.add(board.id, :result, "result.by_hand", %{result: "1-0", by: "arbiter"})
      Settings.put("board_debug_log", true)
      %{hall: hall, tournament: tournament, board: board}
    end

    test "an arbiter of the hall sees it", %{conn: conn, hall: hall, tournament: t} do
      user = member(hall, user_fixture("arbiter@example.org"), "arbiter")
      {:ok, view, _html} = live(log_in(conn, user, hall), ~p"/t/#{t.id}/round/1/board/1")
      assert has_element?(view, "#debug-log")
      assert render(view) =~ "set by the arbiter on the board"
    end

    test "a viewer does not, and cannot ask for it", %{conn: conn, hall: hall, tournament: t} do
      user = member(hall, user_fixture("viewer@example.org"), "viewer")
      {:ok, view, _html} = live(log_in(conn, user, hall), ~p"/t/#{t.id}/round/1/board/1")
      refute has_element?(view, "#debug-log")
      refute render(view) =~ "set by the arbiter on the board"

      render_hook(view, "debug_filter", %{"cat" => "result"})
      refute has_element?(view, "#debug-log")
    end
  end
end
