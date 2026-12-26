defmodule Alnasl.BroadcastDelayTest do
  use Alnasl.DataCase, async: false

  alias Alnasl.{BroadcastDelay, FakeIngest, FakeLichess, Games, Outbox}
  alias Alnasl.Destination.LichessBroadcast
  alias Alnasl.Outbox.Entry

  @base_ms 1_800_000_000_000

  defp make_game(tournament_id, round, board_no, timed_moves, finished_at \\ nil) do
    game = Games.ensure(tournament_id, round, board_no, %{white: "Alpha", black: "Beta"})

    game =
      Enum.reduce(timed_moves, game, fn {san, at_ms}, g ->
        {g, _} =
          Games.apply_event(
            g,
            {:moves,
             [%{san: san, flags: [], clock: %{white_ms: 5_000_000, black_ms: 4_900_000}}]},
            at_ms
          )

        g
      end)

    if finished_at do
      game
      |> Ecto.Changeset.change(%{
        status: "finished",
        result: "1-0",
        finished_at: DateTime.from_unix!(finished_at, :millisecond) |> DateTime.truncate(:second)
      })
      |> Repo.update!()
    else
      game
    end
  end

  describe "minutes" do
    test "are how a delay is typed and said, seconds how it is kept" do
      for {text, seconds} <- [
            {"15", 900},
            {" 0 ", 0},
            {"7.5", 450},
            {"7,5", 450},
            {"1440", 86_400}
          ],
          do: assert(BroadcastDelay.parse_minutes(text) == {:ok, seconds})

      for text <- ["", "-1", "1440.1", "15 min", "x", nil],
          do: assert(BroadcastDelay.parse_minutes(text) == :error)

      for {seconds, said} <- [{0, "0"}, {900, "15"}, {450, "7.5"}, {100, "1.67"}],
          do: assert(BroadcastDelay.minutes(seconds) == said)
    end
  end

  describe "pure filtering" do
    test "delay 0 keeps all moves, result and clock" do
      game =
        make_game(
          own().id,
          1,
          1,
          [{"e4", @base_ms}, {"e5", @base_ms + 10_000}],
          @base_ms + 20_000
        )

      state = BroadcastDelay.filter_state(game, 0, @base_ms + 25_000)
      assert state.sans == ~w(e4 e5)
      assert state.status == "finished"
      assert state.result == "1-0"
      assert state.hidden_count == 0
      assert state.next_mature_ms == nil
    end

    test "withholds moves newer than cutoff, hides result until finished_at matures, omits live clock" do
      # Delay 300s (300_000 ms).
      # Move 1 at T+0, Move 2 at T+60s, finished at T+120s.
      game =
        make_game(
          own().id,
          1,
          1,
          [{"e4", @base_ms}, {"e5", @base_ms + 60_000}],
          @base_ms + 120_000
        )

      # At T+150s (cutoff T-150s): neither move is mature yet.
      s0 = BroadcastDelay.filter_state(game, 300, @base_ms + 150_000)
      assert s0.sans == []
      assert s0.status == "playing"
      assert s0.result == nil
      assert s0.clock == nil
      assert s0.hidden_count == 2
      assert s0.next_mature_ms == 150_000

      # At T+300s (cutoff T+0): e4 is mature, e5 and result still withheld.
      s1 = BroadcastDelay.filter_state(game, 300, @base_ms + 300_000)
      assert s1.sans == ~w(e4)
      assert s1.status == "playing"
      assert s1.result == nil
      assert s1.clock == nil
      assert s1.hidden_count == 1
      assert s1.next_mature_ms == 60_000

      # At T+360s (cutoff T+60s): both moves mature, finished_at (T+120s) still withheld!
      s2 = BroadcastDelay.filter_state(game, 300, @base_ms + 360_000)
      assert s2.sans == ~w(e4 e5)
      assert s2.status == "playing"
      assert s2.result == nil
      assert s2.hidden_count == 0
      assert s2.next_mature_ms == 60_000

      # At T+420s (cutoff T+120s): everything mature, result revealed.
      s3 = BroadcastDelay.filter_state(game, 300, @base_ms + 420_000)
      assert s3.sans == ~w(e4 e5)
      assert s3.status == "finished"
      assert s3.result == "1-0"
      assert s3.next_mature_ms == nil

      # Delayed PGN hides result before finish matures and reveals it after.
      pgn_before = BroadcastDelay.game_pgn(game, 300, @base_ms + 360_000)
      assert pgn_before =~ ~s([Result "*"])
      assert pgn_before =~ "1. e4"
      refute pgn_before =~ "1-0"

      pgn_after = BroadcastDelay.game_pgn(game, 300, @base_ms + 420_000)
      assert pgn_after =~ ~s([Result "1-0"])
    end
  end

  describe "OpenResults Outbox broadcast delay" do
    setup do
      start_supervised!(FakeIngest)
      FakeIngest.install()
      on_exit(fn -> Application.delete_env(:alnasl, :req_options) end)
      :ok
    end

    test "holds immature moves, streams mature prefixes, and reveals result only after delay" do
      own_put(broadcast_delay_seconds: 300)

      game =
        make_game(
          own().id,
          1,
          1,
          [{"e4", @base_ms}, {"e5", @base_ms + 60_000}],
          @base_ms + 120_000
        )

      clock = %{white_ms: 5_000_000, black_ms: 4_900_000, running: :black}
      Outbox.enqueue(game, clock, false)

      # At T+150s: nothing matures yet -> nothing sent, schedules delay wait of 150s.
      assert {:delay, 150_000} = Outbox.drain(100, @base_ms + 150_000)
      assert FakeIngest.requests() == []
      assert Outbox.pending_count() == 1

      # At T+300s: move 1 matures -> sends ["e4"] without result or live clock, stays pending!
      assert {:delay, 60_000} = Outbox.drain(100, @base_ms + 300_000)
      assert [{200, body1}] = FakeIngest.requests()
      assert body1["moves"] == ~w(e4)
      refute Map.has_key?(body1, "result")
      refute Map.has_key?(body1, "status")
      refute Map.has_key?(body1, "white_ms")
      assert Outbox.pending_count() == 1

      # Re-running at T+310s does NOT resend identical delayed payload.
      assert {:delay, 50_000} = Outbox.drain(100, @base_ms + 310_000)
      assert length(FakeIngest.requests()) == 1

      # At T+360s: move 2 matures, result still hidden.
      assert {:delay, 60_000} = Outbox.drain(100, @base_ms + 360_000)
      assert [{200, _}, {200, body2}] = FakeIngest.requests()
      assert body2["moves"] == ~w(e4 e5)
      refute Map.has_key?(body2, "result")
      assert Outbox.pending_count() == 1

      # At T+420s: finished_at matures -> sends final result and marks entry sent.
      assert :empty = Outbox.drain(100, @base_ms + 420_000)
      assert [_, _, {200, body3}] = FakeIngest.requests()
      assert body3["moves"] == ~w(e4 e5)
      assert body3["status"] == "finished"
      assert body3["result"] == "1-0"
      assert Outbox.pending_count() == 0
      assert Repo.one!(Entry).state == "sent"
    end

    test "one immature game does not block another mature game in the same tournament" do
      own_put(broadcast_delay_seconds: 300)

      g_immature = make_game(own().id, 1, 1, [{"d4", @base_ms + 250_000}])
      g_mature = make_game(own().id, 1, 2, [{"e4", @base_ms}])

      Outbox.enqueue(g_immature, nil, false)
      Outbox.enqueue(g_mature, nil, false)

      assert {:delay, 250_000} = Outbox.drain(100, @base_ms + 300_000)
      assert FakeIngest.game(1, 2).moves == ~w(e4)
      assert FakeIngest.game(1, 1) == nil
      assert Outbox.pending_count() == 1
    end
  end

  describe "LichessBroadcast delay" do
    setup do
      start_supervised!(FakeLichess)
      FakeLichess.install()

      on_exit(fn ->
        FakeLichess.uninstall()
      end)

      :ok
    end

    test "filters pushed PGN by delay and schedules follow-up until all moves mature" do
      own_put(
        broadcast_delay_seconds: 300,
        lichess_round_id: FakeLichess.round_id(),
        lichess_token: FakeLichess.token(),
        lichess_round: 1
      )

      game = make_game(own().id, 1, 1, [{"e4", @base_ms}, {"e5", @base_ms + 60_000}])
      Outbox.enqueue(game, nil, false)

      # At T+300s: only e4 is mature -> pushes e4, keeps game pending, returns {:delay, 60_000}.
      assert {{:delay, 60_000}, 1} = LichessBroadcast.deliver(@base_ms + 300_000)
      [{200, [g1]}] = FakeLichess.pushes()
      assert g1.moves == ~w(e4)
      assert LichessBroadcast.pending_count() == 1

      # At T+360s: both moves mature -> pushes e4 e5, clears pending count!
      assert {:empty, 1} = LichessBroadcast.deliver(@base_ms + 360_000)
      [{200, _}, {200, [g2]}] = FakeLichess.pushes()
      assert g2.moves == ~w(e4 e5)
      assert LichessBroadcast.pending_count() == 0
    end
  end
end
