defmodule Alnasl.WrongStartTest do
  @moduledoc """
  The hall, 2026-11-29: Black's king and queen swapped, the clock started,
  and the game "began from the board" with the swap as its start, "Ready"
  for ever after. A setup mistake is never a start the box takes by itself,
  whichever half of the clock runs, the board turned round or not.
  """

  use Alnasl.HallCase

  alias Alnasl.{Chess, StartCheck, Tournaments}

  @start Position.start()

  defp sq(name), do: Position.square_index(name)

  defp swap(board, a, b),
    do: board |> put_elem(sq(a), elem(board, sq(b))) |> put_elem(sq(b), elem(board, sq(a)))

  defp swapped, do: swap(@start, "d8", "e8")

  defp other(:white), do: :black
  defp other(:black), do: :white

  # The times with `half` running and White's time (on that half) lower.
  defp running(half, whites) do
    if half == :white, do: {whites, 5_400_000}, else: {5_400_000, whites}
  end

  defp start_clock(port, half, whites \\ 5_000_000) do
    {w, b} = running(half, whites)
    set_clock(port, half, w, b)
  end

  # White pressed: the other half runs, White's time where it stopped.
  defp white_presses(port, half, whites \\ 4_990_000) do
    {w, b} = running(half, whites)
    set_clock(port, other(half), w, b)
  end

  # `half` is Black's, standing at 5_000_000; White's stops at 5_390_000.
  defp black_runs(port, :white), do: set_clock(port, :white, 5_000_000, 5_390_000)
  defp black_runs(port, :black), do: set_clock(port, :black, 5_390_000, 5_000_000)

  # `fun` stays true for `ms`: longer than the box waits before it begins a
  # game from the board (2 s of clock, 1 s of stillness).
  defp stays(fun, ms) do
    deadline = System.monotonic_time(:millisecond) + ms
    stays_until(fun, deadline)
  end

  defp stays_until(fun, deadline) do
    assert fun.()

    if System.monotonic_time(:millisecond) < deadline do
      receive do
      after
        50 -> :ok
      end

      stays_until(fun, deadline)
    end
  end

  defp linked(port \\ "FAKE1") do
    board = fake_dgt(port, %{round: 1, board_no: 1})
    eventually(fn -> Boards.snapshot(board.id).raw end)
    board
  end

  defp wrong?(board), do: Boards.snapshot(board.id).status == :wrong_start

  defp not_adopted?(board) do
    s = Boards.snapshot(board.id)
    s.status == :wrong_start and s.plies == [] and s.start_fen == Chess.start_fen()
  end

  for half <- [:white, :black] do
    describe "the clock started on its #{half} half over a king and queen swapped" do
      test "is no start: red, named, not saved" do
        half = unquote(half)
        board = linked()
        set_pieces("FAKE1", swapped())
        eventually(fn -> wrong?(board) end)

        start_clock("FAKE1", half)
        eventually(fn -> "game.wrong_start" in log_kinds() end)
        stays(fn -> not_adopted?(board) end, 3_500)

        snapshot = Boards.snapshot(board.id)
        assert [{:swapped, {:b, :q}, _, {:b, :k}, _}] = snapshot.wrong_start
        refute "game.from_board" in log_kinds()
        assert Games.get(1, 1).start_fen == nil
      end

      test "put right while it runs: the first move starts the game, times on the right side" do
        half = unquote(half)
        board = linked()
        set_pieces("FAKE1", swapped())
        start_clock("FAKE1", half)
        eventually(fn -> "game.wrong_start" in log_kinds() end)

        # Hands fixing the setup press the lever to and fro: not moves.
        white_presses("FAKE1", half, 5_000_000)
        eventually(fn -> Boards.snapshot(board.id).clock.running != nil end)
        start_clock("FAKE1", half)
        white_presses("FAKE1", half, 5_000_000)
        start_clock("FAKE1", half)
        stays(fn -> not_adopted?(board) end, 1_000)

        set_pieces("FAKE1", @start)
        eventually(fn -> "game.start_put_right" in log_kinds() end)

        snapshot =
          eventually(fn ->
            s = Boards.snapshot(board.id)
            s.status == :waiting_start && s
          end)

        # The half that runs over the starting position is White's.
        assert snapshot.clock.running == :white
        assert snapshot.clock_alarm == nil and snapshot.warning == nil
        assert snapshot.wrong_start == []

        play_on("FAKE1", board.id, ~w(e4))
        white_presses("FAKE1", half)
        eventually(fn -> Boards.snapshot(board.id).clock.running == :black end)

        snapshot = Boards.snapshot(board.id)
        assert sans(board.id) == ~w(e4)
        assert snapshot.status == :live and snapshot.clock_alarm == nil
        assert snapshot.warning == nil

        assert snapshot.clock.white_ms <= 4_990_000 and
                 snapshot.clock.black_ms in 5_390_000..5_400_000

        assert Games.get(1, 1).start_fen == nil
      end

      test "put right with the other half running by then: that half is White's, no alarm" do
        half = unquote(half)
        board = linked()
        set_pieces("FAKE1", swapped())
        start_clock("FAKE1", half)
        eventually(fn -> "game.wrong_start" in log_kinds() end)
        white_presses("FAKE1", half, 5_000_000)
        stays(fn -> not_adopted?(board) end, 500)

        set_pieces("FAKE1", @start)
        eventually(fn -> "game.start_put_right" in log_kinds() end)
        eventually(fn -> Boards.snapshot(board.id).clock.running == :white end)
        assert Boards.snapshot(board.id).clock_alarm == nil

        play_on("FAKE1", board.id, ~w(e4))
        # The half that runs now (White's) stops at 5_390_000; the other
        # one, standing at 5_000_000 since the fixing, is Black's and runs.
        black_runs("FAKE1", half)

        eventually(fn -> Boards.snapshot(board.id).clock.running == :black end)
        snapshot = Boards.snapshot(board.id)
        assert snapshot.clock_alarm == nil and snapshot.warning == nil
        assert snapshot.clock.white_ms <= 5_390_000
        refute "clock.wrong_side" in log_kinds()
      end

      test "stopped, put right, started again on the other half: that half is White's" do
        half = unquote(half)
        board = linked()
        set_pieces("FAKE1", swapped())
        start_clock("FAKE1", half)
        eventually(fn -> "game.wrong_start" in log_kinds() end)

        set_clock("FAKE1", {:still, half})
        eventually(fn -> Boards.snapshot(board.id).clock.running == :none end)
        set_pieces("FAKE1", @start)
        eventually(fn -> Boards.snapshot(board.id).status == :waiting_start end)

        start_clock("FAKE1", other(half))
        eventually(fn -> Boards.snapshot(board.id).clock.running == :white end)
        assert Boards.snapshot(board.id).clock_alarm == nil

        play_on("FAKE1", board.id, ~w(e4))
        white_presses("FAKE1", other(half))
        eventually(fn -> Boards.snapshot(board.id).clock.running == :black end)
        snapshot = Boards.snapshot(board.id)

        assert snapshot.clock.white_ms <= 4_990_000 and
                 snapshot.clock.black_ms in 5_390_000..5_400_000

        assert snapshot.clock_alarm == nil and snapshot.warning == nil
      end

      test "a first move played over the swap: the move counts, the start stays the normal one" do
        half = unquote(half)
        board = linked()
        set_pieces("FAKE1", swapped())
        start_clock("FAKE1", half)
        eventually(fn -> "game.wrong_start" in log_kinds() end)

        e4 = swapped() |> put_elem(sq("e2"), nil) |> put_elem(sq("e4"), {:w, :p})
        set_pieces("FAKE1", e4)
        white_presses("FAKE1", half)
        # The tracker reads the swapped pair as pieces heard as each other
        # (crosstalk), as it would in any game: 1.e4 from the starting
        # position, never the swap as a start.
        eventually(fn -> sans(board.id) == ~w(e4) end)
        stays(fn -> Boards.snapshot(board.id).start_fen == Chess.start_fen() end, 3_000)
        refute "game.from_board" in log_kinds()
        assert Games.get(1, 1).start_fen == nil
      end

      test "the arbiter's \"Start from this position\": White to move, this half is White's" do
        half = unquote(half)
        board = linked()
        set_pieces("FAKE1", swapped())
        start_clock("FAKE1", half)
        eventually(fn -> "game.wrong_start" in log_kinds() end)

        assert Boards.start_here(board.id) == :ok
        fen = Position.fen(swapped(), :w)
        snapshot = Boards.snapshot(board.id)
        assert snapshot.start_fen == fen and snapshot.status == :waiting_start
        assert snapshot.standard_start? == false and snapshot.wrong_start == []
        assert snapshot.clock.running == :white and snapshot.clock_alarm == nil
        game = Games.get(1, 1)
        assert game.start_fen == fen and game.start_chosen
        assert "repair.start_here" in log_kinds()

        # And followed from there; a restart leaves the choice alone.
        {:ok, [ply]} = Chess.replay(fen, ~w(e4))
        set_pieces("FAKE1", Position.from_fen(ply.fen))
        eventually(fn -> sans(board.id) == ~w(e4) end)
        white_presses("FAKE1", half)
        eventually(fn -> Boards.snapshot(board.id).clock.running == :black end)
        assert {_game, false} = Games.repair_start(%{game | plies: "[]"})
      end

      test "turned round as well: named on the board turned back, and put right it plays" do
        half = unquote(half)
        board = linked()
        set_pieces("FAKE1", Position.rotate(swapped()))
        eventually(fn -> wrong?(board) end)

        assert [:turned, {:swapped, {:b, :q}, _, {:b, :k}, _}] =
                 Boards.snapshot(board.id).wrong_start

        refute Boards.snapshot(board.id).flipped

        start_clock("FAKE1", half)
        eventually(fn -> "game.wrong_start" in log_kinds() end)
        stays(fn -> not_adopted?(board) end, 3_000)

        set_pieces("FAKE1", Position.rotate(@start))
        eventually(fn -> Boards.snapshot(board.id).flipped end)
        eventually(fn -> Boards.snapshot(board.id).status == :waiting_start end)
        assert Boards.snapshot(board.id).clock.running == :white

        [e4] = boards_after(~w(e4))
        set_pieces("FAKE1", Position.rotate(e4))
        eventually(fn -> sans(board.id) == ~w(e4) end)
        white_presses("FAKE1", half)
        eventually(fn -> Boards.snapshot(board.id).clock.running == :black end)
        assert Boards.snapshot(board.id).clock_alarm == nil
      end

      test "a board turned round with the pieces right plays as before" do
        half = unquote(half)
        board = linked()
        set_pieces("FAKE1", Position.rotate(@start))
        eventually(fn -> Boards.snapshot(board.id).flipped end)

        start_clock("FAKE1", half)
        eventually(fn -> Boards.snapshot(board.id).clock.running == :white end)
        [e4, e5] = boards_after(~w(e4 e5))
        set_pieces("FAKE1", Position.rotate(e4))
        eventually(fn -> sans(board.id) == ~w(e4) end)
        white_presses("FAKE1", half)
        eventually(fn -> Boards.snapshot(board.id).clock.running == :black end)
        set_pieces("FAKE1", Position.rotate(e5))
        eventually(fn -> sans(board.id) == ~w(e4 e5) end)
        assert Boards.snapshot(board.id).wrong_start == []
        refute "game.wrong_start" in log_kinds()
      end
    end
  end

  test "without a clock: the round begins, the board stays red, and put right it plays" do
    board = linked()
    set_pieces("FAKE1", put_elem(@start, sq("e2"), nil))
    eventually(fn -> wrong?(board) end)

    Tournaments.set_no_clock(Tournaments.default_id(), true)
    eventually(fn -> Boards.snapshot(board.id).started_without_clock != nil end)
    stays(fn -> not_adopted?(board) end, 1_500)
    assert [{:wrong, _, {:w, :p}, nil}] = Boards.snapshot(board.id).wrong_start
    # "Ready for round 1?" says so too, the game "live" without a clock or not.
    assert Enum.any?(Alnasl.Tables.checks(1), &match?(%{what: {:start_wrong, _, 1, 1}}, &1))

    set_pieces("FAKE1", @start)
    eventually(fn -> Boards.snapshot(board.id).status == :live end)
    play_on("FAKE1", board.id, ~w(e4 e5))
    assert sans(board.id) == ~w(e4 e5)
    assert Games.get(1, 1).start_fen == nil
  end

  test "a genuine game under way still begins from the board when the clock starts" do
    board = linked()
    position = List.last(boards_after(~w(e4 e5 Nf3 Nc6 Bb5 a6)))
    set_pieces("FAKE1", position)
    eventually(fn -> Boards.snapshot(board.id).raw == Position.to_text(position) end)
    set_clock("FAKE1", :white)
    eventually(fn -> "game.from_board" in log_kinds() end, 8_000)
    refute "game.wrong_start" in log_kinds()
  end

  describe "a game saved with a wrong start by an earlier version" do
    setup do
      game = Games.ensure(Tournaments.default_id(), 1, 1, %{})
      fen = Position.fen(swapped(), :w)
      game = game |> Ecto.Changeset.change(start_fen: fen) |> Repo.update!()
      %{game: game, fen: fen}
    end

    test "goes back to the starting position when its board links, and says so everywhere",
         %{fen: fen} do
      assert StartCheck.mistake?(@start, Position.from_fen(fen))
      board = linked()
      eventually(fn -> Games.get(1, 1).start_fen == nil end)
      assert "game.start_repaired" in log_kinds()
      assert Boards.snapshot(board.id).start_fen == Chess.start_fen()
      # The results site is told the normal start.
      Outbox.drain()
      assert FakeIngest.game(1, 1).start_fen == Chess.start_fen()
      # And the PGN file.
      refute File.read!(Games.pgn_path(Games.get(1, 1))) =~ "FEN"
    end

    test "is left alone when it has moves, is finished, or the arbiter chose it", %{game: game} do
      assert {_, false} = Games.repair_start(%{game | plies: ~s([{"san":"e4"}])})
      assert {_, false} = Games.repair_start(%{game | status: "finished"})
      assert {_, false} = Games.repair_start(%{game | start_chosen: true})
    end

    test "is left alone when the arbiter's log shows the arbiter set it", %{game: game, fen: fen} do
      Alnasl.Log.add(:info, "repair.set_fen", %{fen: fen, by: "arbiter"}, %{round: 1, board_no: 1})

      assert {_, false} = Games.repair_start(game)
    end

    test "a genuine position is left alone", %{game: game} do
      fen = Position.fen(List.last(boards_after(~w(e4 e5 Nf3))), :b)
      assert {_, false} = Games.repair_start(%{game | start_fen: fen})
    end
  end
end
