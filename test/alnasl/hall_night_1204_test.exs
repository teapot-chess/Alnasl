defmodule Alnasl.HallNight1204Test do
  @moduledoc """
  A club evening, 2026-12-04, ten boards on one cable: what the boards'
  processes got wrong with their clocks, one test a complaint.

  * A clock standing still when its board is linked, or when "New game" is
    pressed, is handed to the new game at once, not when it is next pressed.
  * White absent: Black starts White's clock and the game has no move yet;
    the running clock goes out all the same.
  * Two zeros from a clock that has not said its times yet are "unknown",
    not two fallen flags.
  * Which half of a clock is White's, once the clock has shown it, is kept
    with the board: through a restart, and as a guess for its neighbours.
  * "Move missing?" can be answered "no" by the arbiter, and a clock can be
    turned round by hand.
  """

  use Alnasl.HallCase

  alias Alnasl.{Boards, Clock, Games, Settings}
  alias Alnasl.Boards.Board

  defp outbox do
    Repo.all(from e in Alnasl.Outbox.Entry, order_by: e.id, select: e.body)
    |> Enum.map(&Jason.decode!/1)
  end

  describe "the clock a new game starts with" do
    test "a clock standing still when the board is linked is the game's at once" do
      board = fake_dgt("FAKE1")
      eventually(fn -> Boards.snapshot(board.id).connected? end)
      set_clock("FAKE1", {:still, :white}, 5_430_000, 5_430_000)
      eventually(fn -> Boards.snapshot(board.id)[:board_clock] end)

      {:ok, _board} = Boards.link(Boards.get!(board.id), 1, 1)

      # Nobody touches the clock: the game has it anyway.
      eventually(fn ->
        match?(%{white_ms: 5_430_000, black_ms: 5_430_000}, Boards.snapshot(board.id).clock)
      end)
    end

    test "after New game, the clock is there before anybody presses it" do
      board = fake_dgt("FAKE1", %{round: 1, board_no: 1})
      eventually(fn -> Boards.snapshot(board.id).raw end)
      set_clock("FAKE1", {:still, :white}, 5_430_000, 5_430_000)
      eventually(fn -> Boards.snapshot(board.id).clock end)
      play_on("FAKE1", board.id, ~w(e4))

      Games.finish(Games.get(1, 1), "1-0")
      Boards.new_game(board.id, :extra)
      eventually(fn -> Boards.snapshot(board.id).plies == [] end)

      assert %{white_ms: 5_430_000} = Boards.snapshot(board.id).clock
    end
  end

  test "White absent: the clock that runs before the first move goes out" do
    Settings.put("clock_heartbeat_s", 3600)
    board = fake_dgt("FAKE1", %{round: 1, board_no: 1})
    eventually(fn -> Boards.snapshot(board.id).raw end)

    set_clock("FAKE1", {:still, :white})
    eventually(fn -> Boards.snapshot(board.id).clock end)
    set_clock("FAKE1", :white, 5_390_000, 5_400_000)

    eventually(fn -> Enum.any?(outbox(), &(&1["running"] == "white")) end)
    assert Boards.snapshot(board.id).plies == []
  end

  test "two zeros before the clock has said anything are no time at all" do
    {clock, _pressed?} =
      Clock.update(Clock.new(), 0, %{white_ms: 0, black_ms: 0, running: :none})

    assert %{white_ms: nil, black_ms: nil} = Clock.read(clock, 0)
    assert Clock.format(nil) == "-:--"

    # A running clock at zero is a flag, and says so.
    {clock, _pressed?} =
      Clock.update(Clock.new(), 0, %{white_ms: 0, black_ms: 0, running: :white})

    assert %{white_ms: 0} = Clock.read(clock, 0)
  end

  describe "which half is White's, kept with the board" do
    test "shown by the times, kept in the board's row, and still there after a restart" do
      board = fake_dgt("FAKE1", %{round: 1, board_no: 1})
      eventually(fn -> Boards.snapshot(board.id).raw end)

      # The "black" half runs with the pieces untouched: it is White's.
      set_clock("FAKE1", {:still, :black})
      set_clock("FAKE1", :black, 5_400_000, 5_000_000)
      eventually(fn -> Boards.get!(board.id).clock_turned == true end)

      Boards.stop(Boards.get!(board.id))
      eventually(fn -> not Boards.running?(board.id) end)
      {:ok, _pid} = Boards.start(Boards.get!(board.id))
      eventually(fn -> Boards.snapshot(board.id).connected? end)

      assert Boards.get!(board.id).clock_turned == true
      eventually(fn -> match?(%{running: :white}, Boards.snapshot(board.id).clock) end)
    end

    test "the hall's pattern: all alike, or alternating from table to table" do
      hall = Alnasl.Halls.own_id()

      put = fn table, turned ->
        {:ok, b} =
          Boards.create(%{name: "T#{table}", driver: "simulator", table_no: table, hall_id: hall})

        b |> Ecto.Changeset.change(clock_turned: turned) |> Repo.update!()
      end

      me = put.(9, nil)
      assert Boards.clock_pattern(me) == nil

      put.(1, false)
      # One board is no pattern.
      assert Boards.clock_pattern(me) == nil

      put.(3, false)
      assert Boards.clock_pattern(me) == false

      put.(2, true)
      put.(4, true)
      # Odd tables one way, even the other.
      assert Boards.clock_pattern(me) == false
      assert Boards.clock_pattern(%Board{me | table_no: 6}) == true

      # A board that breaks it leaves no pattern to guess by.
      put.(5, true)
      assert Boards.clock_pattern(me) == nil
    end
  end

  describe "the arbiter's word on the clock" do
    setup do
      Settings.put("tracker", %{"settle_ms" => 60_000})
      board = fake_dgt("FAKE1", %{round: 1, board_no: 1})
      eventually(fn -> Boards.snapshot(board.id).connected? end)
      {:ok, board: board}
    end

    test "'Move missing?' answered no: gone, and logged", %{board: board} do
      set_clock("FAKE1", :white, 5_400_000, 5_400_000)
      eventually(fn -> Boards.snapshot(board.id).clock end)
      set_pieces("FAKE1", hd(boards_after(~w(e4))))
      set_clock("FAKE1", :black, 5_390_000, 5_400_000)
      eventually(fn -> sans(board.id) == ~w(e4) end)

      # Two presses and no move.
      set_clock("FAKE1", :white, 5_390_000, 5_380_000)
      set_clock("FAKE1", :black, 5_370_000, 5_380_000)
      eventually(fn -> Boards.snapshot(board.id).warning == :move_missing end)

      Boards.dismiss_missing(board.id)
      eventually(fn -> Boards.snapshot(board.id).warning == nil end)
      assert "repair.missing_dismissed" in log_kinds()
    end

    test "a clock turned round by hand: the other half is White's, and the board keeps it",
         %{board: board} do
      set_clock("FAKE1", :white, 5_400_000, 5_400_000)
      eventually(fn -> match?(%{running: :white}, Boards.snapshot(board.id).clock) end)

      Boards.turn_clock(board.id)
      eventually(fn -> match?(%{running: :black}, Boards.snapshot(board.id).clock) end)
      assert "repair.clock_turned" in log_kinds()
      eventually(fn -> Boards.get!(board.id).clock_turned == true end)
    end
  end
end
