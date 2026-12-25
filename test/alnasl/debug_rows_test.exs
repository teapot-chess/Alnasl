defmodule Alnasl.DebugRowsTest do
  @moduledoc """
  The rows of the Debug page, made of bytes real boards sent: the recordings
  of 2026-10-12 and after, and the damage that was on them.
  """

  use ExUnit.Case, async: true

  alias Alnasl.{DebugReplay, DebugRows, Position}
  alias Arkab.Dgt.{Bus, Protocol}

  @captures "test/fixtures/captures"

  defp replay(name, opts \\ []) do
    {:ok, read} = DebugReplay.read(Path.join(@captures, name), [tracker: []] ++ opts)
    read
  end

  defp moves(rows) do
    for row <- rows,
        %{kind: "moves", data: %{moves: moves}} <- row.makes,
        move <- moves,
        do: move.san
  end

  defp kinds(row), do: Enum.map(row.says, &elem(&1, 0))

  # Feeds a list of events, a millisecond apart, and gives back the rows as
  # they were left.
  defp feed(state, events) do
    {state, rows} =
      events
      |> Enum.with_index(1_000)
      |> Enum.reduce({state, %{}}, fn {event, t}, {state, rows} ->
        {state, new} = DebugRows.feed(state, t, event)
        {state, Enum.reduce(new, rows, &Map.put(&2, &1.id, &1))}
      end)

    {state, rows |> Map.values() |> Enum.sort_by(& &1.id)}
  end

  defp heard(event), do: {:heard, false, event}
  defp start, do: Position.to_text(Position.start())
  defp field(square, piece), do: <<0x8E, 0, 5, square, Protocol.code(piece)>>
  defp without(board, square), do: put_elem(board, square, nil)

  describe "a board on its own port, 06310" do
    test "the pawn read on d3: every move beside the reading it came from" do
      %{rows: rows, stats: stats, driver: "dgt_serial"} = replay("real-06310-misread-pawn.jsonl")

      # What the dry run makes of it too, before the correction.
      assert moves(rows) == ~w(e4 Nc6 Nc3 Nf6 d3 e5)

      d3 = Enum.find(rows, &(moves([&1]) == ["d3"]))
      assert d3.says == [{"position", %{changes: [{43, nil, {:w, :p}}]}}]
      assert d3.bytes == <<0x8E, 0x00, 0x05, 0x2B, 0x01>>
      assert [%{after: 250, level: :ok}] = d3.makes

      # dxe5 is what gives it away: the correction is on that line, and the
      # position Alnasl has is the board's again.
      e5 = Enum.find(rows, &Enum.any?(&1.makes, fn m -> m.kind == "correction" end))
      assert [%{data: %{reason: :misread, moves: ["d4", "e5", "dxe5"]}, level: :warn}] = e5.makes
      assert DebugRows.differ(e5) == []

      # A good line: nothing lost on it, and nothing said to be.
      assert %{skipped: 0, damaged: 0, missed: 0} = stats
    end

    test "every byte that came in is in a message or counted as skipped" do
      for name <- ["real-06310-misread-pawn.jsonl", "real-06310-knight-moves.jsonl"] do
        path = Path.join(@captures, name)

        rx =
          for line <- File.stream!(path),
              %{"k" => "rx", "h" => hex} <- [Jason.decode!(line)],
              into: <<>>,
              do: Base.decode16!(hex, case: :lower)

        {messages, rest} = Protocol.parse(rx)
        %{stats: stats} = replay(name)
        assert stats.bytes == byte_size(rx)
        assert stats.messages == length(messages)
        in_messages = Enum.sum_by(messages, &size/1)
        assert stats.skipped + in_messages + byte_size(rest) == byte_size(rx)
      end
    end

    test "a move out of turn and an impossible one are problems, by name" do
      %{rows: rows} = replay("real-06310-out-of-turn.jsonl")

      alarms =
        for row <- rows,
            %{level: :alarm, kind: "status", data: %{detail: {what, _}}} <- row.makes,
            do: what

      assert :out_of_turn in alarms
      assert :illegal in alarms

      assert Enum.all?(
               rows,
               &(:problems in &1.cats or Enum.all?(&1.makes, fn m -> m.level != :alarm end))
             )
    end

    test "the questions are left out unless asked for, and nothing else changes" do
      without = replay("real-06310-misread-pawn.jsonl")
      with = replay("real-06310-misread-pawn.jsonl", questions?: true)
      assert with.total > without.total
      refute Enum.any?(without.rows, &(&1.cats == [:questions]))
      assert moves(with.rows) == moves(without.rows)
      assert with.stats == without.stats
    end
  end

  describe "boards on a loop" do
    test "an answer the next question cut short, and its tail, are told apart from a good one" do
      %{rows: rows} = replay("real-loop-02-version-board-clock.jsonl", questions?: true)
      cut = Enum.find(rows, &(kinds(&1) == ["cut"]))
      # 12799's memory: 1319 bytes promised, 569 there when 06310 was asked.
      assert [{"cut", %{got: 569, size: 1319}}] = cut.says
      assert :problems in cut.cats
      assert Enum.any?(rows, &match?([{"skipped", %{count: 593}}], &1.says))
      assert Enum.any?(rows, &match?([{"asked", %{what: [version: 6310]}}], &1.says))
      assert Enum.any?(rows, &match?([{"memory", %{count: 139}}], &1.says))
    end

    test "two boards talking at once are damage, not news" do
      %{stats: stats, rows: rows} = replay("real-loop-04-leave-single-reenter.jsonl")
      assert stats.damaged > 0
      assert Enum.any?(rows, &(kinds(&1) == ["damaged"]))
    end

    test "a wrong checksum: the answer is shown, not believed, and the board stays as it was" do
      state = DebugRows.new(driver: "dgt_bus", address: 6310, board: start())
      good = Bus.answer(:changes, 6310, Bus.field_event(52, nil))
      <<body::binary-size(7), sum>> = good
      bad = body <> <<Bitwise.bxor(sum, 1)>>

      {state, rows} =
        feed(state, [
          heard({:raw, :tx, Bus.command(:changes, 6310)}),
          heard({:raw, :rx, bad}),
          heard({:poll, :missed})
        ])

      assert [["asked"], ["damaged"], ["missed"]] = Enum.map(rows, &kinds/1)
      assert DebugRows.now(state).board == start()
      assert state.stats.damaged == 1
      assert {<<_>>, :wrong_checksum} = rows |> Enum.at(1) |> DebugRows.explain() |> List.last()

      {state, [row]} = feed(state, [heard({:raw, :rx, good})])
      assert row.says == [{"position", %{changes: [{52, {:w, :p}, nil}]}}]
      assert DebugRows.now(state).board != start()

      assert [
               {<<0x85>>, {:message, :changes}},
               {<<0, 8>>, {:size, 8}},
               {<<49, 38>>, {:address, 6310}},
               {<<0x40>>, {:piece, nil}},
               {<<52>>, {:square, 52}},
               {<<_>>, :checksum}
             ] = DebugRows.explain(row)
    end

    test "another board's answer is shown as that, and touches nothing" do
      state = DebugRows.new(driver: "dgt_bus", address: 6310, board: start())
      other = Bus.answer(:changes, 12_799, Bus.field_event(52, nil))
      {state, [row]} = feed(state, [heard({:raw, :rx, other})])
      assert row.says == [{"other_board", %{address: 12_799}}]
      assert DebugRows.now(state).board == start()
    end
  end

  describe "what the driver says after the bytes" do
    test "is not said twice, also when two squares come in one read" do
      state = DebugRows.new(driver: "dgt_serial", board: start())
      lifted = without(Position.start(), 52)
      moved = put_elem(lifted, 36, {:w, :p})

      {state, rows} =
        feed(state, [
          heard({:raw, :rx, field(52, nil) <> field(36, {:w, :p})}),
          heard({:position, lifted}),
          heard({:position, moved})
        ])

      assert [[{"position", _}], [{"position", _}]] = Enum.map(rows, & &1.says)
      assert DebugRows.now(state).board == Position.to_text(moved)
      # Each line has the board as it stood after it, not after both.
      assert Enum.map(rows, & &1.board) == [Position.to_text(lifted), Position.to_text(moved)]
    end

    test "is said when it is something else than the bytes say" do
      state = DebugRows.new(driver: "dgt_serial", board: start())
      {_state, [row]} = feed(state, [heard({:position, without(Position.start(), 52)})])
      assert %{bytes: nil, says: [{"position", _}]} = row
    end

    test "is all there is for a board without a wire" do
      state = DebugRows.new(driver: "simulator", board: start())

      {_state, rows} =
        feed(state, [
          heard({:position, without(Position.start(), 52)}),
          heard({:clock, %{white_ms: 60_000, black_ms: 60_000, running: :white}}),
          heard({:clock, %{white_ms: 59_000, black_ms: 60_000, running: :white}}),
          heard({:clock, %{white_ms: 58_000, black_ms: 60_000, running: :white}}),
          heard({:clock, %{white_ms: 60_000, black_ms: 60_000, running: :black}})
        ])

      # The seconds of one side are one line.
      assert Enum.map(rows, &kinds/1) ==
               [["position"], ["clock.first"], ["clock.reads"], ["clock.pressed"]]

      assert [{"clock.reads", %{count: 2, from: %{white: 59_000}, white: 58_000}}] =
               Enum.at(rows, 2).says
    end
  end

  test "a board that lies turned round is shown as the players sit" do
    # White's e2 is d7 to a board plugged in the other way round.
    raw = Position.rotate(Position.start())
    state = DebugRows.new(driver: "dgt_serial", board: start(), flipped: true)
    {state, [row]} = feed(state, [{:heard, true, {:raw, :rx, field(63 - 52, nil)}}])
    assert row.says == [{"position", %{changes: [{52, {:w, :p}, nil}]}}]
    assert row.board == Position.to_text(without(Position.start(), 52))
    assert {<<11>>, {:square, 52}} in DebugRows.explain(row)
    assert state.board == without(raw, 63 - 52)
  end

  test "the same silence is one line that counts" do
    state = DebugRows.new(driver: "dgt_bus")
    {state, [row]} = feed(state, List.duplicate(heard({:poll, :missed}), 40))
    assert row.says == [{"missed", %{count: 40}}]
    assert state.stats.missed == 40
  end

  test "what was dropped before the first whole message is not called damage" do
    state = DebugRows.new(driver: "dgt_serial", board: start())
    # The tail of a dump that began before the page was opened.
    {state, rows} = feed(state, [heard({:raw, :rx, <<1, 1, 1, 2, 3>> <> field(52, nil)})])
    assert [[{"position", _}]] = Enum.map(rows, & &1.says)
    assert state.stats.skipped == 0

    {state, [row]} = feed(state, [heard({:raw, :rx, <<1, 1, 1>>}), heard({:raw, :rx, <<2, 3>>})])
    assert row.says == [{"skipped", %{count: 5}}]
    assert row.bytes == <<1, 1, 1, 2, 3>>
    assert state.stats.skipped == 5
  end

  test "a long message keeps its length and not its bytes" do
    state = DebugRows.new(driver: "dgt_serial")
    data = :binary.copy(<<0x40, 52>>, 300)
    {_state, [row]} = feed(state, [heard({:raw, :rx, Protocol.frame(0x0F, data)})])
    assert row.size == 603
    assert byte_size(row.bytes) == 96
    assert [{"memory", %{count: 300}}] = row.says
    assert [{_, {:message, :memory}}, {_, {:size, 603}} | _] = DebugRows.explain(row)
  end

  test "an arbiter's correction before the board said a word gets a line of its own" do
    state = DebugRows.new(driver: "simulator", board: start(), certain: start())
    {_state, [row]} = feed(state, [{:made, [{:correction, 0, [], :arbiter}], start()}])
    assert %{says: [], makes: [%{kind: "correction"}], cats: [:notes]} = row
  end

  describe "a page of a recording" do
    @tag :tmp_dir
    test "is that page and no other, and one past the end is the last", %{tmp_dir: dir} do
      path = Path.join(dir, "long.jsonl")

      # A pawn up and down, 250 times.
      lines =
        for i <- 0..499 do
          board = if rem(i, 2) == 0, do: without(Position.start(), 52), else: Position.start()
          Jason.encode!(%{t: 1_000 + i * 10, k: "pos", b: Position.to_text(board)}) <> "\n"
        end

      File.write!(path, lines)
      assert {:ok, %{pages: 3, total: total, rows: first}} = DebugReplay.read(path, tracker: [])
      assert length(first) == DebugReplay.per_page()
      assert {:ok, %{page: 3, rows: last}} = DebugReplay.read(path, tracker: [], page: 99)
      assert List.last(last).id == total
      assert hd(last).id == 2 * DebugReplay.per_page() + 1

      # The same lines in two files are the same recording.
      [a, b] = for name <- ~w(a b), do: Path.join(dir, name <> ".jsonl")
      {begun, rest} = Enum.split(lines, 200)
      File.write!(a, begun)
      File.write!(b, rest)
      assert {:ok, %{total: ^total}} = DebugReplay.read([a, b], tracker: [])
    end

    @tag :tmp_dir
    test "a file with nothing in it, or that is not there, says so", %{tmp_dir: dir} do
      path = Path.join(dir, "empty.jsonl")
      File.write!(path, "not a line of ours\n")
      assert {:error, :empty} = DebugReplay.read(path, tracker: [])
      assert {:error, :empty} = DebugReplay.read(Path.join(dir, "gone.jsonl"), tracker: [])
    end
  end

  defp size({:board, _}), do: 67
  defp size({:field, _, _}), do: 5
  defp size({:clock, _}), do: 10
  defp size({:clock_ack, data}), do: 3 + byte_size(data)
  defp size({:serial, text}), do: 3 + byte_size(text)
  defp size({:version, _}), do: 5
end
