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
            {:moves, [%{san: san, flags: [], clock: clock_at(at_ms)}]},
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

  # A clock that tells which move it was read with: the seconds since the start.
  defp clock_at(at_ms),
    do: %{white_ms: 5_000_000 - (at_ms - @base_ms), black_ms: 4_900_000 - (at_ms - @base_ms)}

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

      # At T+300s: move 1 matures -> sends ["e4"] without result, with the
      # clocks as they stood after e4, and stays pending!
      assert {:delay, 60_000} = Outbox.drain(100, @base_ms + 300_000)
      assert [{200, body1}] = FakeIngest.requests()
      assert body1["moves"] == ~w(e4)
      refute Map.has_key?(body1, "result")
      refute Map.has_key?(body1, "status")
      assert %{"white_ms" => 5_000_000, "black_ms" => 4_900_000, "running" => "black"} = body1
      # The clock is five minutes old, and so is the page: it runs from now.
      assert %{"clock_age_ms" => 0, "behind_ms" => 300_000} = body1

      assert body1["timeline"] == [
               %{
                 "age_ms" => 300_000,
                 "white_ms" => 5_000_000,
                 "black_ms" => 4_900_000,
                 "running" => "black"
               }
             ]

      assert Outbox.pending_count() == 1

      # Re-running at T+310s does NOT resend identical delayed payload.
      assert {:delay, 50_000} = Outbox.drain(100, @base_ms + 310_000)
      assert length(FakeIngest.requests()) == 1

      # At T+360s: move 2 matures, result still hidden.
      assert {:delay, 60_000} = Outbox.drain(100, @base_ms + 360_000)
      assert [{200, _}, {200, body2}] = FakeIngest.requests()
      assert body2["moves"] == ~w(e4 e5)
      refute Map.has_key?(body2, "result")
      refute Map.has_key?(body2, "finished_age_ms")
      # The game is over in the hall, and the page is not told: e5 was played,
      # so White's clock runs.
      assert %{"white_ms" => 4_940_000, "running" => "white"} = body2
      # Only of the move the page did not have.
      assert [%{"age_ms" => 300_000, "white_ms" => 4_940_000, "running" => "white"}] =
               body2["timeline"]

      assert Outbox.pending_count() == 1

      # At T+420s: finished_at matures -> sends final result and marks entry sent.
      assert :empty = Outbox.drain(100, @base_ms + 420_000)
      assert [_, _, {200, body3}] = FakeIngest.requests()
      assert body3["moves"] == ~w(e4 e5)
      assert body3["status"] == "finished"
      assert body3["result"] == "1-0"
      assert %{"running" => "none", "finished_age_ms" => 300_000} = body3
      refute Map.has_key?(body3, "timeline")
      assert Outbox.pending_count() == 0
      assert Repo.one!(Entry).state == "sent"
    end

    test "nothing in a body tells of a move, a clock or a result that is withheld" do
      moves = [{"e4", @base_ms}, {"e5", @base_ms + 60_000}, {"Nf3", @base_ms + 61_000}]
      seen = make_game(own().id, 1, 1, Enum.take(moves, 1))
      more = make_game(own().id, 1, 2, moves, @base_ms + 62_000)

      # A game that stood still after e4, and one that raced on and ended:
      # five minutes later the same is said of both.
      now = @base_ms + 301_000

      assert Map.delete(BroadcastDelay.delayed_body(seen, false, 300, now), "board") ==
               Map.delete(BroadcastDelay.delayed_body(more, false, 300, now), "board")
    end

    test "a body that is a second older is not sent again" do
      game = make_game(own().id, 1, 1, [{"e4", @base_ms}, {"e5", @base_ms + 60_000}])

      [a, b] =
        for later <- [301_000, 330_000],
            do: BroadcastDelay.delayed_body(game, false, 300, @base_ms + later)

      assert a != b
      assert BroadcastDelay.body_digest(a) == BroadcastDelay.body_digest(b)

      own_put(broadcast_delay_seconds: 300)
      Outbox.enqueue(game, nil, false)

      for later <- [300_000, 301_000, 315_000, 359_000],
          do: assert({:delay, _wait} = Outbox.drain(100, @base_ms + later))

      assert length(FakeIngest.requests()) == 1
    end

    test "moves without a clock or a time say what is known, and Black may begin" do
      game = make_game(own().id, 1, 1, [{"e4", @base_ms}])

      %{plies: [ply]} = BroadcastDelay.filter_state(game, 0)
      assert %{"clock" => %{}, "at" => @base_ms} = ply
      bare = Map.merge(ply, %{"clock" => nil, "at" => nil})
      assert BroadcastDelay.timeline(game, [bare, ply], 0, @base_ms + 5) |> hd() == %{}

      black = %{game | start_fen: "4k3/8/8/8/8/8/8/4K3 b - - 0 1"}
      assert [%{"running" => "white"}] = BroadcastDelay.timeline(black, [ply], 0, @base_ms)
    end

    test "switched on in the middle of a game: the page stands still, its clock too" do
      now = System.os_time(:millisecond)
      moves = [{"e4", now - 900_000}, {"e5", now - 20_000}, {"Nf3", now - 10_000}]
      game = make_game(own().id, 1, 1, moves)
      Outbox.enqueue(game, %{white_ms: 1_000, black_ms: 1_000, running: :black}, false)
      assert Outbox.drain(100, now) == :empty

      own_put(broadcast_delay_seconds: 300)

      {game, _} =
        Games.apply_event(game, {:moves, [%{san: "Nc6", flags: [], clock: nil}]}, now)

      Outbox.enqueue(game, nil, false)
      assert {:delay, _wait} = Outbox.drain(100, now)

      assert [_live, {200, still}] = FakeIngest.requests()
      # What was online already, and nothing of Nc6.
      assert still["moves"] == ~w(e4 e5 Nf3)
      assert still["running"] == "none"
      for key <- ~w(white_ms black_ms timeline behind_ms), do: refute(Map.has_key?(still, key))

      # Once.
      assert {:delay, _wait} = Outbox.drain(100, now + 1_000)
      assert length(FakeIngest.requests()) == 2

      # Caught up: the game goes on, with its clocks.
      assert Outbox.drain(100, now + 300_000) == :empty
      assert {200, %{"moves" => ~w(e4 e5 Nf3 Nc6)}} = List.last(FakeIngest.requests())
    end
  end

  describe "without a delay" do
    setup do
      start_supervised!(FakeIngest)
      FakeIngest.install()
      on_exit(fn -> Application.delete_env(:alnasl, :req_options) end)
      :ok
    end

    test "the moves the site was not given yet say when they were played" do
      now = System.os_time(:millisecond)
      # An hour offline: the queue has it all, and sends it at once.
      game = make_game(own().id, 1, 1, [{"e4", now - 3_600_000}, {"e5", now - 1_800_000}])
      Outbox.enqueue(game, nil, false)
      assert Outbox.drain() == :empty

      assert [{200, body}] = FakeIngest.requests()
      assert [%{"age_ms" => hour, "running" => "black"}, %{"age_ms" => half}] = body["timeline"]
      assert_in_delta hour, 3_600_000, 5_000
      assert_in_delta half, 1_800_000, 5_000
      refute Map.has_key?(body, "behind_ms")

      # A clock that is only read again says nothing of moves.
      Outbox.enqueue(game, %{white_ms: 1, black_ms: 2, running: :white}, false)
      assert Outbox.drain() == :empty
      refute Map.has_key?(FakeIngest.requests() |> List.last() |> elem(1), "timeline")

      # The next move: its own entry, not the game's.
      {game, _} = Games.apply_event(game, {:moves, [%{san: "Nf3", flags: [], clock: nil}]}, now)
      Outbox.enqueue(game, nil, false)
      assert Outbox.drain() == :empty

      assert {200, %{"moves" => ~w(e4 e5 Nf3), "timeline" => [%{"age_ms" => _}]}} =
               List.last(FakeIngest.requests())

      # A correction: all of it again.
      Outbox.enqueue(game, nil, true)
      assert Outbox.drain() == :empty
      assert length((FakeIngest.requests() |> List.last() |> elem(1))["timeline"]) == 3

      # Nothing of it is kept in the rows.
      refute Enum.any?(Repo.all(Entry), &(&1.body =~ "timeline"))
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
