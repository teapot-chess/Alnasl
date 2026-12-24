defmodule Alnasl.SendingSideBySideTest do
  @moduledoc "One tournament's trouble and the other tournaments' moves."
  use Alnasl.DataCase, async: false
  @moduletag :capture_log
  @moduletag timeout: 120_000

  alias Alnasl.{FakeIngest, FakeLichess, Games, Outbox}
  alias Alnasl.Destination.{LichessBroadcast, OpenResults, Sender}
  alias Alnasl.Tournaments.Tournament

  setup do
    start_supervised!(FakeIngest)
    FakeIngest.install()
    start_supervised!(FakeLichess)
    FakeLichess.install()

    on_exit(fn ->
      Application.delete_env(:alnasl, :req_options)
      Application.delete_env(:alnasl, :lichess_coalesce_ms)
      FakeLichess.uninstall()
    end)

    :ok
  end

  defp play(game, sans, at \\ 1_000) do
    Enum.reduce(sans, game, fn san, game ->
      {game, _} = Games.apply_event(game, {:moves, [%{san: san, flags: [], clock: nil}]}, at)
      Outbox.enqueue(game, nil, false)
    end)
  end

  defp second_tournament(attrs) do
    Repo.insert!(
      struct(
        %Tournament{
          kind: "linked",
          name: "Second",
          round: 1,
          server_url: own().server_url,
          slug: own().slug,
          relay_key: own().relay_key
        },
        attrs
      )
    )
  end

  defp until(fun, ms) do
    t0 = System.monotonic_time(:millisecond)
    loop(fun, t0, t0 + ms)
  end

  defp loop(fun, t0, deadline) do
    now = System.monotonic_time(:millisecond)

    cond do
      fun.() ->
        now - t0

      now > deadline ->
        :never

      true ->
        Process.sleep(20)
        loop(fun, t0, deadline)
    end
  end

  test "a refused relay key of tournament B does not slow down tournament A's moves" do
    b = second_tournament(relay_key: "orrk_wrong")
    ours = Games.ensure(own().id, 1, 1, %{white: "W", black: "B"})
    theirs = Games.ensure(b.id, 1, 2, %{white: "W", black: "B"})

    {:ok, sender} =
      start_supervised({Sender, destination: OpenResults, name: :sweep_sender})
      |> case do
        {:ok, pid} -> {:ok, pid}
        other -> other
      end

    play(theirs, ~w(e4))
    ours = play(ours, ~w(d4))
    send(sender, :deliver)

    assert is_integer(
             until(fn -> (FakeIngest.game(1, 1) || %{moves: []}).moves == ~w(d4) end, 3_000)
           )

    Process.sleep(200)

    # Now A plays on. How long until the results site has it?
    play(ours, ~w(d5))
    send(sender, :deliver)
    waited = until(fn -> FakeIngest.game(1, 1).moves == ~w(d4 d5) end, 8_000)
    status = GenServer.call(sender, :status)

    assert is_integer(waited) and waited < 5_000,
           "A's move was not sent within 8 s; sender: #{inspect(Map.take(status, [:state, :last_error, :next_try_at]))}, now #{DateTime.utc_now(:second)}"
  end

  test "with a broadcast delay every board reaches Lichess, also those past board 64" do
    own_put(broadcast_delay_seconds: 60)
    now = System.os_time(:millisecond)

    for board <- 1..70 do
      g = Games.ensure(own().id, 1, board, %{white: "W#{board}", black: "B#{board}"})
      # One move two minutes ago (public), one ten seconds ago (withheld).
      g = play(g, ~w(e4), now - 120_000)
      play(g, ~w(e5), now - 10_000)
    end

    results = for _ <- 1..6, do: LichessBroadcast.deliver()
    held = FakeLichess.games() |> Map.keys() |> length()

    assert held == 70,
           "Lichess has #{held} of 70 boards after six rounds of sending: #{inspect(results)}"
  end
end
