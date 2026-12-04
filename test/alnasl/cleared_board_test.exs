defmodule Alnasl.ClearedBoardTest do
  @moduledoc """
  The end of a game, and the pieces being put away.

  Table 2, 2026-12-04: 46. Kf2 Kh5, both pressed for. A minute and a half
  later the white king went f2-e1-d2-d4, the pawns back to their starting
  squares and the black king to e5 (0-1, by the kings). The king on e1
  stood a quarter of a second and became 47. Ke1; on d2 the box rewrote
  46. Kf2 - pressed for by both players - as "Ke1, Kh5, Kd2".

  The rules since: a move the clock was pressed for is never rewritten by
  what the pieces do later; one move nobody pressed for, by the side whose
  clock runs, counts once it has stood; what that side does after it is
  clearing up; mate and stalemate end the game.

  The recording is `test/fixtures/clock/cleared-1204-table2.jsonl`: the
  board and the clock from 21:09:40 to 21:12:20, nothing else.
  """

  use ExUnit.Case, async: true

  alias Alnasl.{Chess, Position, Recorder, Tracker}

  # The game before 44. Ne2, where the recording starts.
  @before ~w(e4 c5 Nf3 Nc6 Bc4 e6 Nc3 a6 d3 b5 Bb3 Qc7 Be3 Nf6 h3 Be7 a4 b4 Ne2
             Bb7 Bf4 d6 O-O O-O Qd2 Rad8 Rfe1 Qb6 Rad1 Na5 Nc1 Bc6 Na2 Nxb3 cxb3
             e5 Be3 Nd7 Qc2 Qb7 Bg5 Bxg5 Nxg5 h6 Nf3 f5 Qe2 Nf6 exf5 Bxf3 gxf3 Nh5
             Qe4 Qf7 Nc1 Qxf5 Qxf5 Rxf5 Re3 Rdf8 Kg2 Nf4+ Kh2 Rh5 Rh1 Rxh3+ Kg1
             Rxh1+ Kxh1 Nd5 Re4 Rxf3 Kg2 Rf4 f3 Rxe4 dxe4 Nf4+ Kf2 g5 Kg3 h5 a5 Kg7
             Kf2 h4)

  defp board(fen), do: Position.from_fen(fen)
  defp sq(name), do: Position.square_index(name)
  defp lift(board, square), do: put_elem(board, sq(square), nil)
  defp put(board, square, piece), do: put_elem(board, sq(square), piece)
  defp move(board, from, to), do: board |> put(to, elem(board, sq(from))) |> lift(from)

  defp feed(tr, timed, tail) do
    {tr, out, last} =
      Enum.reduce(timed, {tr, [], 0}, fn {t, what}, {tr, out, _last} ->
        {tr, out} = ticks(tr, t, out)

        {tr, events} =
          case what do
            {:presses, n} -> tr |> Tracker.presses(n, t) |> Tracker.press(t)
            board -> Tracker.observe(tr, t, board)
          end

        {tr, out ++ Enum.map(events, &{t, &1}), t}
      end)

    ticks(tr, last + tail, out)
  end

  defp ticks(tr, until, out) do
    case Tracker.deadline(tr) do
      due when is_integer(due) and due < until ->
        {tr, events} = Tracker.tick(tr, due)
        ticks(tr, until, out ++ Enum.map(events, &{due, &1}))

      _none ->
        {tr, out}
    end
  end

  # From `fen`, each of `sans` played and pressed for, five seconds apart.
  # The board, the presses and the time after the last.
  defp pressed(fen, sans) do
    {:ok, plies} = Chess.replay(fen, sans)
    {tr, _} = Tracker.observe(Tracker.new(start_fen: fen), 0, board(fen))
    tr = Tracker.presses(tr, 0, 0)

    timed =
      plies
      |> Enum.with_index(1)
      |> Enum.flat_map(fn {ply, i} ->
        [{i * 5_000, board(ply.fen)}, {i * 5_000 + 1_500, {:presses, i}}]
      end)

    {tr, _} = feed(tr, timed, 1_000)
    assert Tracker.sans(tr) == sans
    assert Tracker.vouched(tr) == length(sans)
    {tr, board(List.last(plies).fen), length(sans) * 5_000 + 2_000}
  end

  defp corrections(out), do: for({_t, {:correction, keep, _, why}} <- out, do: {keep, why})
  defp suggestions(out), do: for({_t, {:result_suggestion, r, why}} <- out, do: {r, why})

  describe "the recording" do
    # Every change of side on the clock one press, as `Alnasl.Session`
    # tells the tracker.
    defp play(path \\ "test/fixtures/clock/cleared-1204-table2.jsonl", before \\ @before) do
      {:ok, capture} = Recorder.read(path)
      tr = Tracker.restore([], before)

      {tr, _running, _presses, out} =
        Enum.reduce(capture.events, {tr, nil, length(before), []}, fn
          {t, event}, {tr, running, presses, out} ->
            {tr, out} = ticks(tr, t, out)

            case event do
              {:position, board} ->
                {tr, events} = Tracker.observe(tr, t, board)
                {tr, running, presses, out ++ Enum.map(events, &{t, &1})}

              {:clock, %{running: now}} when running != nil and now != running and now != :none ->
                presses = presses + 1
                {tr, events} = tr |> Tracker.presses(presses, t) |> Tracker.press(t)
                {tr, now, presses, out ++ Enum.map(events, &{t, &1})}

              {:clock, %{running: now}} ->
                {tr, now, presses, out}
            end
        end)

      ticks(tr, 10_000_000, out)
    end

    test "46. Kf2 Kh5 stand; the king put away is not a move, and nothing is rewritten" do
      {tr, out} = play()

      assert Enum.drop(Tracker.sans(tr), length(@before)) == ~w(Ne2 Nxe2 Kxe2 Kg6 Kf2 Kh5)
      refute Enum.any?(corrections(out), fn {_keep, why} -> why == :misread end)

      # 47. Ke1 stood for a quarter of a second, and was the first piece
      # put away: taken off again, back to 92 plies, nothing in its place.
      assert corrections(out) == [{92, :cleared}]
      assert {"0-1", :gesture} in suggestions(out)
      assert Enum.all?(tr.plies, &(:rewritten not in &1.flags))
    end
  end

  describe "the game gone over after it ended" do
    # Table 4, 2026-12-04, from 21:26:00: 24... Nxf4 and 25. Nxf4, both
    # pressed for; from 21:27:41 the knights went back and the players
    # looked at 24... Nxf4 25. Qe1 Ne6 26. Qd2 and more, Black's clock
    # running all the while. The box took both pressed moves back and
    # added four nobody pressed for, then raised some twenty-five alarms.
    @table4 ~w(e4 e5 Nf3 Nf6 Nxe5 d6 Nf3 Nxe4 Nc3 Nf6 d4 d5 Bg5 Be7 Bd3 Bg4 h3
               Bh5 g4 Bg6 Ne5 Bxd3 Qxd3 c6 O-O-O O-O Kb1 Ne4 Bxe7 Nxc3+ Qxc3 Qxe7
               Rde1 Qd6 Re3 Na6 Rhe1 Nc7 Qd2 Rfe8 f4 f6 Nd3 Rxe3 Rxe3 Ne6 c3)

    test "24... Nxf4 25. Nxf4 stand; nothing looked at afterwards is added, and it is said once" do
      {tr, out} = play("test/fixtures/clock/analysis-1204-table4.jsonl", @table4)

      assert Enum.drop(Tracker.sans(tr), length(@table4)) == ~w(Nxf4 Nxf4)
      assert corrections(out) == []
      assert {tr.status, tr.detail} == {:settling, :analysis}

      {entered, _} = Enum.find(out, &match?({_t, {:status, :settling, :analysis}}, &1))
      refute Enum.any?(out, &match?({t, {:status, :out_of_sync, _}} when t > entered, &1))
    end
  end

  describe "a move the clock was pressed for" do
    test "is not rewritten by the side that moved it putting the pieces away" do
      fen = "8/8/6k1/8/8/8/4K3/8 w - - 0 1"
      {tr, b, t} = pressed(fen, ~w(Kf2 Kh5))
      ke1 = move(b, "f2", "e1")
      kd2 = move(ke1, "e1", "d2")

      # White's clock runs; the king goes to e1, stands long enough to be
      # a move, and goes on to d2 at once.
      {tr, out} = feed(tr, [{t, ke1}, {t + 1_400, kd2}], 20_000)

      assert Tracker.sans(tr) == ~w(Kf2 Kh5)
      assert {2, :cleared} in corrections(out)
      refute Enum.any?(corrections(out), fn {keep, _why} -> keep < 2 end)
    end

    test "is not changed into another by the board later, without a press" do
      # Black's Kh5 was pressed for; the king going on to h6 ten seconds
      # later is not a different move instead of it (`revision/1`): that
      # needs a press.
      fen = "8/8/6k1/8/8/8/4K3/8 w - - 0 1"
      {tr, b, t} = pressed(fen, ~w(Kf2 Kh5))
      {tr, out} = feed(tr, [{t + 9_000, move(b, "h5", "h6")}], 20_000)

      assert Tracker.sans(tr) == ~w(Kf2 Kh5)
      assert corrections(out) == []
    end

    test "is straightened onto the square next to it within seconds" do
      # Set down between h5 and h6, read on h5, pressed for, and pushed
      # home at once: the move was Kh6 all along.
      fen = "8/8/6k1/8/8/8/4K3/8 w - - 0 1"
      {tr, b, t} = pressed(fen, ~w(Kf2 Kh5))
      {tr, _out} = feed(tr, [{t, move(b, "h5", "h6")}], 20_000)

      assert Tracker.sans(tr) == ~w(Kf2 Kh6)
    end

    test "can still be taken back, with the clock pressed back for it" do
      {tr, _b, t} = pressed(Chess.start_fen(), ~w(e4 e5 Nf3))
      {:ok, plies} = Chess.replay(Chess.start_fen(), ~w(e4 e5))

      # The knight back on g1, and three seconds later White's clock is
      # running again.
      {tr, out} =
        feed(tr, [{t, board(List.last(plies).fen)}, {t + 3_000, {:presses, 4}}], 10_000)

      assert Tracker.sans(tr) == ~w(e4 e5)
      assert {2, :takeback} in corrections(out)
      assert tr.status == :live
    end

    test "is not taken back by the board alone: the game is being gone over" do
      {tr, _b, t} = pressed(Chess.start_fen(), ~w(e4 e5 Nf3))
      {:ok, plies} = Chess.replay(Chess.start_fen(), ~w(e4 e5))
      after_e5 = board(List.last(plies).fen)

      # Back to before Nf3, nobody presses, and Nc3 is looked at instead.
      {tr, out} = feed(tr, [{t, after_e5}, {t + 4_000, move(after_e5, "b1", "c3")}], 10_000)

      assert Tracker.sans(tr) == ~w(e4 e5 Nf3)
      assert corrections(out) == []
      assert {tr.status, tr.detail} == {:settling, :analysis}
      refute Enum.any?(out, &match?({_t, {:status, :out_of_sync, _}}, &1))
    end

    test "two of them are not taken back by the board alone either" do
      {tr, _b, t} = pressed(Chess.start_fen(), ~w(e4 e5 Nf3 Nc6))
      {:ok, plies} = Chess.replay(Chess.start_fen(), ~w(e4 e5))
      {tr, out} = feed(tr, [{t, board(List.last(plies).fen)}], 10_000)

      assert Tracker.sans(tr) == ~w(e4 e5 Nf3 Nc6)
      assert corrections(out) == []
      assert {tr.status, tr.detail} == {:settling, :analysis}
    end

    test "after the game was gone over, the game goes on with a move pressed for" do
      {tr, b, t} = pressed(Chess.start_fen(), ~w(e4 e5 Nf3))
      {:ok, plies} = Chess.replay(Chess.start_fen(), ~w(e4 e5))

      {tr, _out} =
        feed(
          tr,
          [
            {t, board(List.last(plies).fen)},
            {t + 4_000, b},
            {t + 6_000, move(b, "b8", "c6")},
            {t + 7_000, {:presses, 4}}
          ],
          5_000
        )

      assert Tracker.sans(tr) == ~w(e4 e5 Nf3 Nc6)
      assert tr.status == :live
    end

    test "can still be taken back, or changed, by the arbiter" do
      {tr, _b, t} = pressed(Chess.start_fen(), ~w(e4 e5 Nf3))

      {tr, _} = Tracker.undo(tr, t, 2)
      assert Tracker.sans(tr) == ~w(e4)

      {:ok, {tr, _}, 0} = Tracker.edit(tr, t + 100, 1, "d4")
      assert Tracker.sans(tr) == ~w(d4)
    end
  end

  describe "one move nobody pressed for" do
    test "a mate counts, and ends the game: the pieces put away after it add nothing" do
      fen = "6k1/5ppp/8/8/8/8/5PPP/3R2K1 w - - 0 1"
      start = board(fen)
      {tr, _} = Tracker.observe(Tracker.new(start_fen: fen), 0, start)
      {tr, _} = feed(Tracker.presses(tr, 0, 0), [{100, {:presses, 1}}], 100)
      mate = move(start, "d1", "d8")

      {tr, out} =
        feed(
          tr,
          [
            {1_000, mate},
            # Never pressed. Handshake; the rook goes back, the pawns go
            # home, the kings to the centre.
            {9_000, move(mate, "d8", "d1")},
            {10_000, mate |> move("d8", "d1") |> move("f7", "f5")},
            {11_000, mate |> move("d8", "d1") |> move("f7", "f5") |> move("g8", "g7")}
          ],
          20_000
        )

      assert Tracker.sans(tr) == ["Rd8#"]
      assert {"1-0", :checkmate} in suggestions(out)
      assert corrections(out) == []
      assert tr.status == :settling and tr.detail == :clearing
    end

    test "a stalemate counts, and ends the game: the queen moved on afterwards is not another move" do
      fen = "k7/8/2Q5/8/8/8/8/7K w - - 0 1"
      start = board(fen)
      {tr, _} = Tracker.observe(Tracker.new(start_fen: fen), 0, start)
      {tr, _} = feed(Tracker.presses(tr, 0, 0), [{100, {:presses, 1}}], 100)
      qc7 = move(start, "c6", "c7")

      # Qc7 stalemates. Without the rule, the queen moved on to c8 reads
      # as Qc8+ in place of Qc7: one legal move from before it.
      {tr, out} = feed(tr, [{1_000, qc7}, {8_000, move(qc7, "c7", "c8")}], 20_000)

      assert Tracker.sans(tr) == ["Qc7"]
      assert {"1/2-1/2", :stalemate} in suggestions(out)
      assert corrections(out) == []
    end

    test "a move that stood, then a resignation and the pieces put away: the move counts, nothing after it" do
      fen = Chess.start_fen()
      {tr, b, t} = pressed(fen, ~w(e4 e5 Nf3 Nc6))
      bc4 = move(b, "f1", "c4")

      {tr, out} =
        feed(
          tr,
          [
            # 3. Bc4, not pressed for. It stands; Black resigns; White
            # puts its pieces back: the bishop home, the knight home.
            {t, bc4},
            {t + 10_000, bc4 |> move("c4", "f1") |> move("f3", "g1")},
            {t + 11_000, bc4 |> move("c4", "f1") |> move("f3", "g1") |> move("e4", "e2")}
          ],
          30_000
        )

      assert Tracker.sans(tr) == ~w(e4 e5 Nf3 Nc6 Bc4)
      assert corrections(out) == []
      assert tr.status == :settling and tr.detail == :clearing
    end

    test "a move that stood, then a draw agreed by the kings: the move counts, and the gesture is read" do
      fen = "8/8/4k3/8/8/4K3/8/8 w - - 0 1"
      {tr, b, t} = pressed(fen, ~w(Kf3 Kf6))
      ke4 = move(b, "f3", "e4")
      gesture = ke4 |> move("f6", "d4")

      {tr, out} = feed(tr, [{t, ke4}, {t + 10_000, gesture}], 20_000)

      assert List.last(Tracker.sans(tr)) == "Ke4"
      assert length(Tracker.sans(tr)) == 3
      assert {"1/2-1/2", :gesture} in suggestions(out)
      assert corrections(out) == []
    end

    test "that did not stand, and more moves by the same side after it: taken off, nothing added" do
      fen = Chess.start_fen()
      {tr, b, t} = pressed(fen, ~w(e4 e5 Nf3 Nc6))
      bc4 = move(b, "f1", "c4")

      {tr, out} =
        feed(
          tr,
          [
            {t, bc4},
            {t + 1_200, bc4 |> move("c4", "f1") |> move("f3", "g1")},
            {t + 2_000, bc4 |> move("c4", "f1") |> move("f3", "g1") |> move("e4", "e2")}
          ],
          30_000
        )

      # (The knight home with the bishop is, for a moment, Ng1 in place of
      # Bc4: the mover's to change. The pawn after it is not.)
      assert Tracker.sans(tr) == ~w(e4 e5 Nf3 Nc6)
      assert List.last(corrections(out)) == {4, :cleared}
      assert Enum.all?(corrections(out), fn {keep, _why} -> keep == 4 end)
    end

    test "is still the mover's to change while the clock runs: another move in its place" do
      fen = Chess.start_fen()
      {tr, b, t} = pressed(fen, ~w(e4 e5 Nf3 Nc6))
      bc4 = move(b, "f1", "c4")
      bb5 = move(b, "f1", "b5")

      {tr, out} = feed(tr, [{t, bc4}, {t + 1_200, bb5}, {t + 4_000, {:presses, 5}}], 5_000)

      assert Tracker.sans(tr) == ~w(e4 e5 Nf3 Nc6 Bb5)
      refute Enum.any?(corrections(out), fn {_keep, why} -> why == :cleared end)
    end

    test "and the game goes on as ever when the other side answers" do
      fen = Chess.start_fen()
      {tr, b, t} = pressed(fen, ~w(e4 e5 Nf3 Nc6))
      bc4 = move(b, "f1", "c4")
      nf6 = move(bc4, "g8", "f6")

      # The press for Bc4 forgotten; Black answers at once.
      {tr, out} = feed(tr, [{t, bc4}, {t + 1_000, nf6}, {t + 3_000, {:presses, 5}}], 5_000)

      assert Tracker.sans(tr) == ~w(e4 e5 Nf3 Nc6 Bc4 Nf6)
      assert corrections(out) == []
    end
  end
end
