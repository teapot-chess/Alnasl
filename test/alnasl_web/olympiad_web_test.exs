defmodule AlnaslWeb.OlympiadWebTest do
  use AlnaslWeb.SiteCase, async: false

  @moduletag :capture_log

  import AlnaslWeb.AccountHelpers

  alias Alnasl.{Boards, Games, Halls, Tournaments}
  alias AlnaslWeb.{BridgeSocket, PhoneState}

  describe "BroadcastController (/broadcast/.../live.pgn) and FileController delay" do
    test "live.pgn enforces broadcast_delay_seconds with proper headers" do
      now_ms = System.os_time(:millisecond)
      own_put(broadcast_delay_seconds: 900)

      game = Games.ensure(1, 1, %{white: "Carlsen", black: "Nepo"})

      {game, _} =
        Games.apply_event(
          game,
          {:moves, [%{san: "e4", flags: [], clock: nil}]},
          now_ms - 1_200_000
        )

      {game, _} =
        Games.apply_event(
          game,
          {:moves, [%{san: "e5", flags: [], clock: nil}]},
          now_ms - 60_000
        )

      _game = Games.finish(game, "1-0")

      conn = get(build_conn(), ~p"/broadcast/round/1/live.pgn")
      assert conn.status == 200
      assert get_resp_header(conn, "content-type") |> hd() =~ "application/x-chess-pgn"
      assert get_resp_header(conn, "cache-control") == ["public, max-age=5"]
      assert conn.resp_body =~ "1. e4"
      refute conn.resp_body =~ "e5"
      assert conn.resp_body =~ ~s([Result "*"])

      conn2 = get(build_conn(), ~p"/broadcast/#{own().id}/round/1/live.pgn")
      assert conn2.status == 200
      assert conn2.resp_body == conn.resp_body
    end

    test "FileController serves real-time to arbiters by default, delayed when ?delayed=1 or for viewers" do
      now_ms = System.os_time(:millisecond)
      _admin = first_owner()
      hall = hall_fixture("Olympiad Hall")
      t = Halls.local_tournament(hall)
      Tournaments.update!(t, %{broadcast_delay_seconds: 900})

      game = Games.ensure(t.id, 1, 1, %{white: "White", black: "Black"})

      {game, _} =
        Games.apply_event(
          game,
          {:moves, [%{san: "d4", flags: [], clock: nil}]},
          now_ms - 1_000_000
        )

      {_game, _} =
        Games.apply_event(game, {:moves, [%{san: "d5", flags: [], clock: nil}]}, now_ms - 10_000)

      arbiter = member(hall, user_fixture("arb@example.org"), "arbiter")
      viewer = member(hall, user_fixture("view@example.org"), "viewer")

      # Arbiter gets real-time by default.
      arb_conn = build_conn() |> log_in(arbiter, hall) |> get(~p"/files/t/#{t.id}/round/1")
      assert arb_conn.status == 200
      assert arb_conn.resp_body =~ "d5"

      # Arbiter with ?delayed=1 gets delayed PGN.
      arb_delayed =
        build_conn() |> log_in(arbiter, hall) |> get(~p"/files/t/#{t.id}/round/1?delayed=1")

      assert arb_delayed.status == 200
      assert arb_delayed.resp_body =~ "d4"
      refute arb_delayed.resp_body =~ "d5"

      # Viewer always gets delayed PGN.
      viewer_conn = build_conn() |> log_in(viewer, hall) |> get(~p"/files/t/#{t.id}/round/1")
      assert viewer_conn.status == 200
      assert viewer_conn.resp_body =~ "d4"
      refute viewer_conn.resp_body =~ "d5"
    end
  end

  describe "Prometheus /metrics endpoint" do
    test "serves live Prometheus metrics on loopback and blocks non-loopback non-admins" do
      own_put(broadcast_delay_seconds: 600)
      conn = get(build_conn(), ~p"/metrics")
      assert conn.status == 200
      assert get_resp_header(conn, "content-type") |> hd() =~ "text/plain; version=0.0.4"
      body = conn.resp_body

      for metric <- ~w(
        alnasl_boards_total
        alnasl_boards_connected
        alnasl_boards_out_of_sync
        alnasl_boards_clock_alarm
        alnasl_outbox_pending
        alnasl_outbox_rejected
        alnasl_outbox_oldest_pending_seconds
        alnasl_beam_memory_bytes
        alnasl_beam_processes
        alnasl_broadcast_delay_seconds
      ) do
        assert body =~ metric
      end

      assert body =~ ~s(alnasl_broadcast_delay_seconds{tournament_id="#{own().id}"} 600)

      # Forwarded request without admin login is refused.
      forwarded =
        build_conn()
        |> put_req_header("x-forwarded-for", "203.0.113.5")
        |> get(~p"/metrics")

      assert forwarded.status == 403

      # Remote authenticated admin is allowed.
      server_mode()
      admin_emails(["noc@example.org"])
      admin = user_fixture("noc@example.org")

      remote_admin =
        %{build_conn() | remote_ip: {10, 0, 0, 20}}
        |> log_in(admin)
        |> get(~p"/metrics")

      assert remote_admin.status == 200
      assert remote_admin.resp_body =~ "alnasl_beam_processes"
    end
  end

  describe "PhoneState raw_fen and diff_squares" do
    test "exposes raw_fen and diff_squares when sensors differ from tracked game" do
      board = fake_dgt("FAKE1", %{round: 1, board_no: 1})
      eventually(fn -> Boards.snapshot(board.id).status == :waiting_start end)
      play_on("FAKE1", board.id, ~w(e4 e5))

      # Perturb e5 on the raw board so raw differs from certain position.
      after_e5 = List.last(boards_after(~w(e4 e5)))
      set_pieces("FAKE1", put_elem(after_e5, 28, nil))
      eventually(fn -> Boards.snapshot(board.id).raw != Boards.snapshot(board.id).certain end)

      scope = %Alnasl.Accounts.Scope{open?: true}
      {:ok, detail} = PhoneState.board(scope, board.id)
      assert is_binary(detail["raw_fen"])
      assert "e5" in detail["diff_squares"]
    end
  end

  describe "SetupLive broadcast delay, RoundLive sector & bulk confirm, BoardsLive bulk pause, GameLive replace" do
    test "SetupLive sets broadcast delay via presets and custom input", %{conn: conn} do
      id = own().id
      {:ok, view, _html} = live(conn, ~p"/setup/tournaments")
      view |> element("#tournament-toggle-#{id}") |> render_click()

      view |> element("#delay-preset-#{id}-15") |> render_click()
      assert Tournaments.get!(id).broadcast_delay_seconds == 900

      view
      |> form("#broadcast-delay-form-#{id}", delay: %{minutes: "2"})
      |> render_submit()

      assert Tournaments.get!(id).broadcast_delay_seconds == 120
    end

    test "RoundLive sector filter, wall sector filter, and bulk confirm suggestions", %{
      conn: conn
    } do
      g1 = Games.ensure(1, 1, %{white: "Alice", black: "Bob"})
      Games.suggest(g1, "1-0")
      g2 = Games.ensure(1, 15, %{white: "Carol", black: "Dave"})
      Games.suggest(g2, "0-1")

      {:ok, view, _html} = live(conn, ~p"/")
      assert has_element?(view, "#tile-1")
      assert has_element?(view, "#tile-15")
      assert has_element?(view, "#bulk-confirm-suggestions")

      # Narrow to boards 10..20: only board 15 visible, bulk confirm only confirms board 15!
      view
      |> form("#round-sector-form", sector: %{from: "10", to: "20", q: ""})
      |> render_change()

      refute has_element?(view, "#tile-1")
      assert has_element?(view, "#tile-15")

      view |> element("#bulk-confirm-suggestions") |> render_click()
      assert Games.current(own().id, 1, 15).status == "finished"
      assert Games.current(own().id, 1, 15).result == "0-1"
      # Board 1 outside sector was NOT touched!
      assert Games.current(own().id, 1, 1).status == "live"

      # Clear filter and check wall sector filter too.
      view |> element("#round-sector-clear") |> render_click()
      assert has_element?(view, "#tile-1")

      view |> element("#open-live-wall") |> render_click()

      view
      |> form("#wall-sector-form", wall_sector: %{from: "1", to: "5", q: "Alice"})
      |> render_change()

      assert has_element?(view, "#wall-1")
      refute has_element?(view, "#wall-15")
    end

    test "BoardsLive sector filter and bulk pause/resume sending", %{conn: conn} do
      b1 = fake_dgt("FAKE1", %{round: 1, board_no: 1, table_no: 1})
      b2 = fake_dgt("FAKE2", %{round: 1, board_no: 20, table_no: 20})

      eventually(fn ->
        Boards.snapshot(b1.id).connected? and Boards.snapshot(b2.id).connected?
      end)

      {:ok, view, _html} = live(conn, ~p"/boards")
      assert has_element?(view, "#board-#{b1.id}")
      assert has_element?(view, "#board-#{b2.id}")

      # Filter to boards 1..5 and bulk pause
      view
      |> form("#boards-sector-form", sector: %{from: "1", to: "5", q: ""})
      |> render_change()

      assert has_element?(view, "#board-#{b1.id}")
      refute has_element?(view, "#board-#{b2.id}")

      view |> element("#bulk-pause-sending") |> render_click()
      assert Games.current(own().id, 1, 1).paused == true
      assert Games.current(own().id, 1, 20).paused == false

      view |> element("#bulk-resume-sending") |> render_click()
      assert Games.current(own().id, 1, 1).paused == false
    end

    test "GameLive replaces board with spare and LogLive shows audit actor", %{conn: conn} do
      b1 = fake_dgt("FAKE1", %{name: "Stage 1", round: 1, board_no: 1, table_no: 1})
      b_spare = fake_dgt("FAKE2", %{name: "Spare Box"})
      eventually(fn -> Boards.snapshot(b1.id).connected? end)
      play_on("FAKE1", b1.id, ~w(e4))

      {:ok, view, _html} = live(conn, ~p"/round/1/board/1?tab=board")
      assert has_element?(view, "#board-replace-form")

      view
      |> form("#board-replace-form", replace: %{spare_id: to_string(b_spare.id)})
      |> render_submit()

      assert Boards.get!(b1.id).enabled == false
      assert Boards.get!(b_spare.id).board_no == 1
      assert Boards.get!(b_spare.id).table_no == 1
      assert Games.sans(Games.current(own().id, 1, 1)) == ~w(e4)

      # Verify LogLive renders the actor ("local" on accountless box).
      {:ok, log_view, _html} = live(conn, ~p"/log")
      assert render(log_view) =~ "(local)"
    end

    test "BoardsLive sorts by table number by default and toggles to arrival order", %{conn: conn} do
      b_unnumbered = fake_dgt("FAKE-U", %{name: "Unnumbered"})
      b_ten = fake_dgt("FAKE-10", %{name: "Table Ten", round: 1, board_no: 10, table_no: 10})
      b_two = fake_dgt("FAKE-2", %{name: "Table Two", round: 1, board_no: 2, table_no: 2})

      {:ok, view, html} = live(conn, ~p"/boards")
      assert has_element?(view, "#boards-sort-table[aria-pressed='true']")
      assert has_element?(view, "#boards-sort-arrival[aria-pressed='false']")
      assert html =~ "Physical hall table sticker"

      # Default order: Table 2, Table 10, then Unnumbered.
      row_order = fn rendered ->
        Regex.scan(~r/<tr id="board-(\d+)"/, rendered)
        |> Enum.map(fn [_, id] -> String.to_integer(id) end)
      end

      assert row_order.(html) == [b_two.id, b_ten.id, b_unnumbered.id]

      # Switch to arrival order: creation id order.
      arrival_html = view |> element("#boards-sort-arrival") |> render_click()
      assert has_element?(view, "#boards-sort-arrival[aria-pressed='true']")
      assert row_order.(arrival_html) == [b_unnumbered.id, b_ten.id, b_two.id]

      # Switch back to table order.
      table_html = view |> element("#boards-sort-table") |> render_click()
      assert row_order.(table_html) == [b_two.id, b_ten.id, b_unnumbered.id]
    end
  end

  describe "BridgeSocket single-board isolation" do
    test "does not drop the bridge socket when one board fails or is unavailable" do
      {:ok, join} = Alnasl.Bridges.create_join()

      {:ok, %{key: key, bridge: bridge}} =
        Alnasl.Bridges.redeem(join.code, %{
          "v" => 1,
          "bridge" => "uid-isolation-test",
          "name" => "Hall Pi",
          "software" => "arkab"
        })

      {:ok, state} = BridgeSocket.connect(%{})
      {:ok, state} = BridgeSocket.init(state)

      hello =
        Jason.encode!(%{
          "type" => "hello",
          "v" => 1,
          "bridge" => bridge.uid,
          "key" => key
        })

      {:reply, :ok, {:text, _welcome}, state} =
        BridgeSocket.handle_in({hello, [opcode: :text]}, state)

      # Create a disabled board and an enabled board whose driver is intentionally stopped.
      {:ok, b_off} =
        Boards.create(%{
          name: "Off Board",
          driver: "remote",
          port: Alnasl.Bridges.port(bridge, "COM99"),
          enabled: false
        })

      _ = b_off

      events =
        Jason.encode!(%{
          "type" => "events",
          "events" => [
            %{"s" => 1, "id" => "COM99", "t" => 1000, "e" => %{"k" => "st", "v" => "connected"}}
          ]
        })

      assert {:reply, :ok, {:text, ack}, _state} =
               BridgeSocket.handle_in({events, [opcode: :text]}, state)

      assert Jason.decode!(ack)["type"] == "ack"
      assert Jason.decode!(ack)["seq"] == 1
      # Ensure no {:stop, _} message was sent to self()
      refute_received {:stop, _}
    end
  end
end
