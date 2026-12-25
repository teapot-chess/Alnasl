defmodule Alnasl.DebugRows do
  @moduledoc """
  What a board says and what Alnasl makes of it, side by side: the rows of
  the Debug page (`AlnaslWeb.DebugLive`), live and out of a recording.

  Pure. It takes what `Alnasl.BoardFeed` hands on, `{:heard, flipped, event}`
  (a driver's event, before anybody turned the board round) and `{:made,
  events, certain}` (the session's events, and the position Alnasl has after
  them), and gives back the rows that are new or have changed. A row is

      %{id, t, dir, wire, bytes, size, says, makes, cats, board, certain, flipped}

  - `says`: `[{kind, data}]`, what the board said, in the terms of the board
    log (`AlnaslWeb.DebugWords` makes the sentences);
  - `makes`: `[%{after, kind, data, level}]`, what Alnasl did about it and how
    many milliseconds later. It often comes seconds after the row, which is
    then given back once more under the same `id`;
  - `cats`: `:pieces`, `:clock`, `:questions` (what was asked, and answers
    with no news in them), `:problems`, `:notes`;
  - `bytes`: the bytes of this one message, `nil` for a board that has none
    here (the simulator, LiveChess, a board on a bridge). At most
    #{96} of them; `size` is how many there were;
  - `board` and `certain`: the position on the board and the one Alnasl has,
    64 characters each, as the players sit.

  The bytes are cut into messages by Arkab's own decoders and by nothing
  else: a debug page with a second opinion about the protocol would be a
  second thing to debug. The decoders drop what they cannot read without a
  word, so the bytes go in one at a time, and what disappears without a
  message is what was skipped.
  """

  alias Alnasl.Position
  alias Arkab.Dgt.{Bus, Protocol}

  @keep_bytes 96

  defstruct wire: nil,
            address: nil,
            flipped: false,
            # Positions and clock readings come out of the bytes: the ones the
            # driver made of them are not told a second time.
            raw?: false,
            questions?: true,
            board: nil,
            certain: nil,
            # The boards the last bytes led to, one for each square: the driver
            # is about to say the same, one after the other.
            expected: [],
            reading: nil,
            connected?: nil,
            # The game it feeds, for whoever reads the lines to tell a new one.
            game: nil,
            buffer: <<>>,
            # Until a message has been read whole, what is dropped is the end
            # of one that began before anybody was looking.
            synced?: false,
            next_id: 1,
            last: nil,
            piece: nil,
            clock: nil,
            stats: %{bytes: 0, messages: 0, skipped: 0, damaged: 0, missed: 0}

  @type row :: map()
  @type t :: %__MODULE__{}

  @doc """
  A fresh one. Options: `:driver` and `:address` of the board, `:flipped`,
  `:board` (64 characters, as the players sit) and `:certain` as they stand
  now, `:raw?` (does it come with bytes; by default what the driver says),
  `:questions?` (false: no rows for questions and answers without news),
  `:connected?`.
  """
  def new(opts \\ []) do
    driver = opts[:driver]
    flipped = opts[:flipped] == true

    %__MODULE__{
      wire: wire(driver),
      address: opts[:address],
      flipped: flipped,
      raw?: Keyword.get(opts, :raw?, driver in ["dgt_serial", "dgt_bus"]),
      questions?: Keyword.get(opts, :questions?, true),
      board: from_text(opts[:board], flipped),
      certain: opts[:certain],
      connected?: opts[:connected?]
    }
  end

  defp wire("dgt_bus"), do: :bus
  defp wire(_driver), do: :serial

  defp from_text(text, flipped) when is_binary(text) do
    case Position.from_text(text) do
      {:ok, board} -> if flipped, do: Position.rotate(board), else: board
      :error -> nil
    end
  end

  defp from_text(_none, _flipped), do: nil

  @doc "Takes one thing in at wall-clock millisecond `t`: `{state, rows}`, the rows new or changed."
  @spec feed(t(), integer(), term()) :: {t(), [row()]}
  def feed(state, t, item)

  def feed(%__MODULE__{} = state, t, {:heard, flipped, event}),
    do: heard(%{state | flipped: flipped == true}, t, event)

  def feed(%__MODULE__{} = state, t, {:made, events, certain}),
    do: made(state, t, events, certain)

  # Which game the board feeds: a line of its own, and what comes next
  # belongs to nothing that came before.
  def feed(%__MODULE__{} = state, t, {:game, game, certain}) do
    state = %{state | certain: certain, piece: nil, clock: nil}
    row(state, t, %{says: [{"game", game}], cats: [:notes]})
  end

  def feed(%__MODULE__{} = state, _t, _other), do: {state, []}

  # --- what the board said ---------------------------------------------------------

  defp heard(state, t, {:raw, :tx, bytes}) when is_binary(bytes) do
    {state, cut} = cut_off(%{state | synced?: true}, t)

    {state, rows} =
      quiet(state, t, %{
        dir: :tx,
        bytes: bytes,
        says: [{"asked", %{what: asked(bytes, state)}}],
        cats: [:questions]
      })

    {state, cut ++ rows}
  end

  defp heard(state, t, {:raw, :rx, bytes}) when is_binary(bytes) do
    state = count(%{state | expected: []}, :bytes, byte_size(bytes))
    # One byte at a time only when the lot of them completes something, or
    # loses something: a dump comes in five pieces, and four complete nothing.
    all = state.buffer <> bytes

    case parse(state.wire, all) do
      {[], ^all} -> {%{state | buffer: all}, []}
      _news -> bytes |> :binary.bin_to_list() |> Enum.reduce({state, []}, &byte(&1, &2, t))
    end
  end

  # What the driver made of the bytes is on the page already, unless it made
  # something else of them.
  defp heard(state, t, {:position, board}) do
    if board in state.expected do
      {state, []}
    else
      changes = changes(state, board)
      state = %{state | board: board}

      if changes == [],
        do: {state, []},
        else: row(state, t, %{says: [{"position", %{changes: changes}}], cats: [:pieces]})
    end
  end

  defp heard(%{raw?: true} = state, _t, {:clock, _reading}), do: {state, []}
  defp heard(state, t, {:clock, :off}), do: clock(state, t, nil, %{})
  defp heard(state, t, {:clock, reading}), do: clock(state, t, reading, %{})
  defp heard(%{raw?: true} = state, _t, {:info, _info}), do: {state, []}
  defp heard(state, t, {:info, %{clock: false}}), do: clock(state, t, nil, %{})

  defp heard(state, t, {:info, info}) when is_map(info) do
    case Map.take(info, [:serial, :firmware, :bus_address]) do
      told when told == %{} -> {state, []}
      told -> quiet(state, t, %{says: [{"board.info", told}], cats: [:questions]})
    end
  end

  defp heard(%{connected?: true} = state, _t, :connected), do: {state, []}

  defp heard(state, t, :connected) do
    # Said at the first sign of life, which may be half a message.
    row(%{state | connected?: true}, t, %{
      says: [{"connected", %{}}],
      cats: [:problems]
    })
  end

  defp heard(%{connected?: false} = state, _t, :disconnected), do: {state, []}

  defp heard(state, t, :disconnected) do
    {state, cut} = cut_off(state, t)
    state = %{state | connected?: false, buffer: <<>>, synced?: false}
    {state, rows} = row(state, t, %{says: [{"disconnected", %{}}], cats: [:problems]})
    {state, cut ++ rows}
  end

  defp heard(state, t, {:poll, :missed}) do
    {state, cut} = cut_off(state, t)
    {state, rows} = state |> count(:missed, 1) |> again(t, :missed, <<>>, 1, "missed")
    {state, cut ++ rows}
  end

  defp heard(state, t, {:line_lost, lost}) when is_map(lost),
    do: row(state, t, %{says: [{"line.lost", Map.take(lost, [:why])}], cats: [:problems]})

  defp heard(%{raw?: false} = state, t, {:history, events}) when is_list(events) do
    quiet(state, t, %{says: [{"memory", %{count: length(events)}}], cats: [:questions]})
  end

  defp heard(state, t, {:note, text}) when is_binary(text),
    do: row(state, t, %{says: [{"note", %{text: text}}], cats: [:notes]})

  defp heard(state, _t, _event), do: {state, []}

  # --- bytes ------------------------------------------------------------------------

  defp parse(:bus, bytes), do: Bus.parse(bytes)
  defp parse(:serial, bytes), do: Protocol.parse(bytes)

  defp byte(byte, {state, rows}, t) do
    buffer = state.buffer <> <<byte>>
    {messages, rest} = parse(state.wire, buffer)
    gone = binary_part(buffer, 0, byte_size(buffer) - byte_size(rest))
    state = %{state | buffer: rest}

    {state, new} =
      case {messages, gone} do
        {[], <<>>} -> {state, []}
        {[], _bytes} when not state.synced? -> {state, []}
        {[], _bytes} -> skipped(state, t, gone)
        {messages, _bytes} -> messages(state, t, messages, gone)
      end

    {state, touch(rows, new)}
  end

  defp skipped(state, t, gone) do
    state
    |> count(:skipped, byte_size(gone))
    |> again(t, :skipped, gone, byte_size(gone), "skipped")
  end

  # Two at once is a message that was cut into by the next: the bytes are
  # the first one's.
  defp messages(state, t, messages, gone) do
    {state, rows, _bytes} =
      Enum.reduce(messages, {%{state | synced?: true}, [], gone}, fn message,
                                                                     {state, rows, bytes} ->
        {state, new} = state |> count(:messages, 1) |> message(t, message, bytes)
        {state, touch(rows, new), <<>>}
      end)

    {state, rows}
  end

  # An answer on a loop that stopped halfway: nothing more comes of it once
  # the next question is out or the board's time is up.
  defp cut_off(%{wire: :bus, buffer: buffer, synced?: true} = state, t) when buffer != <<>> do
    %{state | buffer: <<>>}
    |> count(:damaged, 1)
    |> row(t, %{
      dir: :rx,
      bytes: buffer,
      says: [{"cut", %{got: byte_size(buffer), size: declared(buffer)}}],
      cats: [:problems]
    })
  end

  defp cut_off(%{wire: :bus} = state, _t), do: {%{state | buffer: <<>>}, []}
  defp cut_off(state, _t), do: {state, []}

  defp declared(<<_id, hi, lo, _rest::binary>>) when hi < 0x80 and lo < 0x80, do: hi * 128 + lo
  defp declared(_short), do: nil

  defp asked(bytes, %{wire: :bus}) do
    case Bus.decode_command(bytes) do
      {name, address} -> [{name, address}]
      :error -> single(bytes)
    end
  end

  defp asked(bytes, _serial), do: single(bytes)

  @names Map.new(Protocol.commands(), fn {name, code} -> {code, name} end)
         |> Map.put(:binary.first(Bus.to_busmode()), :to_busmode)

  defp single(bytes), do: for(<<byte <- bytes>>, do: Map.get(@names, byte, byte))

  # --- messages -----------------------------------------------------------------------

  # On a loop every answer says who is speaking; one from another board is
  # shown and touches nothing.
  defp message(state, t, {:bad_checksum, address}, bytes) do
    state
    |> count(:damaged, 1)
    |> row(t, rx(bytes, [{"damaged", %{address: address}}], [:problems]))
  end

  defp message(%{wire: :bus} = state, t, {address, message}, bytes) do
    if state.address in [nil, address] do
      said(state, t, message, bytes)
    else
      quiet(state, t, rx(bytes, [{"other_board", %{address: address}}], [:questions]))
    end
  end

  defp message(state, t, message, bytes), do: said(state, t, message, bytes)

  defp said(state, t, {:board, squares}, bytes) do
    changes = changes(state, squares)
    state = leads_to(state, squares)

    case changes do
      [] -> quiet(state, t, rx(bytes, [{"whole.same", %{}}], [:questions]))
      nil -> row(state, t, rx(bytes, [{"position", %{changes: nil}}], [:pieces]))
      changes -> row(state, t, rx(bytes, [{"whole", %{changes: changes}}], [:pieces]))
    end
  end

  defp said(state, t, {:field, square, piece}, bytes) do
    {state, said} = field(state, {square, piece})
    row(state, t, rx(bytes, [said], [:pieces]))
  end

  defp said(state, t, {:clock, map}, bytes),
    do: clock(state, t, Protocol.reading(map), rx(bytes, [], []))

  defp said(state, t, {:clock_ack, _data}, bytes),
    do: quiet(state, t, rx(bytes, [{"clock.self", %{}}], [:questions]))

  defp said(state, t, {:serial, serial}, bytes),
    do: quiet(state, t, rx(bytes, [{"board.info", %{serial: serial}}], [:questions]))

  defp said(state, t, {:version, version}, bytes),
    do: quiet(state, t, rx(bytes, [{"board.info", %{firmware: version}}], [:questions]))

  defp said(state, t, {:bus_address, address}, bytes),
    do: quiet(state, t, rx(bytes, [{"board.info", %{bus_address: address}}], [:questions]))

  defp said(state, t, {:trademark, text}, bytes),
    do: quiet(state, t, rx(bytes, [{"says", %{text: text}}], [:questions]))

  defp said(state, t, {:battery, _data}, bytes),
    do: quiet(state, t, rx(bytes, [{"battery", %{}}], [:questions]))

  defp said(state, t, {:ping, _data}, bytes),
    do: quiet(state, t, rx(bytes, [{"here", %{}}], [:questions]))

  defp said(state, t, {:changes, <<>>}, bytes),
    do: quiet(state, t, rx(bytes, [{"nothing_new", %{}}], [:questions]))

  # The first answer to "what changed?" is all the board remembers: hundreds
  # of squares, and none of them now.
  defp said(state, t, {:changes, data}, bytes) do
    events = Bus.changes(data)

    if length(events) > 64 do
      quiet(state, t, rx(bytes, [{"memory", %{count: length(events)}}], [:questions]))
    else
      {state, said} =
        Enum.map_reduce(events, state, &written/2) |> then(fn {s, st} -> {st, s} end)

      fields? = Enum.any?(events, &match?({:field, _, _}, &1))
      clock? = Enum.any?(events, &match?({:clock, _, _}, &1))
      cats = for {true, cat} <- [{fields?, :pieces}, {clock?, :clock}], do: cat

      if said == [],
        do: quiet(state, t, rx(bytes, [{"nothing_new", %{}}], [:questions])),
        else: row(state, t, rx(bytes, said, if(cats == [], do: [:clock], else: cats)))
    end
  end

  defp said(state, t, {kind, data}, bytes) when kind in [:from_start, :ee_moves] do
    count = data |> Bus.changes() |> length()
    quiet(state, t, rx(bytes, [{"memory", %{count: count}}], [:questions]))
  end

  defp said(state, t, {:ee_moves_cut, _n}, bytes) do
    state
    |> count(:damaged, 1)
    |> row(t, rx(bytes, [{"cut", %{got: byte_size(bytes), size: declared(bytes)}}], [:problems]))
  end

  defp said(state, t, {:unknown, id, _data}, bytes) do
    state
    |> count(:damaged, 1)
    |> row(t, rx(bytes, [{"unknown", %{id: id}}], [:problems]))
  end

  defp said(state, t, _other, bytes),
    do: row(state, t, rx(bytes, [{"unknown", %{id: nil}}], [:problems]))

  defp written({:field, square, piece}, state) do
    {state, said} = field(state, {square, piece})
    {said, state}
  end

  defp written({:clock, side, ms}, state), do: {{"clock.wrote", %{side: side, ms: ms}}, state}
  defp written(mark, state), do: {{"mark", %{mark: mark}}, state}

  # One square. Before the first whole board nobody knows what stood there.
  defp field(%{board: nil} = state, {square, piece}),
    do: {state, {"square", %{square: seen(state, square), piece: piece}}}

  defp field(state, {square, piece}) do
    before = elem(state.board, square)
    state = leads_to(state, put_elem(state.board, square, piece))
    at = seen(state, square)

    if before == piece,
      do: {state, {"square", %{square: at, piece: piece, same: true}}},
      else: {state, {"position", %{changes: [{at, before, piece}]}}}
  end

  defp leads_to(state, board), do: %{state | board: board, expected: [board | state.expected]}

  defp rx(bytes, says, cats), do: %{dir: :rx, bytes: bytes, says: says, cats: cats}

  # --- the clock ----------------------------------------------------------------------

  # A clock that runs reads every second. What is worth a row is a press, a
  # start, a stop; the seconds in between are one row that keeps counting.
  defp clock(%{reading: before} = state, t, nil, fields) do
    state = %{state | reading: :off}

    if before == :off,
      do: {state, []},
      else: clock_row(state, t, Map.merge(fields, %{says: [{"clock.off", %{}}], cats: [:clock]}))
  end

  defp clock(%{reading: before} = state, t, reading, fields) do
    running = reading[:running] || :none
    was = if is_map(before), do: before[:running] || :none
    state = %{state | reading: reading}

    kind =
      cond do
        was == nil -> "clock.first"
        was == running -> "clock.reads"
        was == :none -> "clock.started"
        running == :none -> "clock.stopped"
        true -> "clock.pressed"
      end

    data = %{to: running, side: running, white: reading[:white_ms], black: reading[:black_ms]}

    cond do
      kind == "clock.reads" and same_times?(before, reading) ->
        quiet(state, t, Map.merge(fields, %{says: [{kind, data}], cats: [:questions]}))

      kind == "clock.reads" ->
        tick(state, t, data, fields)

      true ->
        clock_row(state, t, Map.merge(fields, %{says: [{kind, data}], cats: [:clock]}))
    end
  end

  defp same_times?(a, b), do: a[:white_ms] == b[:white_ms] and a[:black_ms] == b[:black_ms]

  # The seconds go on in the clock's last row as long as no piece moved.
  defp tick(%{clock: %{one: :ticking} = clock} = state, _t, data, fields)
       when state.piece == nil or state.piece.id < clock.id do
    [{kind, before} | _] = clock.says
    data = %{data | side: before.side} |> Map.merge(%{from: before.from, count: before.count + 1})
    clock = Map.merge(clock, %{says: [{kind, data}], board: shown(state), certain: state.certain})
    replace(state, Map.merge(clock, kept(fields[:bytes])))
  end

  defp tick(state, t, data, fields) do
    from = %{white: data.white, black: data.black}
    data = Map.merge(data, %{from: from, count: 1})

    clock_row(
      state,
      t,
      Map.merge(fields, %{says: [{"clock.reads", data}], cats: [:clock], one: :ticking})
    )
  end

  defp clock_row(state, t, fields) do
    {state, [row]} = row(state, t, fields)
    {%{state | clock: row}, [row]}
  end

  # --- what Alnasl made of it -----------------------------------------------------------

  defp made(state, t, events, certain) do
    state = %{state | certain: certain || state.certain}

    Enum.reduce(events, {state, []}, fn event, {state, rows} ->
      {state, new} =
        case entry(event) do
          nil -> {state, []}
          {where, kind, data, level} -> attach(state, t, where, {kind, data, level})
        end

      {state, touch(rows, new)}
    end)
    |> then(fn {state, rows} -> certain_now(state, rows) end)
  end

  # `{which row it belongs to, kind, data, level}`.
  defp entry({:moves, plies}), do: {:piece, "moves", %{moves: Enum.map(plies, &ply/1)}, :ok}

  defp entry({:correction, keep, plies, reason}) do
    level = if reason in [:misread, :revised], do: :warn, else: :info

    {:piece, "correction", %{keep: keep, reason: reason, moves: Enum.map(plies, & &1.san)}, level}
  end

  defp entry({:restart, _fen}), do: {:piece, "restart", %{}, :info}

  defp entry({:status, status, detail}) do
    level = if status == :out_of_sync, do: :alarm, else: :info
    {:piece, "status", %{status: status, detail: detail}, level}
  end

  defp entry({:result_suggestion, result, why}),
    do: {:piece, "suggested", %{result: result, why: why}, :ok}

  defp entry({:unseen, []}), do: {:piece, "accounted", %{}, :info}

  defp entry({:unseen, pieces}),
    do: {:piece, "unseen", %{pieces: Enum.map(pieces, &{&1.square, &1.piece})}, :alarm}

  defp entry({:phantoms, []}), do: {:piece, "phantom_gone", %{}, :info}

  defp entry({:phantoms, pieces}),
    do: {:piece, "phantoms", %{pieces: Enum.map(pieces, &{&1.square, &1.piece})}, :alarm}

  defp entry({:dead, squares}), do: {:piece, "dead", %{squares: squares}, :alarm}
  defp entry({:clock_settled, turned?}), do: {:clock, "clock.settled", %{turned: turned?}, :info}
  defp entry({:clock_swapped, from}), do: {:clock, "clock.swapped", %{from: from}, :warn}
  defp entry({:warning, :clock_side, side}), do: {:clock, "clock.side", %{side: side}, :alarm}
  defp entry({:warning_cleared, :clock_side}), do: {:clock, "clock.side_ok", %{}, :info}

  defp entry({:warning, :move_missing, presses, plies}),
    do: {:clock, "move_missing", %{presses: presses, plies: plies}, :alarm}

  defp entry({:warning_cleared, :move_missing}), do: {:clock, "caught_up", %{}, :info}
  defp entry(_other), do: nil

  # "1.e4": the number is read off the position after the move.
  defp ply(ply) do
    {no, side} =
      case String.split(ply[:fen] || "") do
        [_, "b", _, _, _, no] -> {String.to_integer(no), :w}
        [_, "w", _, _, _, no] -> {String.to_integer(no) - 1, :b}
        _none -> {nil, nil}
      end

    %{no: no, side: side, san: ply.san, flags: ply[:flags] || [], read: ply[:read]}
  end

  defp attach(state, t, where, entry) do
    case Map.get(state, where) || state.piece || state.clock do
      nil -> state |> row(t, %{says: [], cats: [:notes]}) |> with_entry(t, entry)
      row -> with_entry({state, [row]}, t, entry)
    end
  end

  defp with_entry({state, [row]}, t, {kind, data, level}) do
    entry = %{after: max(t - row.t, 0), kind: kind, data: data, level: level}
    cats = if level == :alarm, do: Enum.uniq(row.cats ++ [:problems]), else: row.cats
    replace(state, %{row | makes: add(row.makes, entry), cats: cats})
  end

  # Where a move was being waited for, the move is the news; the waiting is
  # not. An alarm stays, and so does what ended it.
  defp add([], entry), do: [entry]

  defp add(makes, %{kind: "status", data: %{status: :live}} = entry) do
    case List.last(makes) do
      %{kind: "status", level: :info} -> replace_last(makes, entry)
      %{level: :alarm} -> makes ++ [entry]
      _news -> makes
    end
  end

  defp add(makes, entry) do
    case List.last(makes) do
      %{kind: "status", level: :info} -> replace_last(makes, entry)
      _news -> makes ++ [entry]
    end
  end

  defp replace_last(makes, entry), do: List.replace_at(makes, -1, entry)

  # The rows this touched stand for the position after all of it.
  defp certain_now(state, rows) do
    Enum.reduce(rows, {state, []}, fn row, {state, done} ->
      {state, [row]} = replace(state, %{row | certain: state.certain})
      {state, done ++ [row]}
    end)
  end

  # --- rows -----------------------------------------------------------------------------

  # A row nobody needs unless they asked for the questions as well.
  defp quiet(%{questions?: false} = state, _t, _fields), do: {state, []}
  defp quiet(state, t, fields), do: row(state, t, fields)

  defp row(state, t, fields) do
    row =
      %{
        id: state.next_id,
        t: t,
        dir: nil,
        wire: state.wire,
        says: [],
        makes: [],
        cats: [],
        one: nil,
        flipped: state.flipped,
        board: shown(state),
        certain: state.certain
      }
      |> Map.merge(fields)
      |> Map.merge(kept(fields[:bytes]))

    piece = if :pieces in row.cats, do: row, else: state.piece
    {%{state | next_id: state.next_id + 1, last: row, piece: piece}, [row]}
  end

  # Copied: a slice of a read would keep the whole read alive.
  defp kept(nil), do: %{bytes: nil, size: 0}

  defp kept(bytes) do
    size = byte_size(bytes)
    %{bytes: bytes |> binary_part(0, min(size, @keep_bytes)) |> :binary.copy(), size: size}
  end

  # The same thing over and over is one row that counts.
  defp again(%{last: %{one: one} = row} = state, _t, one, bytes, n, _kind) do
    [{kind, data}] = row.says

    row = %{
      row
      | says: [{kind, %{data | count: data.count + n}}],
        size: row.size + byte_size(bytes)
    }

    room = @keep_bytes - byte_size(row.bytes || <<>>)
    more = binary_part(bytes, 0, min(byte_size(bytes), max(room, 0)))
    replace(state, if(row.bytes, do: %{row | bytes: row.bytes <> more}, else: row))
  end

  defp again(state, t, one, bytes, n, kind) do
    fields = %{says: [{kind, %{count: n}}], cats: [:problems], one: one}
    fields = if bytes == <<>>, do: fields, else: Map.merge(fields, %{dir: :rx, bytes: bytes})
    row(state, t, fields)
  end

  defp replace(state, row) do
    state =
      Enum.reduce([:last, :piece, :clock], state, fn key, state ->
        case Map.get(state, key) do
          %{id: id} when id == row.id -> Map.put(state, key, row)
          _other -> state
        end
      end)

    {state, [row]}
  end

  defp touch(rows, new) do
    ids = Enum.map(new, & &1.id)
    Enum.reject(rows, &(&1.id in ids)) ++ new
  end

  defp count(state, key, n), do: %{state | stats: Map.update!(state.stats, key, &(&1 + n))}

  # --- squares ----------------------------------------------------------------------------

  defp shown(%{board: nil}), do: nil
  defp shown(%{flipped: true, board: board}), do: board |> Position.rotate() |> Position.to_text()
  defp shown(%{board: board}), do: Position.to_text(board)

  defp seen(%{flipped: true}, square), do: 63 - square
  defp seen(_state, square), do: square

  # `nil` before the first whole board.
  defp changes(%{board: nil}, _board), do: nil

  defp changes(state, board) do
    for sq <- Position.diff(state.board, board),
        do: {seen(state, sq), elem(state.board, sq), elem(board, sq)}
  end

  # --- one message, byte by byte -----------------------------------------------------------

  @doc """
  The bytes of a row, taken apart: `[{bytes, {kind, data}}]`, in the order
  they came. What each stands for is said by `AlnaslWeb.DebugWords`.
  """
  def explain(%{bytes: nil}), do: []

  def explain(%{dir: :tx, bytes: bytes} = row) do
    case row.wire == :bus and Bus.decode_command(bytes) do
      {name, address} ->
        <<id, hi, lo, sum>> = bytes
        [{<<id>>, {:question, name}}, {<<hi, lo>>, {:address, address}}, {<<sum>>, :checksum}]

      _single ->
        for <<byte <- bytes>>, do: {<<byte>>, {:question, Map.get(@names, byte)}}
    end
  end

  def explain(%{says: [{"skipped", _}]} = row), do: [{row.bytes, :skipped}]

  def explain(%{bytes: <<id, hi, lo, rest::binary>>, size: size} = row)
      when id >= 0x80 and hi < 0x80 and lo < 0x80 do
    {address, rest} =
      case {row.wire, rest} do
        {:bus, <<high, low, rest::binary>>} ->
          {[{<<high, low>>, {:address, high * 128 + low}}], rest}

        _serial ->
          {[], rest}
      end

    # The last byte of an answer on a loop is its checksum, if it is here.
    {data, sum} =
      if row.wire == :bus and size == declared(row.bytes) and size == byte_size(row.bytes) and
           rest != <<>> do
        n = byte_size(rest) - 1
        <<data::binary-size(^n), sum::binary>> = rest
        {data, [{sum, if(broken?(row), do: :wrong_checksum, else: :checksum)}]}
      else
        {rest, []}
      end

    [{<<id>>, {:message, name(row)}}, {<<hi, lo>>, {:size, hi * 128 + lo}}] ++
      address ++ data(row, data) ++ sum
  end

  def explain(%{bytes: bytes}), do: [{bytes, :data}]

  defp broken?(row), do: match?([{"damaged", _} | _], row.says)

  defp name(%{says: [{kind, data} | _]}) do
    case kind do
      kind when kind in ["damaged", "unknown", "cut", "other_board"] -> :unknown
      "clock.wrote" -> :changes
      "mark" -> :changes
      "clock." <> _ -> :clock
      kind when kind in ["whole", "whole.same"] -> :board
      "position" when data.changes == nil -> :board
      kind when kind in ["position", "square"] -> :changes
      "board.info" -> data |> Map.keys() |> hd()
      "memory" -> :memory
      _other -> :unknown
    end
  end

  defp name(_row), do: :unknown

  defp data(_row, <<>>), do: []

  defp data(row, bytes) do
    case name(row) do
      :changes when row.wire == :bus -> bus_changes(row, bytes)
      :changes -> square(row, bytes)
      :clock when byte_size(bytes) == 7 -> times(bytes)
      :board -> [{bytes, :squares}]
      name when name in [:serial, :firmware, :bus_address] -> [{bytes, name}]
      _other -> [{bytes, :data}]
    end
  end

  defp square(row, <<square, code>>) when square < 64,
    do: [{<<square>>, {:square, seen(row, square)}}, {<<code>>, {:piece, Protocol.piece(code)}}]

  defp square(_row, bytes), do: [{bytes, :data}]

  defp times(<<black::binary-size(3), white::binary-size(3), status>>),
    do: [{black, {:time, :black}}, {white, {:time, :white}}, {<<status>>, :clock_status}]

  # The board's own notes: a square is a piece and where, a time is a side
  # and three numbers, and the rest is for the board.
  defp bus_changes(_row, <<>>), do: []

  defp bus_changes(row, <<code, square, rest::binary>>) when code in 0x40..0x5F and square < 64 do
    piece = Protocol.piece(rem(code, 16))
    said = [{<<code>>, {:piece, piece}}, {<<square>>, {:square, seen(row, square)}}]
    said ++ bus_changes(row, rest)
  end

  defp bus_changes(row, <<code, m, s, rest::binary>>)
       when code in 0x60..0x69 or code in 0x70..0x79 do
    side = if code >= 0x70, do: :white, else: :black
    [{<<code, m, s>>, {:time, side}} | bus_changes(row, rest)]
  end

  defp bus_changes(row, <<byte, rest::binary>>) do
    case bus_changes(row, rest) do
      [{more, :own} | others] -> [{<<byte>> <> more, :own} | others]
      others -> [{<<byte>>, :own} | others]
    end
  end

  @doc "The board and what Alnasl has, as they stand after everything so far: `%{board, certain}`."
  def now(state), do: %{board: shown(state), certain: state.certain}

  @doc "The squares on which the board and Alnasl differ, for a row."
  def differ(%{board: board, certain: certain}) when is_binary(board) and is_binary(certain) do
    for i <- 0..63, binary_part(board, i, 1) != binary_part(certain, i, 1), do: i
  end

  def differ(_row), do: []
end
