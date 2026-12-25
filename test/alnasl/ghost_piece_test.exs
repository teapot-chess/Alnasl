defmodule Alnasl.GhostPieceTest do
  @moduledoc """
  A piece the board reads and nobody put there (`Alnasl.Tracker`, "A piece
  that cannot be there"): the game goes on without it, the page says so, and
  what might be real is still the alarm.
  """

  use ExUnit.Case, async: true

  alias Alnasl.{Chess, Position, Tracker}

  @fixture Path.expand("../fixtures/ghost_pawn_g3.txt", __DIR__)
  @pawn {:w, :p}

  defp sq(name), do: Position.square_index(name)
  defp lift(board, square), do: put_elem(board, sq(square), nil)
  defp put(board, square, piece), do: put_elem(board, sq(square), piece)
  defp move(board, from, to), do: board |> put(to, elem(board, sq(from))) |> lift(from)

  # A placement as the board gives it, with a king in the air now and then,
  # which is no FEN.
  defp placed(text) do
    for char <- String.graphemes(String.replace(text, "/", "")), reduce: {} do
      board ->
        case Integer.parse(char) do
          {n, ""} ->
            Enum.reduce(1..n, board, fn _i, board ->
              Tuple.insert_at(board, tuple_size(board), nil)
            end)

          :error ->
            Tuple.insert_at(board, tuple_size(board), man(char))
        end
    end
  end

  defp man(char) do
    colour = if char == String.upcase(char), do: :w, else: :b

    {colour,
     Map.fetch!(
       %{"k" => :k, "q" => :q, "r" => :r, "b" => :b, "n" => :n, "p" => :p},
       String.downcase(char)
     )}
  end

  defp feed(tr, timed, tail \\ 20_000) do
    {tr, out, last} =
      Enum.reduce(timed, {tr, [], 0}, fn {t, what}, {tr, out, _last} ->
        {tr, out} = ticks(tr, t, out)

        {tr, events} =
          case what do
            :press -> Tracker.press(tr, t)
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

  # A game seen from the start, and the board after it, a second later.
  defp after_moves(sans, fen \\ Chess.start_fen()) do
    {:ok, plies} = Chess.replay(fen, sans)
    {tr, _} = Tracker.observe(Tracker.new(start_fen: fen), 0, Position.from_fen(fen))
    boards = Enum.map(plies, &Position.from_fen(&1.fen))
    timed = boards |> Enum.with_index(1) |> Enum.map(fn {b, i} -> {i * 5_000, b} end)
    {tr, _} = feed(tr, timed, 1_000)
    assert Tracker.sans(tr) == sans
    {tr, List.last(boards), length(sans) * 5_000 + 1_000}
  end

  defp alarms(out), do: for({_t, {:status, :out_of_sync, why}} <- out, do: why)
  defp phantoms(out), do: for({t, {:phantoms, list}} <- out, do: {t, list})
  defp flags(tr), do: tr.plies |> Enum.flat_map(& &1.flags) |> Enum.uniq()

  test "the game of the ghost on g3 is followed to the end" do
    timed =
      for line <- File.stream!(@fixture), not String.starts_with?(line, "#") do
        [t, placement] = String.split(line)
        {20_000 + String.to_integer(t), placed(placement)}
      end

    {tr, _b, _t} = after_moves(~w(e4 e5 Nf3 Nc6 Bc4 f5))
    # Up to the last move: the kings went to the centre after it.
    {timed, _kings} = Enum.split(timed, -4)
    {tr, out} = feed(tr, timed, 3_000)

    assert Tracker.sans(tr) ==
             ~w(e4 e5 Nf3 Nc6 Bc4 f5 d3 f4 Nc3 Nf6 Ng5 d5 exd5 h6 Nf7 Qe7 dxc6 Bg4 f3 Bh5 Nxh8
                O-O-O cxb7+ Kb8 Qe2 g5 Bd2 g4 O-O-O Bg7 Bxf4 e4 fxe4 Rxh8 Qe3 Qb4 Nb5 Qa4 Qc5)

    assert flags(tr) == []
    assert alarms(out) == []
    assert [{_t1, [%{square: g3, piece: @pawn}]}, {_t2, []}] = phantoms(out)
    assert g3 == sq("g3")
    assert Tracker.phantoms(tr) == []
  end

  test "a move made before anybody could be sure is a move, and the ghost a ghost" do
    {tr, b, t} = after_moves(~w(e4 e5 Nf3 Nc6 d3))
    ghost = put(b, "g3", @pawn)
    {tr, out} = feed(tr, [{t, ghost}, {t + 700, move(ghost, "g8", "f6")}])
    assert Tracker.sans(tr) == ~w(e4 e5 Nf3 Nc6 d3 Nf6)
    assert Tracker.phantoms(tr) == [%{square: sq("g3"), piece: @pawn}]
    assert alarms(out) == []
  end

  test "a ghost in the same breath as a move, before that was taken" do
    {tr, b, t} = after_moves(~w(e4 e5 Nf3 Nc6))
    moved = move(b, "d2", "d3")
    {tr, out} = feed(tr, [{t, moved}, {t + 40, put(moved, "g3", @pawn)}])
    assert Tracker.sans(tr) == ~w(e4 e5 Nf3 Nc6 d3)
    assert Tracker.phantoms(tr) == [%{square: sq("g3"), piece: @pawn}]
    assert alarms(out) == [] and flags(tr) == []
  end

  test "a ghost where the side to move could have gone: its own move says it was one" do
    # White to move, and a pawn appears on g3 with g2 still reading: a stuck
    # square reads exactly like it, and that is what it is taken for...
    {tr, b, t} = after_moves(~w(e4 e5 Nf3 Nc6))
    ghost = put(b, "g3", @pawn)
    {stuck, _} = feed(tr, [{t, ghost}], 5_000)
    assert Tracker.sans(stuck) == ~w(e4 e5 Nf3 Nc6 g3)
    assert Tracker.dead(stuck) == [sq("g2")]

    # ...until White moves, who would then have moved twice.
    ghost2 = move(ghost, "d2", "d3")
    {tr, out} = feed(tr, [{t, ghost}, {t + 9_000, ghost2}], 5_000)
    assert Tracker.sans(tr) == ~w(e4 e5 Nf3 Nc6 d3)
    assert Tracker.dead(tr) == []
    assert Tracker.phantoms(tr) == [%{square: sq("g3"), piece: @pawn}]
    assert alarms(out) == []

    # And g2 is read again: the pawn really goes, two squares, past it.
    b3 = move(ghost2, "g8", "f6")
    b4 = move(b3, "g2", "g4")
    {tr, _} = feed(tr, [{t + 20_000, b3}, {t + 30_000, b4}], 5_000)
    assert Tracker.sans(tr) == ~w(e4 e5 Nf3 Nc6 d3 Nf6 g4)
  end

  test "one move for either of two pieces is not guessed at, and the next move settles it" do
    # Both rooks can go to d1: which square is stuck, or none?
    fen = "4k3/8/8/8/8/8/4K3/R6R w - - 0 1"
    b = Position.from_fen(fen)
    {tr, _} = Tracker.observe(Tracker.new(start_fen: fen), 0, b)
    b = move(b, "e2", "e3")
    b2 = move(b, "e8", "e7")
    {tr, _} = feed(tr, [{1_000, b}, {6_000, b2}], 2_000)
    ghost = put(b2, "d1", {:w, :r})
    {tr, out} = feed(tr, [{10_000, ghost}], 10_000)
    assert Tracker.sans(tr) == ~w(Ke3 Ke7)
    assert alarms(out) == [{:extra, %{square: sq("d1"), piece: {:w, :r}}}]

    {tr, _} = feed(tr, [{25_000, move(ghost, "e3", "e4")}], 5_000)
    assert Tracker.sans(tr) == ~w(Ke3 Ke7 Ke4)
    assert Tracker.phantoms(tr) == [%{square: sq("d1"), piece: {:w, :r}}]
  end

  describe "with a ghost on g3" do
    setup do
      {tr, b, t} = after_moves(~w(e4 e5 Nf3 Nc6 d3))
      ghost = put(b, "g3", @pawn)
      b2 = move(ghost, "g8", "f6")
      {tr, _} = feed(tr, [{t, ghost}, {t + 5_000, b2}], 2_000)
      assert Tracker.phantoms(tr) != []
      %{tr: tr, b: b2, t: t + 10_000}
    end

    test "the pawn beside it held for a while is a pawn in a hand", %{tr: tr, b: b, t: t} do
      {tr, out} = feed(tr, [{t, lift(b, "g2")}, {t + 9_000, move(b, "g2", "g4")}], 3_000)
      assert List.last(Tracker.sans(tr)) == "g4"
      refute Enum.any?(out, &match?({_t, {:correction, _, _, _}}, &1))
      assert alarms(out) == [] and flags(tr) == []
      assert Tracker.phantoms(tr) != []
    end

    test "a pawn that really goes there: on the press, or with the answer", %{tr: tr, b: b, t: t} do
      gone = lift(b, "g2")
      {pressed, _} = feed(tr, [{t, gone}, {t + 1_000, :press}], 3_000)
      assert List.last(Tracker.sans(pressed)) == "g3"
      assert Tracker.phantoms(pressed) == []

      {answered, out} = feed(tr, [{t, gone}, {t + 6_000, move(gone, "d7", "d6")}], 10_000)
      assert Enum.take(Tracker.sans(answered), -2) == ~w(g3 d6)
      assert Tracker.phantoms(answered) == []
      assert alarms(out) == []
    end

    test "another piece going there is a move like any other", %{tr: tr, b: b, t: t} do
      b2 = move(b, "f3", "h4")
      b3 = move(b2, "f6", "g4")
      b4 = move(b3, "h4", "g6")
      b5 = move(b4, "g4", "h2")
      {tr, _} = feed(tr, [{t, b2}, {t + 5_000, b3}, {t + 10_000, b4}, {t + 15_000, b5}], 2_000)
      # Black's queen takes nothing there, whatever the board says.
      b6 = move(b5, "b1", "c3")
      b7 = move(b6, "d8", "h4")
      b8 = move(b7, "c1", "g5")
      b9 = move(b8, "h4", "g3")
      timed = [{t + 20_000, b6}, {t + 25_000, b7}, {t + 30_000, b8}, {t + 35_000, b9}]
      {tr, out} = feed(tr, timed, 3_000)
      assert Enum.take(Tracker.sans(tr), -4) == ~w(Nc3 Qh4 Bg5 Qg3)
      assert Tracker.phantoms(tr) == []
      assert alarms(out) == []
    end

    test "a piece that stood on it goes on, and the ghost is under it again", %{
      tr: tr,
      b: b,
      t: t
    } do
      b1 = move(b, "f3", "g1")
      b2 = move(b1, "f6", "h5")
      b3 = move(b2, "g1", "f3")
      b4 = move(b3, "h5", "g3")
      # hxg3 is not played: the knight takes the rook, and g3 reads a pawn.
      b5 = move(b4, "a2", "a3")
      b6 = b5 |> lift("h1") |> put("g3", @pawn)
      b7 = put(b6, "h1", {:b, :n})

      timed = [
        {t, b1},
        {t + 5_000, b2},
        {t + 10_000, b3},
        {t + 15_000, b4},
        {t + 20_000, b5},
        {t + 25_000, b6},
        {t + 26_000, b7}
      ]

      {tr, out} = feed(tr, timed, 3_000)
      assert Enum.take(Tracker.sans(tr), -6) == ~w(Ng1 Nh5 Nf3 Ng3 a3 Nxh1)
      assert Tracker.phantoms(tr) == [%{square: sq("g3"), piece: @pawn}]
      assert alarms(out) == [] and flags(tr) == []
    end

    test "it goes, and comes back: known at once, also when it could be real", %{} do
      {tr, b, t} = after_moves(~w(e4 d5 exd5 Qxd5 Nc3))
      # Seven pawns left: an eighth could be the one Black took.
      eighth = put(b, "g3", @pawn)
      {tr1, out} = feed(tr, [{t, eighth}], 20_000)
      assert Tracker.phantoms(tr1) == []
      assert alarms(out) == [{:extra, %{square: sq("g3"), piece: @pawn}}]

      known = %{tr | haunted: [%{square: sq("g3"), piece: @pawn}]}
      {tr2, out} = feed(known, [{t, eighth}], 1_000)
      assert Tracker.phantoms(tr2) == [%{square: sq("g3"), piece: @pawn}]
      assert alarms(out) == []
    end

    test "it survives the arbiter's hand, and a stored game", %{tr: tr, b: b, t: t} do
      {:ok, {back, _}} = Tracker.rebase(tr, t, tr.start_fen, tr.plies)
      assert Tracker.phantoms(back) == Tracker.phantoms(tr)
      assert back.status == :live

      # Started again in the middle of it, with White to move: the first
      # move says what it is.
      restored = Tracker.restore(%{}, tr.plies)
      {restored, out} = feed(restored, [{t, b}, {t + 5_000, move(b, "a2", "a3")}], 5_000)
      assert Tracker.sans(restored) == Tracker.sans(tr) ++ ["a3"]
      assert Tracker.phantoms(restored) == Tracker.phantoms(tr)
      assert alarms(out) == []

      # The pawn typed in where the ghost is: there it is, then.
      {:ok, {typed, _}} = Tracker.append(tr, t, ["g3"])
      refute Enum.any?(Tracker.phantoms(typed), &(&1.square == sq("g3")))
    end
  end

  test "a queen put down before the pawn is taken off is a promotion" do
    fen = "8/P6k/8/8/8/8/8/K7 w - - 0 1"
    b = Position.from_fen(fen)
    {tr, _} = Tracker.observe(Tracker.new(start_fen: fen), 0, b)
    queen = put(b, "a8", {:w, :q})
    {tr, _} = feed(tr, [{1_000, queen}, {2_500, lift(queen, "a7")}], 6_000)
    assert Tracker.sans(tr) == ["a8=Q"]
    assert Tracker.phantoms(tr) == []
  end

  test "switched off, it is the alarm it was" do
    {:ok, plies} = Chess.replay(Chess.start_fen(), ~w(e4 e5 Nf3 Nc6 d3))
    b = Position.from_fen(List.last(plies).fen)
    tr = Tracker.restore(%{phantoms: false}, plies)
    {tr, out} = feed(tr, [{0, b}, {1_000, put(b, "g3", @pawn)}])
    assert Tracker.phantoms(tr) == []
    assert [_alarm] = alarms(out)
  end
end
