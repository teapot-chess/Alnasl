defmodule Alnasl.ReportsSideBySideTest do
  @moduledoc "Reports to the pairing program: a withdrawn code beside a good one; the listing and its ETag."
  use Alnasl.DataCase, async: false
  @moduletag :capture_log
  @moduletag timeout: 120_000

  import Alnasl.LinkHelpers

  alias Alnasl.{FakeOpenPairings, Games, OpenPairings, Outbox, Repo, Tournaments}
  alias Alnasl.Destination.OpenPairings, as: Reports
  alias Alnasl.Destination.Sender

  setup do
    pairing_program()
    :ok
  end

  # A tournament and the code that reaches it, so the code can be withdrawn.
  defp with_code(id, opts) do
    FakeOpenPairings.add_tournament(id, opts)
    code = FakeOpenPairings.code(id)
    {:ok, _, _} = OpenPairings.add_code(code)
    {by_remote(id), code}
  end

  defp move(t, no, san) do
    game = Games.ensure(t.id, 1, no, Games.pairing_attrs(Tournaments.board(t.id, 1, no)))
    {game, _} = Games.apply_event(game, {:moves, [%{san: san, flags: [], clock: nil}]}, 1_000)
    Outbox.enqueue(game, nil, false)
  end

  defp posts(id),
    do: length(FakeOpenPairings.requests("POST", "tournaments/#{id}/games"))

  defp until(fun, ms) do
    t0 = System.monotonic_time(:millisecond)

    Stream.repeatedly(fn ->
      cond do
        fun.() -> System.monotonic_time(:millisecond) - t0
        System.monotonic_time(:millisecond) - t0 > ms -> :never
        true -> Process.sleep(20) && nil
      end
    end)
    |> Enum.find(& &1)
  end

  test "64 waiting games of a withdrawn code do not keep another tournament's games from going out" do
    {first, code} = with_code(17, name: "Withdrawn", boards: 70)
    {second, _} = with_code(18, name: "Good", boards: 2)
    FakeOpenPairings.withdraw(code)
    poll()

    for no <- 1..70, do: move(first, no, "e4")
    move(second, 1, "d4")

    results = for _ <- 1..5, do: Reports.deliver()

    assert posts(18) > 0,
           "five rounds of sending and nothing for the good tournament: #{inspect(results)}"
  end

  test "one waiting game of a withdrawn code does not slow down the other tournament's moves" do
    {first, code} = with_code(17, name: "Withdrawn", boards: 2)
    {second, _} = with_code(18, name: "Good", boards: 2)
    FakeOpenPairings.withdraw(code)
    poll()

    move(first, 1, "e4")
    move(second, 1, "d4")
    sender = start_supervised!({Sender, destination: Reports, name: :sweep_reports})
    assert is_integer(until(fn -> posts(18) == 1 end, 5_000))
    Process.sleep(200)

    move(second, 1, "d5")
    send(sender, :deliver)
    waited = until(fn -> posts(18) == 2 end, 8_000)
    status = GenServer.call(sender, :status)

    assert is_integer(waited),
           "not sent within 8 s: #{inspect(Map.take(status, [:state, :last_error, :next_try_at]))}, now #{DateTime.utc_now(:second)}"
  end

  test "a round paired while the box was being stopped is fetched after the restart" do
    {first, _} = with_code(17, name: "Open", boards: 2)
    [link] = Tournaments.links()
    FakeOpenPairings.pair(17, 2, 2)

    # The box stops (an update, the power) right after the poll noted the new ETag.
    parent = self()

    :telemetry.attach(
      "sweep-stop",
      [:alnasl, :repo, :query],
      fn _e, _m, meta, _c ->
        if self() != parent and meta.query =~ ~r/^UPDATE "\w*links"/,
          do: Process.exit(self(), :kill)
      end,
      nil
    )

    {pid, ref} = spawn_monitor(fn -> OpenPairings.poll(Repo.reload!(link)) end)
    assert_receive {:DOWN, ^ref, :process, ^pid, :killed}, 5_000
    :telemetry.detach("sweep-stop")

    # Started again: asked five times, as the poller would.
    for _ <- 1..5, do: poll()

    assert 2 in Tournaments.rounds(first.id),
           "round 2 is paired in OpenPairings, the box has #{inspect(Tournaments.rounds(first.id))}"
  end
end
