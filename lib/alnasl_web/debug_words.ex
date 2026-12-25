defmodule AlnaslWeb.DebugWords do
  @moduledoc """
  The words of the Debug page: a short line for what the board said and one
  for what Alnasl made of it (`Alnasl.DebugRows`), and what each byte stands
  for. Made when shown, so they read in the reader's language. What the board
  log already has a sentence for keeps that sentence
  (`AlnaslWeb.BoardLogWords`).
  """

  use Gettext, backend: AlnaslWeb.Gettext

  alias Alnasl.{Clock, Position}
  alias AlnaslWeb.{BoardLogWords, Words}

  # --- what the board says ----------------------------------------------------------

  @doc "What the board said, in one line."
  def says(%{says: []}), do: ""
  def says(%{says: says}), do: Enum.map_join(says, " ", fn {kind, data} -> said(kind, data) end)

  defp said("position", %{changes: nil}), do: gettext("The whole board, for the first time.")
  defp said("position", %{changes: changes}), do: changes(changes)
  defp said("whole.same", _d), do: gettext("The whole board: no difference.")

  defp said("whole", %{changes: changes}),
    do: gettext("The whole board, and it differs: %{changes}", changes: changes(changes))

  defp said("square", %{square: square, piece: piece} = d) do
    if d[:same],
      do: gettext("%{square} still: %{piece}.", square: name(square), piece: piece(piece)),
      else: square({square, nil, piece})
  end

  defp said("clock.first", d), do: gettext("The clock reports.") <> " " <> times(d)
  defp said("clock.started", d), do: gettext("Clock started.") <> " " <> times(d)
  defp said("clock.stopped", d), do: gettext("Clock stopped.") <> " " <> times(d)

  defp said("clock.pressed", %{to: :white} = d),
    do: gettext("Black pressed the clock.") <> " " <> times(d)

  defp said("clock.pressed", d), do: gettext("White pressed the clock.") <> " " <> times(d)
  defp said("clock.off", _d), do: gettext("No clock: switched off or unplugged.")

  defp said("clock.reads", %{count: n, from: from, to: side} = d) when n > 1 do
    case side do
      :white ->
        gettext("White's time runs: %{from} to %{to}.",
          from: Clock.format(from.white),
          to: Clock.format(d.white)
        )

      :black ->
        gettext("Black's time runs: %{from} to %{to}.",
          from: Clock.format(from.black),
          to: Clock.format(d.black)
        )

      _none ->
        times(d)
    end
  end

  defp said("clock.reads", d), do: times(d)
  defp said("clock.self", _d), do: gettext("The clock, about itself.")

  defp said("clock.wrote", %{side: :white, ms: ms}),
    do: gettext("White's time: %{time}.", time: Clock.format(ms))

  defp said("clock.wrote", %{ms: ms}),
    do: gettext("Black's time: %{time}.", time: Clock.format(ms))

  defp said("mark", %{mark: mark}) do
    case mark do
      :power_up -> gettext("The board was switched on.")
      :start_position -> gettext("The board sees the starting position.")
      :start_position_rotated -> gettext("The board sees the starting position, turned round.")
      :start_mark -> gettext("Start of a game.")
      :restarted -> gettext("A restart, or so the board says.")
      :empty_board -> gettext("The board is empty.")
      _end_of_data -> gettext("End of the notes.")
    end
  end

  defp said("board.info", info) do
    [
      info[:serial] && gettext("Serial number %{s}.", s: info[:serial]),
      info[:firmware] && gettext("Firmware %{f}.", f: info[:firmware]),
      info[:bus_address] && gettext("Number on a loop: %{a}.", a: info[:bus_address])
    ]
    |> Enum.filter(& &1)
    |> Enum.join(" ")
  end

  defp said("says", %{text: text}), do: text
  defp said("battery", _d), do: gettext("The state of its battery.")
  defp said("here", _d), do: gettext("The board is there.")
  defp said("nothing_new", _d), do: gettext("Nothing changed.")

  defp said("memory", %{count: n}),
    do: ngettext("Its own memory: %{count} note.", "Its own memory: %{count} notes.", n)

  defp said("other_board", %{address: address}),
    do: gettext("Another board answers: %{number}.", number: number(address))

  defp said("connected", _d), do: gettext("The board answers.")
  defp said("disconnected", _d), do: gettext("The board does not answer any more.")

  defp said("missed", %{count: n}),
    do: ngettext("No answer.", "No answer, %{count} times in a row.", n)

  defp said("skipped", %{count: n}),
    do: ngettext("%{count} byte that fits nowhere.", "%{count} bytes that fit nowhere.", n)

  defp said("damaged", _d), do: gettext("Damaged on the way. Not used.")
  defp said("cut", %{size: nil}), do: gettext("Cut off halfway. Not used.")

  defp said("cut", %{got: got, size: size}),
    do: gettext("Cut off: %{got} of %{size} bytes. Not used.", got: got, size: size)

  defp said("unknown", _d), do: gettext("A message Alnasl does not know. Not used.")
  defp said("note", %{text: text}), do: gettext("Note: %{text}", text: text)

  defp said("game", %{round: round, board: board, game: game})
       when is_integer(round) and is_integer(board),
       do:
         gettext("From here: round %{round}, board %{board}, game %{game}.",
           round: round,
           board: board,
           game: game || 1
         )

  defp said("game", _d), do: gettext("From here: no game.")

  defp said("asked", %{what: what}),
    do: gettext("Alnasl asks: %{what}", what: Enum.map_join(what, ", ", &asked/1))

  defp said(kind, data), do: BoardLogWords.text(%{kind: kind, data: data})

  defp asked({name, 0}), do: gettext("%{what} (every board)", what: asked(name))
  defp asked({name, _address}), do: asked(name)
  defp asked(:board), do: gettext("the whole board")
  defp asked(:clock), do: gettext("the clock")
  defp asked(:changes), do: gettext("what changed")
  defp asked(:repeat_changes), do: gettext("what changed, once more")
  defp asked(name) when name in [:from_start, :ee_moves], do: gettext("the board's memory")
  defp asked(:ping), do: gettext("who is there")
  defp asked(:ignore_next_ping), do: gettext("who is there, and hush after that")
  defp asked(:version), do: gettext("the firmware")
  defp asked(:serial), do: gettext("the serial number")
  defp asked(:bus_address), do: gettext("the number on a loop")
  defp asked(:trademark), do: gettext("the maker's name")
  defp asked(:battery), do: gettext("the battery")
  defp asked(:reset), do: gettext("to stop talking")

  defp asked(name) when name in [:update, :update_nice, :update_board],
    do: gettext("to tell every change")

  defp asked(:to_busmode), do: gettext("to speak only when asked")
  defp asked(:end_busmode), do: gettext("to be a board by itself again")
  defp asked(byte) when is_integer(byte), do: hex(<<byte>>)
  defp asked(_other), do: "?"

  defp changes(changes) when length(changes) <= 4, do: Enum.map_join(changes, " ", &square/1)

  defp changes(changes),
    do: ngettext("%{count} square changed.", "%{count} squares changed.", length(changes))

  defp square({square, _before, nil}), do: gettext("%{square} is empty.", square: name(square))

  defp square({square, _before, piece}),
    do: gettext("%{square} has a %{piece}.", square: name(square), piece: Words.piece(piece))

  defp piece(nil), do: gettext("empty")
  defp piece(piece), do: Words.piece(piece)

  defp name(square), do: Position.square_name(square)

  defp times(d),
    do:
      gettext("White %{white}, Black %{black}.",
        white: Clock.format(d.white),
        black: Clock.format(d.black)
      )

  defp number(nil), do: "?"
  defp number(address), do: Arkab.Dgt.Bus.number(address)

  # --- what Alnasl makes of it --------------------------------------------------------

  @doc "The moves of an entry, numbered as the PGN has them: `[\"1.e4\"]`. Empty for anything else."
  def moves(%{kind: "moves", data: %{moves: moves}}), do: Enum.map(moves, &numbered/1)
  def moves(_entry), do: []

  defp numbered(%{no: nil, san: san}), do: san
  defp numbered(%{no: no, side: :w, san: san}), do: "#{no}.#{san}"
  defp numbered(%{no: no, san: san}), do: "#{no}...#{san}"

  @doc """
  The sentence beside the moves of an entry: how Alnasl knows them, where that
  is not simply because it saw them. For every other entry, what it did.
  """
  def makes(%{kind: "moves", data: %{moves: moves}}) do
    moves
    |> Enum.filter(&(&1.flags != []))
    |> Enum.map(&BoardLogWords.how(&1.flags, &1.read))
    |> Enum.uniq()
    |> Enum.join(" ")
  end

  def makes(%{kind: "status", data: %{status: status, detail: detail}}),
    do: status(status, detail)

  def makes(%{kind: "suggested", data: %{result: result}}),
    do: gettext("Suggests the result %{result}.", result: result)

  def makes(%{kind: "accounted"}), do: gettext("Every piece is accounted for again.")

  def makes(%{kind: "unseen", data: %{pieces: pieces}}),
    do: gettext("Not seen, taken to be there: %{pieces}.", pieces: standing(pieces))

  def makes(%{kind: "phantoms", data: %{pieces: pieces}}),
    do: gettext("Cannot be there, left out: %{pieces}.", pieces: standing(pieces))

  def makes(%{kind: "phantom_gone"}), do: gettext("What could not be there is gone.")

  def makes(%{kind: "dead", data: %{squares: squares}}),
    do:
      gettext("Squares that see nothing: %{squares}.",
        squares: Enum.map_join(squares, ", ", &name/1)
      )

  def makes(%{kind: "clock.swapped"}),
    do: gettext("The clock stands the other way round. Its times were put right.")

  def makes(%{kind: "clock.settled", data: %{turned: true}}),
    do: gettext("Which half is White's: the one the clock calls Black's.")

  def makes(%{kind: "clock.settled"}),
    do: gettext("Which half is White's: the one the clock calls White's.")

  def makes(%{kind: "clock.side"}), do: gettext("The wrong side of the clock is running.")

  def makes(%{kind: "clock.side_ok"}),
    do: gettext("The right side of the clock is running again.")

  def makes(%{kind: "move_missing", data: %{presses: presses, plies: plies}}),
    do:
      gettext("A move is missing? The clock was pressed %{presses} times for %{plies} moves.",
        presses: presses,
        plies: plies
      )

  def makes(%{kind: "caught_up"}), do: gettext("The moves have caught up with the clock.")
  def makes(%{kind: kind, data: data}), do: BoardLogWords.text(%{kind: kind, data: data})

  defp status(:live, _detail), do: gettext("Board and game agree.")
  defp status(:waiting_start, :ready), do: gettext("Ready for the first move.")
  defp status(:waiting_start, _detail), do: gettext("Waits for the starting position.")
  defp status(:settling, :in_hand), do: gettext("A piece is in the hand. Waits.")

  defp status(:settling, :takeback),
    do: gettext("An earlier position. Waits to see if a move is taken back.")

  defp status(:settling, detail) when detail in [:move, :moving, :unexplained],
    do: gettext("Waits for the board to stand still.")

  # "Tracker: ..." is what the board log calls it, among everything else it
  # has lines about; here the column says who is speaking.
  defp status(status, detail) do
    case Words.alarm(detail) do
      nil when status == :out_of_sync ->
        {headline, _text} = Words.state_help(:out_of_sync, detail)
        headline <> "."

      nil ->
        BoardLogWords.text(%{kind: "status", data: %{status: status, detail: detail}})

      named ->
        named <> "."
    end
  end

  defp standing(pieces),
    do:
      Enum.map_join(pieces, ", ", fn {square, piece} ->
        "#{Words.piece(piece)} #{name(square)}"
      end)

  @doc "\"after 250 ms\", \"after 2.0 s\"; empty for what came at once."
  def later(ms) when ms < 20, do: ""
  def later(ms) when ms < 1_000, do: gettext("after %{n} ms", n: ms)
  def later(ms), do: gettext("after %{n} s", n: Float.round(ms / 1000, 1))

  # --- bytes ----------------------------------------------------------------------------

  @doc "Bytes as they are written everywhere: `8E 00 05`."
  def hex(bytes) do
    bytes |> :binary.bin_to_list() |> Enum.map_join(" ", &(<<&1>> |> Base.encode16()))
  end

  @doc "What bytes of a row stand for (`Alnasl.DebugRows.explain/1`)."
  def byte({:message, name}) do
    case name do
      :changes -> gettext("a square changed")
      :board -> gettext("the whole board")
      :clock -> gettext("the clock")
      :serial -> gettext("serial number")
      :firmware -> gettext("firmware")
      :bus_address -> gettext("number on a loop")
      :memory -> gettext("its own memory")
      _unknown -> gettext("kind of message")
    end
  end

  def byte({:question, name}), do: asked(name)
  def byte({:size, n}), do: ngettext("%{count} byte long", "%{count} bytes long", n)
  def byte({:address, 0}), do: gettext("for every board")
  def byte({:address, address}), do: gettext("board %{number}", number: number(address))
  def byte({:square, square}), do: name(square)
  def byte({:piece, piece}), do: piece(piece)
  def byte({:time, :white}), do: gettext("White's time")
  def byte({:time, _black}), do: gettext("Black's time")
  def byte(:squares), do: gettext("64 squares, a8 first")
  def byte(:clock_status), do: gettext("running, and for whom")
  def byte(:checksum), do: gettext("checksum, right")
  def byte(:wrong_checksum), do: gettext("checksum, wrong")
  def byte(:skipped), do: gettext("fits nowhere")
  def byte(:own), do: gettext("for the board itself")
  def byte(_data), do: gettext("contents")

  # --- the chips -------------------------------------------------------------------------

  @doc "The name of a kind of row, for its chip."
  def cat(:pieces), do: gettext("Pieces")
  def cat(:clock), do: gettext("Clock")
  def cat(:questions), do: gettext("Questions")
  def cat(:problems), do: gettext("Problems")
end
