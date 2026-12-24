defmodule Alnasl.OutboxBoardNotShownTest do
  @moduledoc """
  A board that is not on the results page - a spare one with a free game, one
  the arbiter hid, one of a round that is not published yet - waits by
  itself. It used to stop the live moves of the whole tournament.
  """
  use Alnasl.DataCase, async: false
  @moduletag :capture_log

  alias Alnasl.{FakeIngest, Games, Outbox}
  alias Alnasl.Destination.{OpenResults, Sender}
  alias Alnasl.Outbox.Entry

  @now 1_790_000_000_000

  setup do
    start_supervised!(FakeIngest)
    FakeIngest.install()
    on_exit(fn -> Application.delete_env(:alnasl, :req_options) end)
    :ok
  end

  defp new_game(board), do: Games.ensure(1, board, %{white: "White", black: "Black"})

  defp play(game, sans, at \\ 1_000) do
    Enum.reduce(sans, game, fn san, game ->
      {game, _} = Games.apply_event(game, {:moves, [%{san: san, flags: [], clock: nil}]}, at)
      Outbox.enqueue(game, nil, false)
    end)
  end

  defp batch(now_ms) do
    [{_tournament, result, sent}] = Outbox.deliver_each(25, MapSet.new(), now_ms)
    {result, sent}
  end

  # How often the server was asked for this board.
  defp asked(board), do: Enum.count(FakeIngest.requests(), fn {_, b} -> b["board"] == board end)

  defp waiting,
    do: Repo.all(from e in Entry, where: e.state == "pending", select: e.board_no) |> Enum.uniq()

  test "the other boards' moves go out, and this board's are kept" do
    FakeIngest.hide([{1, 9}])
    play(new_game(9), ~w(e4 e5))
    play(new_game(1), ~w(d4 d5))
    play(new_game(2), ~w(c4))

    assert {{:delay, 1_000}, 2} = batch(@now)
    assert FakeIngest.game(1, 1).moves == ~w(d4 d5)
    assert FakeIngest.game(1, 2).moves == ~w(c4)
    assert waiting() == [9]
  end

  test "it is asked about less and less often, whatever the other boards do" do
    FakeIngest.hide([{1, 9}])
    play(new_game(9), ~w(e4))
    other = play(new_game(1), ~w(d4))

    assert {{:delay, 1_000}, 1} = batch(@now)
    play(other, ~w(d5))
    assert {{:delay, 600}, 1} = batch(@now + 400)
    assert asked(9) == 1

    assert {{:delay, 2_000}, 0} = batch(@now + 1_000)
    assert {{:delay, 4_000}, 0} = batch(@now + 3_000)
    assert asked(9) == 3

    # Never more than a minute apart.
    last =
      Enum.reduce(1..8, @now + 7_000, fn _, at ->
        assert {{:delay, wait}, 0} = batch(at)
        assert wait <= 60_000
        at + wait
      end)

    assert {{:delay, 60_000}, 0} = batch(last)

    # A clock set back does not make it wait for hours.
    assert {{:delay, 60_000}, 0} = batch(last - 3_600_000)
  end

  test "it goes, with every move, once the page shows the board" do
    FakeIngest.hide([{1, 9}])
    game = play(new_game(9), ~w(e4))
    assert {{:delay, 1_000}, 0} = batch(@now)
    play(game, ~w(e5 Nf3))

    FakeIngest.hide([])
    assert {:empty, 1} = batch(@now + 1_000)
    assert FakeIngest.game(1, 9).moves == ~w(e4 e5 Nf3)
    assert waiting() == []

    # And a next time starts from a second again.
    FakeIngest.hide([{1, 9}])
    play(Games.get!(game.id), ~w(Nc6))
    assert {{:delay, 1_000}, 0} = batch(@now + 2_000)
  end

  test "more boards that wait than fit in one batch do not keep the rest from their turn" do
    FakeIngest.hide(for board <- 1..30, do: {1, board})
    for board <- 1..30, do: play(new_game(board), ~w(e4))
    play(new_game(31), ~w(d4))

    assert {:more, 0} = batch(@now)
    assert {{:delay, _}, 1} = batch(@now)
    assert FakeIngest.game(1, 31).moves == ~w(d4)
    assert length(FakeIngest.requests()) == 31
  end

  test "the same with a broadcast delay" do
    own_put(broadcast_delay_seconds: 300)
    FakeIngest.hide([{1, 9}])
    play(new_game(9), ~w(e4), @now)
    play(new_game(1), ~w(d4), @now)

    assert {{:delay, 1_000}, 1} = batch(@now + 300_000)
    assert FakeIngest.game(1, 1).moves == ~w(d4)
    assert {{:delay, 500}, 0} = batch(@now + 300_500)
    assert asked(9) == 1

    FakeIngest.hide([])
    assert {:empty, 1} = batch(@now + 301_000)
    assert FakeIngest.game(1, 9).moves == ~w(e4)
  end

  test "a refused key still stops the tournament" do
    FakeIngest.hide([{1, 9}])
    play(new_game(9), ~w(e4))
    play(new_game(1), ~w(d4))
    own_put(relay_key: "orrk_wrong")
    assert {{:blocked, {401, "unauthorized"}}, 0} = batch(@now)
    assert length(FakeIngest.requests()) == 1
  end

  test "the page says which boards wait, and the log says it once" do
    FakeIngest.hide([{1, 9}])
    play(new_game(9), ~w(e4))
    assert {{:delay, _}, 0} = batch(@now)
    assert {{:delay, _}, 0} = batch(@now + 1_000)

    assert [%{count: 1, why: {:not_shown, [{1, 9}]}}] = Outbox.waiting_report()
    assert Outbox.stuck_count() == 0

    assert AlnaslWeb.DestinationWords.waiting_why({:not_shown, [{1, 7}, {1, 9}, {2, 3}]}) =~
             "round 1, board 7, 9; round 2, board 3"

    crowd = for board <- 1..13, do: {1, board}
    assert AlnaslWeb.DestinationWords.waiting_why({:not_shown, crowd}) =~ "13 boards"

    assert [%{board_no: 9, round: 1}] = Alnasl.Log.list(kind: "outbox.not_shown")
  end

  test "with the sender: a move on another board goes at once, and Send now asks again" do
    FakeIngest.hide([{1, 9}])
    start_supervised!({Sender, destination: OpenResults, name: Outbox})
    play(new_game(9), ~w(e4))
    Outbox.kick()
    # Several refusals, so that a pause would be long by now.
    eventually(fn -> asked(9) >= 3 end)

    play(new_game(1), ~w(d4))
    Outbox.kick()
    eventually(fn -> FakeIngest.game(1, 1) != nil end, 1_000)
    assert Outbox.status().state == :connected

    FakeIngest.hide([])
    Outbox.send_now()
    eventually(fn -> FakeIngest.game(1, 9) != nil end, 1_000)
  end

  defp eventually(fun, left \\ 8_000)
  defp eventually(_fun, left) when left <= 0, do: flunk("it did not happen")

  defp eventually(fun, left) do
    unless fun.() do
      Process.sleep(25)
      eventually(fun, left - 25)
    end
  end
end
