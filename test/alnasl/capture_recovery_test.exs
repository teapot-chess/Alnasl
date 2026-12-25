defmodule Alnasl.CaptureRecoveryTest do
  @moduledoc """
  A game read back from the box's own capture files
  (`Alnasl.BoardHistory.Capture`): from the last starting position, taken
  only when it ends on the board as it stands, and trusted over a stored
  row begun at the wrong moment (2026-11-23, tournament 311).
  """

  use Alnasl.DataCase, async: false

  alias Alnasl.{Chess, Position}
  alias Alnasl.BoardHistory.Capture
  alias Alnasl.CaptureFixtures

  setup do
    root = CaptureFixtures.temp_root()
    on_exit(fn -> File.rm_rf!(root) end)
    {:ok, root: root}
  end

  test "the game since the last starting position, all of it", %{root: root} do
    sans = CaptureFixtures.game(86)
    # Yesterday's game first, then the pieces set up again and today's.
    CaptureFixtures.write(root, 5, CaptureFixtures.game(12),
      file: "20261122-180000.jsonl",
      t0: 1_795_000_000_000
    )

    CaptureFixtures.write(root, 5, sans, file: "20261123-140000.jsonl", t0: 1_795_100_000_000)

    assert {:ok, ^sans} =
             Capture.recover(5, root: root, target: CaptureFixtures.board_after(sans))
  end

  test "a game spread over several files is read across them", %{root: root} do
    sans = CaptureFixtures.game(40)
    {first, second} = CaptureFixtures.lines(sans) |> Enum.split(25)
    CaptureFixtures.write_lines(root, 6, first, "20261123-140000.jsonl")
    CaptureFixtures.write_lines(root, 6, second, "20261123-150000.jsonl")

    assert {:ok, ^sans} =
             Capture.recover(6, root: root, target: CaptureFixtures.board_after(sans))
  end

  test "nothing when the replay does not reach the board as it stands", %{root: root} do
    sans = CaptureFixtures.game(30)
    CaptureFixtures.write(root, 7, sans)

    # One move more than the files have is the half second the recorder
    # still buffers: the board as it stands is the last reading, so it reaches.
    one_more = CaptureFixtures.game(31)

    assert {:ok, ^one_more} =
             Capture.recover(7, root: root, target: CaptureFixtures.board_after(one_more))

    # A piece too many, set down by a hand: no legal game ends there.
    final = CaptureFixtures.board_after(sans)
    empty = Enum.find(0..63, &(elem(final, &1) == nil))
    knocked = put_elem(final, empty, {:w, :q})
    assert {:error, :does_not_reach} = Capture.recover(7, root: root, target: knocked)
  end

  # A bridge sends again, after a restart, what it does not know was taken:
  # the recording has the game, and then part of it once more.
  test "readings recorded twice are not moves", %{root: root} do
    sans = ~w(e4 e5 Nf3 Nc6 Bb5 a6 Ba4 Nf6 O-O Be7)
    first = CaptureFixtures.lines(sans, t0: 1_795_000_000_000)
    [cfg | _] = first
    end_t = List.last(first)["t"]
    board = CaptureFixtures.board_after(Enum.take(sans, 9))
    text = Position.to_text(board)

    again =
      first
      |> Enum.drop(div(length(first), 3))
      |> Enum.with_index(2)
      |> Enum.map(fn {line, i} -> %{line | "t" => end_t + 1_000 + i * 40} end)

    {before, [there | _]} = Enum.split_while(again, &(&1["b"] != text))
    lines = first ++ [%{cfg | "t" => end_t + 1_000}] ++ before ++ [there]
    CaptureFixtures.write_lines(root, 11, lines, "20261123-140000.jsonl")

    assert {:error, :goes_back} = Capture.recover(11, root: root, target: board)
  end

  test "a reading missed on the way does not cost the game", %{root: root} do
    sans = CaptureFixtures.game(40)
    missed = Position.to_text(CaptureFixtures.board_after(Enum.take(sans, 30)))
    lines = Enum.reject(CaptureFixtures.lines(sans), &(&1["b"] == missed))
    CaptureFixtures.write_lines(root, 13, lines, "20261123-140000.jsonl")
    target = CaptureFixtures.board_after(sans)

    assert {:ok, ^sans} = Capture.recover(13, root: root, target: target)
  end

  test "nothing without captures, or without a starting position in them", %{root: root} do
    assert {:error, :no_capture} = Capture.recover(8, root: root, target: Position.start())

    sans = CaptureFixtures.game(10)

    lines =
      sans
      |> CaptureFixtures.lines()
      |> Enum.reject(&(&1["b"] == Position.to_text(Position.start())))

    CaptureFixtures.write_lines(root, 9, lines, "20261123-140000.jsonl")

    assert {:error, :no_start} =
             Capture.recover(9, root: root, target: CaptureFixtures.board_after(sans))
  end

  describe "the stored plies of a recovered line" do
    test "a row begun at ply 23 with one move: the line wins, that move keeps its time" do
      sans = CaptureFixtures.game(86)
      {:ok, played} = Chess.replay(Chess.start_fen(), sans)
      stale_start = Enum.at(played, 22).fen

      stored = [
        %{"san" => Enum.at(sans, 23), "flags" => [], "at" => 123, "clock" => %{"white_ms" => 1}}
      ]

      plies = Capture.plies(sans, stale_start, stored)
      assert length(plies) == 86
      assert Enum.map(plies, & &1["san"]) == sans
      assert Enum.at(plies, 23) == hd(stored)

      others = List.delete_at(plies, 23)

      assert Enum.all?(
               others,
               &(&1["flags"] == ["capture"] and &1["at"] == nil and &1["clock"] == nil)
             )
    end

    test "stored moves from the standard start are its head and keep their times" do
      sans = CaptureFixtures.game(20)

      stored =
        for san <- Enum.take(sans, 5),
            do: %{"san" => san, "flags" => [], "at" => 9, "clock" => nil}

      plies = Capture.plies(sans, nil, stored)
      assert Enum.take(plies, 5) == stored
      assert Enum.all?(Enum.drop(plies, 5), &(&1["flags"] == ["capture"]))
    end

    test "stored moves that are not in the line keep nothing" do
      sans = CaptureFixtures.game(20)
      stored = [%{"san" => "h4", "flags" => [], "at" => 9, "clock" => nil}]
      assert Enum.all?(Capture.plies(sans, nil, stored), &(&1["flags"] == ["capture"]))
    end
  end
end
