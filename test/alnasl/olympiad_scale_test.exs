defmodule Alnasl.OlympiadScaleTest do
  use Alnasl.DataCase, async: false

  alias Alnasl.{
    BoardLog,
    Boards,
    BoardServer,
    Games,
    Housekeeper,
    Log,
    Outbox,
    PgnWriter,
    Settings,
    Tournaments
  }

  alias Alnasl.Ops.Health
  alias Alnasl.Outbox.Entry
  alias Alnasl.Takeover.{Restore, Snapshot}

  describe "Settings ETS read-through cache & capture cap" do
    test "defaults capture_cap_mb to 4096" do
      assert Settings.get("capture_cap_mb") == 4096
    end

    test "caches reads and invalidates on put/2 and delete/1" do
      assert Settings.get("box_name") == "Alnasl"
      assert :ok = Settings.put("box_name", "Olympiad Hall A")
      assert Settings.get("box_name") == "Olympiad Hall A"

      assert %{"box_name" => "Olympiad Hall A", "capture_cap_mb" => 4096} =
               Settings.get_many(~w(box_name capture_cap_mb))

      assert :ok = Settings.delete("box_name")
      assert Settings.get("box_name") == "Alnasl"
    end
  end

  describe "Tournaments ETS decoded document cache" do
    test "caches decoded document and invalidates on update" do
      t = own()

      doc1 =
        Jason.encode!(%{
          "tournament" => %{"name" => "Round One"},
          "players" => [],
          "rounds" => []
        })

      t = Tournaments.update!(t, %{document: doc1})
      assert %{"tournament" => %{"name" => "Round One"}} = Tournaments.document(t)

      doc2 =
        Jason.encode!(%{
          "tournament" => %{"name" => "Round Two"},
          "players" => [],
          "rounds" => []
        })

      t = Tournaments.update!(t, %{document: doc2})
      assert %{"tournament" => %{"name" => "Round Two"}} = Tournaments.document(t)
    end
  end

  describe "PgnWriter async debouncing and flush" do
    test "coalesces rapid updates and writes on flush/0" do
      {:ok, writer} = start_supervised({PgnWriter, name: :test_pgn_writer, debounce_ms: 500})
      Application.put_env(:alnasl, :pgn_writer_sync, false)
      on_exit(fn -> Application.put_env(:alnasl, :pgn_writer_sync, true) end)

      game = Games.ensure(1, 99, %{white: "Alice", black: "Bob"})
      {game, _} = Games.apply_event(game, {:moves, [%{san: "e4", flags: [], clock: nil}]}, 1_000)
      {game, _} = Games.apply_event(game, {:moves, [%{san: "e5", flags: [], clock: nil}]}, 2_000)

      PgnWriter.schedule(game, writer)
      PgnWriter.schedule(game, writer)
      assert PgnWriter.pending_count(writer) == 1

      assert :ok = PgnWriter.flush(writer)
      assert PgnWriter.pending_count(writer) == 0
      assert File.read!(Games.pgn_path(game)) =~ "1. e4 e5"
    end
  end

  describe "Housekeeper periodic retention pruning" do
    test "prunes sent/superseded outbox rows older than 48h and log events older than 14 days" do
      game = Games.ensure(1, 1, %{white: "A", black: "B"})
      old_outbox = DateTime.add(DateTime.utc_now(:second), -72 * 3600)
      fresh_outbox = DateTime.utc_now(:second)

      Repo.insert!(%Entry{
        game_id: game.id,
        tournament_id: own().id,
        round: 1,
        board_no: 1,
        seq: 1,
        plies: 1,
        body: "{}",
        state: "sent",
        inserted_at: old_outbox
      })

      Repo.insert!(%Entry{
        game_id: game.id,
        tournament_id: own().id,
        round: 1,
        board_no: 1,
        seq: 2,
        plies: 2,
        body: "{}",
        state: "sent",
        inserted_at: fresh_outbox
      })

      old_log = DateTime.add(DateTime.utc_now(), -20 * 86_400, :second)

      Repo.insert!(%Log.Event{
        at: old_log,
        level: "info",
        kind: "test.old",
        data: "{}"
      })

      Log.add(:info, "test.fresh", %{}, %{})

      result = Housekeeper.run_now(outbox_hours: 48, log_days: 14)
      assert result.outbox == 1
      assert result.log_age == 1
      assert Outbox.counts()["sent"] == 1
      assert Enum.any?(Log.list(), &(&1.kind == "test.fresh"))
      refute Enum.any?(Log.list(), &(&1.kind == "test.old"))
    end
  end

  describe "BoardLog snapshot capping when debug mode is off" do
    setup do
      BoardLog.clear_all()
      Settings.put("board_debug_log", false)
      on_exit(&BoardLog.clear_all/0)
      :ok
    end

    test "caps retained debug snapshots to newest 50 when debug mode is off" do
      for n <- 1..80 do
        BoardLog.add(7701, :move, "move", %{n: n}, nil, :info, %{fen: "fen-#{n}"})
      end

      entries = BoardLog.list(7701)
      assert length(entries) == 80
      snapped = Enum.count(entries, &is_map(&1.snap))
      assert snapped <= 60
      assert snapped >= 50
      # Newest entries still keep their snapshots.
      assert is_map(hd(entries).snap)
    end
  end

  describe "BoardServer reconnect backoff & per-board PubSub" do
    test "reconnect_delay_ms grows exponentially with jitter bounded within 2s..30s" do
      for attempt <- 0..10 do
        delay = BoardServer.reconnect_delay_ms(attempt)
        assert delay >= 2_000 and delay <= 30_000
      end

      avg_0 = Enum.sum(for _ <- 1..20, do: BoardServer.reconnect_delay_ms(0)) / 20
      avg_3 = Enum.sum(for _ <- 1..20, do: BoardServer.reconnect_delay_ms(3)) / 20
      avg_6 = Enum.sum(for _ <- 1..20, do: BoardServer.reconnect_delay_ms(6)) / 20
      assert avg_0 < avg_3
      assert avg_3 < avg_6
    end

    test "per-board PubSub topic only delivers messages for that board" do
      Boards.subscribe(42)
      Phoenix.PubSub.broadcast(Alnasl.PubSub, BoardServer.topic(99), {:board, 99})
      Phoenix.PubSub.broadcast(Alnasl.PubSub, BoardServer.topic(42), {:board, 42})

      assert_receive {:board, 42}
      refute_receive {:board, 99}
      Boards.unsubscribe(42)
    end
  end

  describe "Atomic Boards.replace_board/3 and Log audit actor" do
    test "atomically transfers board state and live game link to spare board with actor audit" do
      {:ok, broken} =
        Boards.create(%{
          name: "Table 5 Broken",
          driver: "simulator",
          port: "sim-broken-#{System.unique_integer([:positive])}",
          enabled: false,
          tournament_id: own().id,
          round: 2,
          board_no: 5,
          table_no: 5,
          flipped: true
        })

      broken = broken |> Ecto.Changeset.change(clock_turned: true) |> Repo.update!()

      {:ok, spare} =
        Boards.create(%{
          name: "Spare 1",
          driver: "simulator",
          port: "sim-spare-#{System.unique_integer([:positive])}",
          enabled: false,
          tournament_id: own().id
        })

      game = Games.ensure(own().id, 2, 5, %{white: "GM One", black: "GM Two"})
      {game, _} = Games.apply_event(game, {:moves, [%{san: "d4", flags: [], clock: nil}]}, 1_000)

      assert {:ok, %{broken: b2, spare: s2}} =
               Boards.replace_board(broken.id, spare.id, "chief@fide.org")

      on_exit(fn -> Boards.stop(s2) end)

      assert b2.enabled == false
      assert b2.table_no == nil
      assert b2.board_no == nil
      assert b2.round == nil

      assert s2.enabled == true
      assert s2.tournament_id == own().id
      assert s2.round == 2
      assert s2.board_no == 5
      assert s2.table_no == 5
      assert s2.flipped == true
      assert s2.clock_turned == true

      # Existing game moves remain completely intact.
      assert Games.sans(Games.get!(game.id)) == ~w(d4)

      # Audit event records the actor.
      assert Enum.any?(Log.list(), fn e ->
               e.kind == "board.replaced" and e.actor == "chief@fide.org" and e.board_no == 5
             end)
    end

    test "refuses replacing a board with itself" do
      assert {:error, :same_board} = Boards.replace_board(1, 1)
    end
  end

  describe "Health clock sanity check and Takeover broadcast_delay / optional relay_key" do
    test "clock_status detects ok, unsynced RTC, and skewed drift" do
      now_wall = DateTime.to_unix(~U[2026-12-20 12:00:00Z], :second)
      assert Health.clock_status({100, now_wall - 50}, 150, now_wall) == "ok"
      assert Health.clock_status({100, now_wall - 50}, 150, now_wall + 120) == "skewed"
      assert Health.clock_status({0, 1_000}, 10, 1_010) == "unsynced"
    end

    test "takeover snapshot preserves broadcast_delay_seconds and respects takeover_include_secrets" do
      own_put(broadcast_delay_seconds: 900, relay_key: "orrk_secret_test_key_1234")

      snap_default = Snapshot.build("box-a")
      [t_default] = snap_default["tournaments"]
      assert t_default["broadcast_delay_seconds"] == 900
      refute Map.has_key?(t_default, "relay_key")

      Application.put_env(:alnasl, :takeover_include_secrets, true)
      on_exit(fn -> Application.delete_env(:alnasl, :takeover_include_secrets) end)

      snap_secrets = Snapshot.build("box-a")
      [t_secrets] = snap_secrets["tournaments"]
      assert t_secrets["relay_key"] == "orrk_secret_test_key_1234"

      # Restore applies broadcast_delay_seconds and relay_key when enabled.
      own_put(broadcast_delay_seconds: 0, relay_key: "")
      assert {:ok, _counts} = Restore.apply(snap_secrets, [])
      restored = Tournaments.get!(own().id)
      assert restored.broadcast_delay_seconds == 900
      assert restored.relay_key == "orrk_secret_test_key_1234"
    end
  end

  describe "Boards.link/3 pairing auto-sync and Poller force debounce" do
    test "triggers Poller.poll_link/1 only when linking a board whose pairing is missing" do
      link =
        Repo.insert!(%Alnasl.Tournaments.Link{
          root: "http://127.0.0.1:1/pairings",
          secret: "tok",
          state: "ok"
        })

      doc =
        Jason.encode!(%{
          "tournament" => %{"name" => "Linked Event"},
          "players" => [],
          "rounds" => [
            %{"number" => 1, "boards" => [%{"board" => 1, "white" => "A", "black" => "B"}]}
          ]
        })

      tournament =
        Repo.insert!(%Alnasl.Tournaments.Tournament{
          kind: "linked",
          name: "Linked Event",
          link_id: link.id,
          remote_id: 1,
          document: doc
        })

      {:ok, board} =
        Boards.create(%{
          name: "Hall Board",
          driver: "simulator",
          port: "sim-sync-#{System.unique_integer([:positive])}",
          enabled: false,
          tournament_id: tournament.id
        })

      # Register self() as Poller only if not already started in test env.
      registered? =
        if Process.whereis(Alnasl.OpenPairings.Poller) == nil do
          Process.register(self(), Alnasl.OpenPairings.Poller)
          true
        else
          false
        end

      on_exit(fn ->
        if registered? and Process.whereis(Alnasl.OpenPairings.Poller) == self() do
          Process.unregister(Alnasl.OpenPairings.Poller)
        end
      end)

      if registered? do
        # Board 1 already has a pairing in doc -> no force poll needed.
        assert {:ok, board} = Boards.link(board, 1, 1)
        refute_receive {:poll_link, _}

        # Board 99 has no pairing cached yet -> triggers Poller.poll_link(link.id).
        assert {:ok, _board} = Boards.link(board, 1, 99)
        link_id = link.id
        assert_receive {:poll_link, ^link_id}
      end
    end

    test "Poller debounces repeated {:poll_link, id} requests within 5 seconds" do
      now = System.monotonic_time(:millisecond)

      state = %{
        task: make_ref(),
        due: %{42 => now + 60_000},
        backoff: %{42 => 5_000},
        told: %{},
        forced_at: %{},
        force_ids: MapSet.new()
      }

      {:noreply, state1} = Alnasl.OpenPairings.Poller.handle_info({:poll_link, 42}, state)
      assert MapSet.member?(state1.force_ids, 42)
      refute Map.has_key?(state1.due, 42)
      refute Map.has_key?(state1.backoff, 42)
      first_ts = state1.forced_at[42]
      assert is_integer(first_ts)

      # Second request within cooldown is ignored even if force_ids was already drained.
      drained = %{state1 | force_ids: MapSet.new()}
      {:noreply, state2} = Alnasl.OpenPairings.Poller.handle_info({:poll_link, 42}, drained)
      refute MapSet.member?(state2.force_ids, 42)
      assert state2.forced_at[42] == first_ts
    end
  end
end
