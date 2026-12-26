defmodule AlnaslWeb.Words do
  @moduledoc """
  Where machine facts become sentences: why the server could not be reached,
  what is wrong with a starting position, what a line of the log says.

  One place, so that the same fact reads the same on every page and in both
  languages, and so that nothing the arbiter sees is an error code.
  """

  use Gettext, backend: AlnaslWeb.Gettext

  alias Alnasl.{Log, Position}

  # --- the connection ----------------------------------------------------------

  @doc "Why the pairings could not be fetched."
  def fetch_error(:not_configured),
    do: gettext("Set the results site and the tournament first (Setup).")

  def fetch_error(:unreachable),
    do: gettext("The results site cannot be reached. Is the network up?")

  def fetch_error(:not_found),
    do: gettext("The results site does not know this tournament. Has it been published?")

  def fetch_error(:not_json), do: gettext("That address answers, but not as a results site.")

  def fetch_error({:http, status}),
    do: gettext("The results site answered with an error (%{status}).", status: status)

  def fetch_error(_other), do: gettext("The pairings could not be fetched.")

  @doc "One step of \"Test connection\", in words: `{tone, sentence}`."
  def test_step(:server, :ok), do: {"ok", gettext("The results site answers.")}

  def test_step(:server, {:error, {:unreachable, reason}}),
    do: {"bad", gettext("The results site cannot be reached: %{why}", why: unreachable(reason))}

  def test_step(:server, {:error, {:http, status}}),
    do:
      {"bad",
       gettext(
         "The results site answers with an error of its own (%{status}). Try again in a moment.",
         status: status
       )}

  def test_step(:tournament, {:ok, %{name: name, rounds: rounds, boards: boards}}) do
    {"ok",
     gettext(
       "The tournament is there: %{name}, %{rounds} round(s) published, %{boards} board(s) in the latest.",
       name: name || "?",
       rounds: rounds,
       boards: boards
     )}
  end

  def test_step(:tournament, {:error, :no_slug}),
    do: {"bad", gettext("No tournament is filled in.")}

  def test_step(:tournament, {:error, :not_found}),
    do:
      {"bad",
       gettext(
         "The results site does not know this tournament. Check the name in the link; it must have been published at least once."
       )}

  def test_step(:tournament, {:error, :not_json}),
    do: {"bad", gettext("That address answers, but not as a results site. Check the address.")}

  def test_step(:tournament, {:error, reason}), do: {"bad", fetch_error(reason)}

  def test_step(:key, :ok), do: {"ok", gettext("The relay key is accepted for this tournament.")}

  def test_step(:key, {:error, :no_slug}),
    do: {"bad", gettext("No tournament is filled in.")}

  def test_step(:key, {:error, :no_key}),
    do:
      {"bad",
       gettext(
         "No relay key is filled in. An admin of the results site makes one for the tournament."
       )}

  def test_step(:key, {:error, :key_refused}),
    do: {"bad", gettext("The results site does not accept this relay key. Was it copied whole?")}

  def test_step(:key, {:error, :key_other_tournament}),
    do: {"bad", gettext("This relay key belongs to another tournament.")}

  def test_step(:key, {:error, :key_revoked}),
    do: {"bad", gettext("This relay key has been revoked. Ask for a new one.")}

  def test_step(:key, {:error, :rate_limited}),
    do:
      {"warn",
       gettext(
         "The results site asks to slow down. The key is probably fine; try again in a minute."
       )}

  def test_step(:key, {:error, :paused}),
    do:
      {"warn",
       gettext(
         "The results site has paused all sending for the moment. The key could not be tested."
       )}

  def test_step(:key, {:error, :not_found}),
    do: {"bad", gettext("The results site does not take live boards for this tournament.")}

  def test_step(:key, {:error, {:refused, code}}),
    do: {"bad", gettext("The results site refuses: %{code}.", code: code)}

  def test_step(_step, :skipped), do: {nil, gettext("Not tested: the step before it failed.")}
  def test_step(_step, {:error, _other}), do: {"bad", gettext("This step failed.")}

  def step_name(:server), do: gettext("Results site")
  def step_name(:tournament), do: gettext("Tournament")
  def step_name(:key), do: gettext("Relay key")

  defp unreachable(:econnrefused), do: gettext("nothing is listening at that address.")
  defp unreachable(:nxdomain), do: gettext("that name does not exist. Check the address.")
  defp unreachable(:timeout), do: gettext("no answer in time. Is the network up?")
  defp unreachable(:ehostunreach), do: gettext("there is no route to it. Is the network up?")
  defp unreachable(:enetunreach), do: gettext("there is no network.")
  defp unreachable(:closed), do: gettext("the connection was closed.")

  defp unreachable({:tls_alert, _alert}),
    do: gettext("the secure connection failed. https or http?")

  defp unreachable(_other), do: gettext("no connection.")

  @doc "Why the outbox is not sending, from its last error."
  def link_error(nil), do: nil

  # With several tournaments, whose refusal it is.
  def link_error({:tournament, name, reason}) when is_binary(name),
    do: name <> ": " <> link_error(reason)

  def link_error({:tournament, _unnamed, reason}), do: link_error(reason)

  def link_error({:unreachable, reason}),
    do: gettext("The results site cannot be reached: %{why}", why: unreachable(reason))

  def link_error(:rate_limited),
    do: gettext("The results site asks to slow down. Sending goes on by itself.")

  def link_error({:http, 503, "publishing_paused"}),
    do:
      gettext(
        "The results site has paused all sending. It goes on by itself when that is lifted."
      )

  def link_error({:http, status, _code}),
    do: gettext("The results site answers with an error of its own (%{status}).", status: status)

  def link_error({401, _code}),
    do: gettext("The results site does not accept the relay key. Check it in Setup.")

  def link_error({403, "relay_key_revoked"}),
    do: gettext("The relay key has been revoked. Ask for a new one and put it in Setup.")

  def link_error({403, "relay_key_wrong_tournament"}),
    do: gettext("The relay key belongs to another tournament. Check Setup.")

  def link_error({403, code}),
    do: gettext("The results site refuses what Alnasl sends: %{code}.", code: code || "?")

  def link_error({404, _code}),
    do: gettext("The results site does not know this tournament. Has it been published?")

  def link_error({:crash, _message}),
    do: gettext("Sending failed inside Alnasl. It is tried again.")

  def link_error(_other), do: gettext("Sending failed. It is tried again.")

  @doc "Why the server refused one message."
  def entry_error("invalid_moves"), do: gettext("The results site calls a move in it illegal.")

  def entry_error("moves_conflict"),
    do:
      gettext("The results site held other moves for this game. The game was sent again in full.")

  def entry_error("invalid_request"), do: gettext("The results site could not read it.")

  def entry_error("invalid_fen"),
    do: gettext("The results site does not accept the starting position.")

  def entry_error("fen_mismatch"), do: gettext("The position did not match the moves.")
  def entry_error("ply_mismatch"), do: gettext("The move count did not match the moves.")

  def entry_error("older_than_stored"),
    do: gettext("The results site already had more moves than this.")

  def entry_error("live_game_limit"),
    do:
      gettext(
        "The results site already shows as many live games as it allows for this tournament."
      )

  def entry_error("discarded_by_arbiter"), do: gettext("Discarded: it could not be sent.")
  def entry_error(nil), do: nil
  def entry_error(code), do: gettext("Refused: %{code}.", code: code)

  # --- a board -----------------------------------------------------------------

  @doc "What the state of a board means for the arbiter: `{headline, explanation}`."
  def state_help(:out_of_sync, :ambiguous),
    do:
      {gettext("More than one sequence of moves fits the board"),
       gettext(
         "Moves went by unseen and the board cannot say which they were. Pick the right ones below; Alnasl has kept following the game underneath."
       )}

  def state_help(:out_of_sync, {:out_of_turn, _move} = named),
    do:
      {alarm(named),
       gettext(
         "The board shows a legal move by the side that is not to move. Nothing was added to the game. Put the piece back and the board carries on by itself. If a move was made before it that the board did not see, add that move below."
       )}

  def state_help(:out_of_sync, {:not_there, %{square: square}} = named),
    do:
      {alarm(named),
       gettext(
         "That move is only possible if %{square} is empty, and the game takes the piece that was not detected there to be standing on it. Nothing was added to the game. If the game was in fact played without that piece, choose \"Played without this piece (odds)\" below; otherwise put the piece back.",
         square: Position.square_name(square)
       )}

  def state_help(:out_of_sync, {:illegal, %{why: why}} = named),
    do:
      {alarm(named),
       why(why) <>
         " " <>
         gettext(
           "Nothing was added to the game. Put the piece back and the board carries on by itself. If a move was made before it that the board did not see, add that move below."
         )}

  def state_help(state, {:half_made, _move} = half) when state in [:settling, :out_of_sync],
    do:
      {alarm(half),
       gettext("The move is legal, and is added to the game as soon as the other piece is done.")}

  def state_help(:out_of_sync, {:set_up_again, plies}),
    do:
      {gettext("The board is set up for a new game"),
       ngettext(
         "The pieces stand in the starting position, but this game already has a move. If a new game is starting on this board, start a new game below. If the pieces were knocked over, put the position back.",
         "The pieces stand in the starting position, but this game already has %{count} moves. If a new game is starting on this board, start a new game below. If the pieces were knocked over, put the position back.",
         plies
       )}

  def state_help(:out_of_sync, {:extra, %{square: square}} = named),
    do:
      {alarm(named),
       gettext(
         "Everything else stands as in the game. If there is a piece on %{square}, take it off. If there is none, the board reads one that is not there: lift the pieces around it and set them down again. The board carries on by itself once it is gone.",
         square: Position.square_name(square)
       )}

  def state_help(:out_of_sync, :piece_missing),
    do:
      {gettext("A piece is missing from the board"),
       gettext(
         "A piece has been off its square for a long time. If it is put back, the board carries on by itself."
       )}

  def state_help(:out_of_sync, :search_gave_up),
    do:
      {gettext("The board cannot be explained"),
       gettext(
         "The search for the moves that lead to this position took too long and was stopped. Use the tools below."
       )}

  def state_help(:out_of_sync, _other),
    do:
      {gettext("The board does not match the game"),
       gettext(
         "No legal moves lead from the last certain position to what the board reads now. Nothing is being sent for this board. If the pieces are put right it carries on by itself; otherwise use the tools below."
       )}

  def state_help(:no_signal, _detail),
    do:
      {gettext("The board does not answer"),
       gettext(
         "Check the cable and the power. The game is kept; when the board is back the moves made meanwhile are looked for."
       )}

  def state_help(:recovered, _detail),
    do:
      {gettext("Moves were reconstructed"),
       gettext(
         "The last moves were not seen one by one; they were worked out from the position. Orange: only one line of moves fits. Red: more than one did, and Alnasl took one - check those against a scoresheet."
       )}

  def state_help(:clock_alarm, side),
    do:
      {clock_alarm(side),
       gettext(
         "The pieces are being followed, but the clock times of the moves are the wrong way round. Stop the clock, set it down with White's display toward White (to the right of the board, lever up on White's side) and start it again. This goes away by itself once the clock is right."
       )}

  def state_help(:clock_lost, _detail),
    do:
      {gettext("The clock does not answer"),
       gettext(
         "The clock was there and has gone quiet: unplugged, switched off, or its battery. The moves are still followed, without their times. Check the clock's cable to the board and its power; this goes away by itself when it answers again."
       )}

  def state_help(:wrong_start, _detail),
    do:
      {gettext("Wrong start position"),
       gettext(
         "The pieces are not set up as the game starts: what is wrong is listed below. No game begins from them. Put them right and the first move starts the game, with the clock running or not. If this position is meant, an arbiter can start the game from it."
       )}

  # A game that starts from a position of its own: that position is not
  # "the starting position".
  def state_help(:waiting_start, {:own_start, :not_start}),
    do:
      {gettext("Waiting for the position this game starts from"),
       gettext("The board does not show the position this game starts from.")}

  def state_help(:waiting_start, {:own_start, _detail}),
    do:
      {gettext("Ready"),
       gettext(
         "The position this game starts from is on the board. The first move starts the game."
       )}

  def state_help(:waiting_start, :not_start),
    do:
      {gettext("Waiting for the starting position"),
       gettext("The board does not show the starting position of this game.")}

  def state_help(:waiting_start, _detail),
    do:
      {gettext("Ready"),
       gettext("The starting position is on the board. The first move starts the game.")}

  def state_help(:settling, {:gesture, result}),
    do:
      {gettext("The kings are in the centre"),
       gettext("The players signal a result: %{result}. Confirm it below.", result: result)}

  def state_help(:settling, :clearing),
    do:
      {gettext("The board is being cleared"),
       gettext(
         "The game ends with its last move: what the pieces do after it is not added. Set the result below. If the game is in fact still going on, put the position back, or add the move by hand."
       )}

  def state_help(:settling, :analysis),
    do:
      {gettext("The board no longer follows the game - did it end?"),
       gettext(
         "The board went back before moves the clock was pressed for, and nobody pressed it since: the game being gone over, by the look of it. The moves stand as they were pressed for, and nothing the board shows now is added. Set the result below; if the game ended earlier, pick its last move in the list first. If the game is in fact still going on, put the position back and press the clock."
       )}

  def state_help(:settling, _detail),
    do: {gettext("A hand is over the board"), gettext("The position is not a finished move yet.")}

  def state_help(:finished, _detail),
    do: {gettext("The game is over"), gettext("The board is no longer followed.")}

  def state_help(:unlinked, _detail),
    do:
      {gettext("No board is feeding this game"),
       gettext("Link a board to it on the Boards page.")}

  def state_help(_state, _detail), do: {nil, nil}

  @doc """
  What a board plainly shows that is not a move of the game, in one line:
  "Black moved (Nc6), but it is White's turn", "A move that is not legal:
  white bishop c1-g5". `nil` for an alarm that has no such name.
  """
  def alarm({:out_of_turn, %{colour: :b, san: san}}),
    do: gettext("Black moved (%{move}), but it is White's turn", move: san)

  def alarm({:out_of_turn, %{san: san}}),
    do: gettext("White moved (%{move}), but it is Black's turn", move: san)

  def alarm({:illegal, %{piece: piece, from: from, to: to}}),
    do:
      gettext("A move that is not legal: %{piece} %{from}-%{to}",
        piece: piece(piece),
        from: Position.square_name(from),
        to: Position.square_name(to)
      )

  def alarm({:half_made, %{kind: :ep, other: other}}),
    do:
      gettext("En passant: the pawn on %{square} is still to be taken off",
        square: Position.square_name(other)
      )

  def alarm({:half_made, %{other: other}}),
    do:
      gettext("Castling: the rook on %{square} is still to move",
        square: Position.square_name(other)
      )

  def alarm({:set_up_again, _plies}), do: gettext("The board is set up for a new game")

  def alarm({:not_there, %{square: square, piece: {_colour, kind}, san: san}}),
    do:
      gettext("%{move} needs %{square} empty, where the %{piece} is assumed",
        move: san,
        square: Position.square_name(square),
        piece: kind(kind)
      )

  def alarm({:extra, %{square: square, piece: {:w, kind}}}),
    do:
      gettext("White %{piece} read on %{square}, which the game does not have",
        piece: kind(kind),
        square: Position.square_name(square)
      )

  def alarm({:extra, %{square: square, piece: {_black, kind}}}),
    do:
      gettext("Black %{piece} read on %{square}, which the game does not have",
        piece: kind(kind),
        square: Position.square_name(square)
      )

  def alarm(_other), do: nil

  @doc "A piece lifted and put back at one move, once or many times (`Alnasl.Touches.gather/1`)."
  def touches(%{count: 1, first: event}), do: log(event)

  def touches(%{first: event} = touch) do
    d = Alnasl.Log.data(event)

    facts = [
      piece: String.capitalize(touched(d["colour"], d["piece"])),
      square: d["square"],
      times: touch.count,
      from: time(event.at),
      to: time(touch.last.at),
      seconds: max(1, round(touch.ms / 1000)),
      move: d["move"]
    ]

    case d["turn"] do
      "b" ->
        gettext(
          "%{piece} on %{square} lifted and put back %{times} times (%{from} to %{to}, longest %{seconds} s). Move %{move}, Black to move.",
          facts
        )

      _white ->
        gettext(
          "%{piece} on %{square} lifted and put back %{times} times (%{from} to %{to}, longest %{seconds} s). Move %{move}, White to move.",
          facts
        )
    end
  end

  @doc "Why a move is not legal, as a sentence."
  def why(:blocked), do: gettext("Something stands in its way.")
  def why(:own_piece), do: gettext("A piece of its own side stands there.")
  def why(:check), do: gettext("It leaves its own king in check.")
  def why("blocked"), do: why(:blocked)
  def why("own_piece"), do: why(:own_piece)
  def why("check"), do: why(:check)
  def why(_shape), do: gettext("That piece does not move like that.")

  @doc "A finding of the start-position check, in pieces and squares."
  def problem(:turned),
    do:
      gettext(
        "The board seems to be turned round (White's pieces at the far end). The squares below are named as if it were turned back:"
      )

  def problem({:swapped, a, sq_a, b, sq_b}) do
    gettext("%{a} and %{b} are swapped (%{sq_a}, %{sq_b})",
      a: piece(a),
      b: piece(b),
      sq_a: Position.square_name(sq_a),
      sq_b: Position.square_name(sq_b)
    )
  end

  def problem({:wrong, square, expected, nil}),
    do:
      gettext("%{square}: %{piece} is missing",
        square: Position.square_name(square),
        piece: piece(expected)
      )

  def problem({:wrong, square, nil, seen}),
    do:
      gettext("%{square}: %{piece} should not be there",
        square: Position.square_name(square),
        piece: piece(seen)
      )

  def problem({:wrong, square, expected, seen}) do
    gettext("%{square}: %{seen} instead of %{expected}",
      square: Position.square_name(square),
      seen: piece(seen),
      expected: piece(expected)
    )
  end

  @doc "The clock alarm - a clock running on the wrong side from the starting position - in words."
  def clock_alarm(:white),
    do: gettext("White's clock is running and Black has not moved")

  def clock_alarm(_black),
    do: gettext("Black's clock is running and White has not moved")

  @doc """
  A square whose sensor the tracker has stopped believing: the warning that
  stays for the rest of the game, since nobody mends a board mid-round.
  """
  def dead(square),
    do: gettext("Square %{square} seems dead", square: Position.square_name(square))

  @doc """
  A piece the board reads that cannot be there (`{square, piece}`): the
  game goes on without it, for as long as it is read.
  """
  def phantom({square, {_colour, kind}}),
    do:
      gettext("Ghost %{piece} on %{square}, check this board",
        piece: kind(kind),
        square: Position.square_name(square)
      )

  @doc """
  A piece the board does not show, taken to stand where it stood
  (`{square, piece}`): the warning that stays for as long as that lasts.
  """
  def unseen({square, {:w, kind}, read}),
    do:
      gettext("White %{piece} read on %{read}, taken to stand on %{square}",
        piece: kind(kind),
        read: Position.square_name(read),
        square: Position.square_name(square)
      )

  def unseen({square, {_black, kind}, read}),
    do:
      gettext("Black %{piece} read on %{read}, taken to stand on %{square}",
        piece: kind(kind),
        read: Position.square_name(read),
        square: Position.square_name(square)
      )

  def unseen({square, {:w, kind}}),
    do:
      gettext("White %{piece} not seen on %{square}",
        piece: kind(kind),
        square: Position.square_name(square)
      )

  def unseen({square, {_black, kind}}),
    do:
      gettext("Black %{piece} not seen on %{square}",
        piece: kind(kind),
        square: Position.square_name(square)
      )

  @doc """
  A piece missing from the start, followed as if it stood there
  (`%{square, piece, ack}`): "b2 pawn not detected; assumed to be there".
  """
  def missing(%{square: square, piece: {_colour, kind}}),
    do:
      gettext("%{square} %{piece} not detected; assumed to be there",
        square: Position.square_name(square),
        piece: kind(kind)
      )

  @doc """
  A piece the board reads as another piece of its colour, the game keeping
  the one it has (`{square, piece, read}`): said for as long as it lasts,
  so that whoever looks knows the board, not the game, has it wrong.
  """
  def confused({square, {:w, kind}, {_white, read}}),
    do:
      gettext("White %{piece} on %{square} reads as a %{read}",
        piece: kind(kind),
        read: kind(read),
        square: Position.square_name(square)
      )

  def confused({square, {_black, kind}, {_, read}}),
    do:
      gettext("Black %{piece} on %{square} reads as a %{read}",
        piece: kind(kind),
        read: kind(read),
        square: Position.square_name(square)
      )

  def piece({:w, kind}), do: gettext("white %{piece}", piece: kind(kind))
  def piece({:b, kind}), do: gettext("black %{piece}", piece: kind(kind))

  # `piece/1` for a piece as the log keeps it: two letters.
  defp touched("b", letter), do: gettext("black %{piece}", piece: kind(letter))
  defp touched(_white, letter), do: gettext("white %{piece}", piece: kind(letter))

  defp kind(:k), do: gettext("king")
  defp kind(:q), do: gettext("queen")
  defp kind(:r), do: gettext("rook")
  defp kind(:b), do: gettext("bishop")
  defp kind(:n), do: gettext("knight")
  defp kind(:p), do: gettext("pawn")
  defp kind(text) when text in ~w(k q r b n p), do: kind(String.to_existing_atom(text))
  defp kind(_other), do: gettext("piece")

  @doc """
  How many moves of a game carry a mark, in words: "3 moves reconstructed",
  "1 move guessed".
  """
  def marks(:recovered, count),
    do: ngettext("%{count} move reconstructed", "%{count} moves reconstructed", count)

  def marks(:guessed, count),
    do: ngettext("%{count} move guessed", "%{count} moves guessed", count)

  def marks(:memory, count),
    do:
      ngettext(
        "%{count} move from the board's memory",
        "%{count} moves from the board's memory",
        count
      )

  @doc "Why a board's memory was offered to the arbiter rather than added (`Alnasl.MemoryDrafts`)."
  def draft_title("conflict"), do: gettext("The board remembers this game differently")
  def draft_title("earlier_game"), do: gettext("The board remembers more of this game")

  def draft_title("ambiguous"),
    do: gettext("The board remembers more moves, but it is not sure of which game")

  def draft_title(_unknown_start), do: gettext("The board remembers a game Alnasl cannot place")

  @doc "What a draft says, in a sentence for the arbiter."
  def draft_text(%{reason: "conflict", from_ply: from}),
    do:
      gettext(
        "Its own memory, read back when it came back, goes another way from %{move} on. The game here is unchanged until you choose.",
        move: move_number(from + 1)
      )

  def draft_text(%{reason: "earlier_game"}),
    do:
      gettext(
        "The pieces were set up again since, but an older game in its memory goes on from where this one stands. It may be this game, or one played before it with the same opening."
      )

  def draft_text(%{reason: "ambiguous"}),
    do:
      gettext(
        "Its memory has more than one game that begins like this one, and the newest goes on from where this one stands. The game here is unchanged until you choose."
      )

  def draft_text(_unknown_start),
    do:
      gettext(
        "Its memory does not show the position this game began from, but it has a game from the starting position. Using it replaces the moves here."
      )

  @doc "The moves a draft would put in the game, numbered."
  def draft_moves(%{moves: []}), do: gettext("No moves after the point where they part.")

  def draft_moves(%{moves: moves, from_ply: from}) do
    moves
    |> Enum.with_index(from + 1)
    |> Enum.map_join(" ", fn {san, ply} ->
      cond do
        rem(ply, 2) == 1 -> "#{div(ply + 1, 2)}. #{san}"
        ply == from + 1 -> "#{div(ply, 2)}... #{san}"
        true -> san
      end
    end)
  end

  # "12." for White's twelfth move, "12..." for Black's (`ply` 1-based).
  defp move_number(ply) when rem(ply, 2) == 1, do: "#{div(ply + 1, 2)}."
  defp move_number(ply), do: "#{div(ply, 2)}..."

  @doc """
  A move that was read as another and rewritten, in a sentence: "3. d3 was
  read; the board now says it was 3. d4". `number` is the ply (1-based).
  """
  def read_as(number, read, now) do
    move = "#{div(number + 1, 2)}#{if rem(number, 2) == 1, do: ".", else: "..."}"

    gettext("%{move} %{read} was read; the board now says it was %{move} %{now}",
      move: move,
      read: read,
      now: now
    )
  end

  @doc "A flag on a move, as the small word shown beside it."
  def flag(:recovered), do: gettext("reconstructed")
  def flag(:guessed), do: gettext("guessed")
  def flag(:rewritten), do: gettext("rewritten")
  def flag(:alone), do: gettext("one line found")
  def flag(:long_gap), do: gettext("after a gap in contact")
  def flag(:assumed), do: gettext("queen assumed")
  def flag(:unseen), do: gettext("a piece not seen")
  def flag(:arbiter), do: gettext("by hand")
  def flag(:imported), do: gettext("from PGN")
  def flag(:capture), do: gettext("from the box's recording")
  def flag(:memory), do: gettext("from its memory")
  def flag(:took_unseen), do: gettext("took a piece not detected: check")
  def flag(:as_if_empty), do: gettext("or a move to an empty square")
  def flag(other), do: to_string(other)

  def driver("simulator"), do: gettext("Simulator")
  def driver("replay"), do: gettext("Replay of a capture")
  def driver("dgt_serial"), do: gettext("Electronic board, serial")
  def driver("dgt_bus"), do: gettext("Electronic board on a loop")
  def driver("remote"), do: gettext("Electronic board, through a bridge")
  def driver(other), do: other

  # --- the log -----------------------------------------------------------------

  defp history_reason("game_does_not_replay"), do: gettext("the game does not replay")
  defp history_reason("no_anchor"), do: gettext("it shows nowhere the game has been")
  defp history_reason("not_a_history"), do: gettext("it is not a memory")
  defp history_reason(other), do: to_string(other)

  defp capture_reason("no_capture"), do: gettext("nothing was recorded")
  defp capture_reason("no_start"), do: gettext("no starting position was recorded")
  defp capture_reason("no_moves"), do: gettext("no moves were recorded after it")
  defp capture_reason("does_not_reach"), do: gettext("it does not end where the board stands")

  defp capture_reason("goes_back"), do: gettext("it goes back to an earlier position")

  defp capture_reason(other), do: to_string(other)

  @doc "Why a LiveChess board is on no pairing (`Alnasl.LiveChessMatch`)."
  def livechess_why(why) when is_atom(why) and why != nil, do: livechess_why(Atom.to_string(why))

  def livechess_why("none"), do: gettext("no pairing of the round has these players")

  def livechess_why("ambiguous"),
    do: gettext("more than one pairing of the round has these players")

  def livechess_why("claimed"), do: gettext("another LiveChess game has the same players")
  def livechess_why("taken"), do: gettext("another board plays that pairing")
  def livechess_why("no_pairings"), do: gettext("the round has no pairings yet")
  def livechess_why(other), do: to_string(other)

  @doc "Who forfeited, as LiveChess says it."
  def forfeit_side("white"), do: gettext("White")
  def forfeit_side("black"), do: gettext("Black")
  def forfeit_side("both"), do: gettext("both players")
  def forfeit_side(other), do: to_string(other)

  @doc "A line of the log as a sentence."
  def log(%Log.Event{kind: kind} = event), do: log(kind, Log.data(event))

  defp log("board.added", d), do: gettext("Board \"%{name}\" added.", name: d["name"])
  defp log("board.removed", d), do: gettext("Board \"%{name}\" removed.", name: d["name"])
  defp log("board.connected", _d), do: gettext("The board answers.")
  defp log("board.disconnected", _d), do: gettext("The board stopped answering.")

  defp log("board.history_merged", d),
    do:
      ngettext(
        "%{count} move read back from the board's own memory and added to the game: %{moves}",
        "%{count} moves read back from the board's own memory and added to the game: %{moves}",
        d["count"] || 0,
        moves: Enum.join(d["moves"] || [], " ")
      )

  defp log("board.history_draft", _d),
    do:
      gettext(
        "The board's own memory has another version of this game. It waits on the game page for the arbiter."
      )

  defp log("board.history_confirmed", d),
    do:
      ngettext(
        "The board's own memory confirms %{count} move that was guessed. It was right, and the mark is gone.",
        "The board's own memory confirms %{count} moves that were guessed. They were right, and the marks are gone.",
        d["count"] || 0
      )

  defp log("board.history_matches", _d),
    do: gettext("The board's own memory matches the game.")

  defp log("board.history_unmatched", d),
    do:
      gettext("The board's own memory could not be held up against the game (%{reason}).",
        reason: history_reason(d["reason"])
      )

  defp log("board.history_waiting", _d),
    do:
      gettext(
        "The game has moved on while the board was away. Waiting for the board's own memory before guessing."
      )

  defp log("board.history_late", _d),
    do:
      gettext(
        "The board's own memory did not come in time. The missed moves were worked out from the board instead."
      )

  defp log("board.history_failed", d),
    do: gettext("The board's own memory could not be read: %{reason}", reason: d["reason"])

  defp log("board.history_recovered", d),
    do:
      ngettext(
        "%{count} move read back from the box's own recording of this board, from the starting position on. The game is whole again and sent that way.",
        "%{count} moves read back from the box's own recording of this board, from the starting position on. The game is whole again and sent that way.",
        d["count"] || 0
      )

  defp log("board.history_recovery_failed", d),
    do:
      gettext("The box's own recording of this board could not put the game back (%{reason}).",
        reason: capture_reason(d["reason"])
      )

  defp log("draft.accepted", _d),
    do: gettext("Arbiter in Alnasl: the board's version of the game from its memory was used.")

  defp log("draft.dismissed", _d),
    do:
      gettext("Arbiter in Alnasl: the board's version of the game from its memory was set aside.")

  defp log("board.driver_failed", d),
    do: gettext("The board could not be opened: %{reason}", reason: d["reason"])

  defp log("board.linked", d),
    do: gettext("\"%{name}\" linked to this board of the round.", name: d["name"])

  defp log("board.unlinked", d), do: gettext("\"%{name}\" unlinked.", name: d["name"])

  defp log("board.moved", d),
    do: gettext("The game moved from \"%{from}\" to \"%{to}\".", from: d["from"], to: d["to"])

  defp log("tournament.broadcast_delay", %{"seconds" => 0} = d),
    do:
      gettext("Broadcast delay switched off (live) for %{tournament}.",
        tournament: d["tournament"] || ""
      )

  defp log("tournament.broadcast_delay", d),
    do:
      gettext("Broadcast delay set to %{n} minutes for %{tournament}.",
        n: Alnasl.BroadcastDelay.minutes(d["seconds"] || 0),
        tournament: d["tournament"] || ""
      )

  defp log("board.flipped", %{"flipped" => true, "auto" => true}),
    do: gettext("The board is plugged in turned round; it is read the other way up.")

  defp log("board.flipped", %{"flipped" => false, "auto" => true}),
    do: gettext("The board is the right way round again.")

  defp log("board.flipped", _d), do: gettext("The board was turned round by hand.")

  defp log("board.out_of_sync", _d),
    do: gettext("Out of sync: the board does not match the game.")

  defp log("board.resumed", _d), do: gettext("Back in sync.")

  defp log("result.official", d),
    do:
      gettext("OpenPairings has the result %{result}: the game is closed with it.",
        result: d["result"]
      )

  defp log("result.official_early", d),
    do:
      gettext(
        "OpenPairings has the result %{result}, and the game was closed with it - while moves were still being made on the board. Check that it is the right board.",
        result: d["result"]
      )

  defp log("result.official_removed", d),
    do:
      gettext(
        "The result %{result} was taken away in OpenPairings: the game is open again, as it was. Nothing is added until a move is pressed for.",
        result: d["result"]
      )

  defp log("board.left_game", _d),
    do:
      gettext(
        "The board no longer follows the game: it went back before moves the clock was pressed for. The game was gone over, or it is not over - the moves stand, and nothing more is added."
      )

  defp log("move.out_of_turn", %{"colour" => "b"} = d),
    do:
      gettext(
        "Out of turn: Black moved %{move} (%{from}-%{to}) with White to move. Not added to the game.",
        move: d["move"],
        from: d["from"],
        to: d["to"]
      )

  defp log("move.out_of_turn", d),
    do:
      gettext(
        "Out of turn: White moved %{move} (%{from}-%{to}) with Black to move. Not added to the game.",
        move: d["move"],
        from: d["from"],
        to: d["to"]
      )

  defp log("move.illegal", %{"colour" => "w"} = d),
    do:
      gettext("Not a legal move: white %{piece} %{from}-%{to}. %{why} Not added to the game.",
        piece: kind(d["piece"]),
        from: d["from"],
        to: d["to"],
        why: why(d["why"])
      )

  defp log("move.illegal", d),
    do:
      gettext("Not a legal move: black %{piece} %{from}-%{to}. %{why} Not added to the game.",
        piece: kind(d["piece"]),
        from: d["from"],
        to: d["to"],
        why: why(d["why"])
      )

  defp log("move.recovered", d),
    do: gettext("Reconstructed, not seen one by one (one line fits): %{moves}", moves: moves(d))

  defp log("move.rewritten", %{"read" => read, "now" => now, "ply" => ply} = d)
       when is_binary(read) and is_integer(ply) do
    number = "#{div(ply + 1, 2)}#{if rem(ply, 2) == 1, do: ".", else: "..."}"

    if d["sure"],
      do:
        gettext(
          "%{number} %{read} was read; the board now says it was %{number} %{now}. The game from there: %{moves}",
          number: number,
          read: read,
          now: now,
          moves: moves(d)
        ),
      else:
        gettext(
          "%{number} %{read} was read; Alnasl now takes it to have been %{number} %{now} - a guess. The game from there: %{moves}",
          number: number,
          read: read,
          now: now,
          moves: moves(d)
        )
  end

  defp log("move.rewritten", d),
    do: gettext("A move that was read wrong was put right: %{moves}", moves: moves(d))

  defp log("move.guessed", d),
    do:
      gettext("Guessed: more than one line of moves fits, this one was taken: %{moves}",
        moves: moves(d)
      )

  defp log("move.assumed", d),
    do: gettext("Promotion piece not seen, a queen assumed: %{moves}", moves: moves(d))

  defp log("square.dead", d),
    do:
      gettext(
        "Square %{square} has stopped reading what stands on it. It is not read any more: what the game puts there is taken to be there. Check the board after the game.",
        square: d["square"]
      )

  defp log("piece.phantom", d),
    do:
      gettext(
        "The board reads a %{piece} on %{square} that cannot be there. It is ignored and the game goes on without it. Check the board.",
        piece: touched(d["colour"], d["piece"]),
        square: d["square"]
      )

  defp log("piece.phantom_gone", _d),
    do: gettext("The ghost piece is gone: every square is read again.")

  defp log("piece.extra", d),
    do:
      gettext(
        "The board reads a %{piece} on %{square} that the game does not have. Nothing is added until it is gone.",
        piece: touched(d["colour"], d["piece"]),
        square: d["square"]
      )

  defp log("piece.unseen", %{"read" => read} = d) when is_binary(read),
    do:
      gettext(
        "A %{piece} reads on %{read} and stands on %{square}: set down between the two. The moves are followed with it on %{square}.",
        piece: kind(d["piece"]),
        read: read,
        square: d["square"]
      )

  defp log("piece.unseen", %{"colour" => "w"} = d),
    do:
      gettext(
        "White %{piece} is gone from %{square} and the game goes on: taken to stand there unseen.",
        piece: kind(d["piece"]),
        square: d["square"]
      )

  defp log("piece.unseen", d),
    do:
      gettext(
        "Black %{piece} is gone from %{square} and the game goes on: taken to stand there unseen.",
        piece: kind(d["piece"]),
        square: d["square"]
      )

  defp log("piece.missing", d),
    do:
      gettext(
        "%{square} %{piece} not detected at the start; the game went on, so it is assumed to be there.",
        piece: kind(d["piece"]),
        square: d["square"]
      )

  defp log("move.not_there", d),
    do:
      gettext(
        "%{move} is only possible with %{square} empty, where the %{piece} not detected is assumed. Nothing added; the arbiter decides.",
        move: d["move"],
        piece: kind(d["piece"]),
        square: d["square"]
      )

  defp log("repair.missing_ack", d),
    do:
      gettext("Arbiter in Alnasl: %{squares} not detected, the game goes on as if there.",
        squares: d["squares"]
      )

  defp log("repair.play_without", d),
    do:
      gettext(
        "Arbiter in Alnasl: the game was played without %{squares} (odds); it starts from %{fen}.",
        squares: d["squares"],
        fen: d["fen"]
      )

  defp log("touch.put_back", d) do
    facts = [
      piece: String.capitalize(touched(d["colour"], d["piece"])),
      square: d["square"],
      seconds: max(1, round((d["ms"] || 0) / 1000)),
      move: d["move"]
    ]

    case d["turn"] do
      "b" ->
        gettext(
          "%{piece} on %{square} lifted and put back (%{seconds} s). Move %{move}, Black to move.",
          facts
        )

      _white ->
        gettext(
          "%{piece} on %{square} lifted and put back (%{seconds} s). Move %{move}, White to move.",
          facts
        )
    end
  end

  defp log("board.left_from_before", d),
    do:
      gettext(
        "The pieces still stand from the game before this one (round %{round}). This game starts when they have been set up again.",
        round: d["round"]
      )

  defp log("move.half_made", %{"kind" => "ep"} = d),
    do: gettext("En passant: the pawn on %{square} is still to be taken off", square: d["square"])

  defp log("move.half_made", d),
    do: gettext("Castling: the rook on %{square} is still to move", square: d["square"])

  defp log("piece.accounted", _d),
    do: gettext("The piece that was not seen is accounted for.")

  defp log("move.corrected", %{"reason" => "takeback"}),
    do: gettext("A move was taken back on the board.")

  defp log("move.corrected", %{"reason" => "promotion"} = d),
    do: gettext("The promotion piece was put on the board: %{moves}", moves: moves(d))

  defp log("move.corrected", %{"reason" => "cleared"}),
    do:
      gettext(
        "The last move, never pressed for, was the first piece of the board being cleared: it came off again."
      )

  defp log("move.corrected", d),
    do: gettext("The last move was replaced: %{moves}", moves: moves(d))

  defp log("clock.move_missing", d),
    do:
      gettext("The clock was pressed %{presses} times for %{plies} moves: a move may be missing.",
        presses: d["presses"],
        plies: d["plies"]
      )

  defp log("clock.wrong_side", %{"side" => "white"}),
    do:
      gettext(
        "Clock alarm: White's clock is running from the starting position. The clock is turned round or was started the wrong way."
      )

  defp log("clock.wrong_side", _d),
    do:
      gettext(
        "Clock alarm: Black's clock is running from the starting position. The clock is turned round or was started the wrong way."
      )

  defp log("clock.side_ok", _d), do: gettext("The clock is the right way again.")

  defp log("clock.against_pattern", _d),
    do:
      gettext(
        "This clock stands the other way from the rest of the hall. The box follows the clock; check that it is meant to."
      )

  defp log("repair.missing_dismissed", _d),
    do: gettext("Arbiter in Alnasl: the moves are complete, no move is missing.")

  defp log("repair.clock_turned", _d),
    do: gettext("Arbiter in Alnasl: the clock is read the other way round from now on.")

  defp log("game.caught_up", d),
    do:
      ngettext(
        "The clock started a game already under way: %{count} move was caught up from the board's memory.",
        "The clock started a game already under way: %{count} moves were caught up from the board's memory.",
        d["count"] || 0
      )

  defp log("game.wrong_start", _d),
    do:
      gettext(
        "The pieces are not set up as the game starts. The box does not begin the game from them: put them right, or start from this position on the board page."
      )

  defp log("game.start_put_right", _d),
    do: gettext("The pieces are put right: the first move starts the game.")

  defp log("game.start_repaired", _d),
    do:
      gettext(
        "This game had a starting position set up wrong (taken from the board by an earlier version), and no moves: it starts from the normal starting position again."
      )

  defp log("repair.start_here", d),
    do:
      gettext("Arbiter in Alnasl: the game starts from the position on the board: %{fen}",
        fen: d["fen"]
      )

  defp log("game.from_board", d),
    do:
      gettext("The clock started the game from the position on the board: %{fen}",
        fen: d["fen"]
      )

  defp log("game.started_without_clock", %{"at" => at}) when is_binary(at),
    do:
      gettext("No clock on this board: the game started at the round's start time, %{at}.",
        at: String.slice(at, 0, 16) |> String.replace("T", " ")
      )

  defp log("game.started_without_clock", _d),
    do: gettext("No clock on this board: the game started without one.")

  defp log("clock.turned_round", d),
    do:
      gettext(
        "The clock stands the other way round: its times are read the other way from now on, and those of the moves from move %{ply} on are swapped.",
        ply: d["from"]
      )

  defp log("result.suggested", %{"why" => "livechess"} = d),
    do: gettext("LiveChess says the game ended %{result}.", result: d["result"])

  defp log("livechess.placed", d),
    do:
      gettext("%{name} plays board %{board} of %{tournament}: its players are that pairing's.",
        name: d["name"],
        board: d["board"],
        tournament: d["tournament"]
      )

  defp log("livechess.chosen", d),
    do: gettext("%{name} put on board %{board} by hand.", name: d["name"], board: d["board"])

  defp log("livechess.reversed", d),
    do:
      gettext(
        "%{name}: LiveChess has the players of board %{board} with the colours the other way round.",
        name: d["name"],
        board: d["board"]
      )

  defp log("livechess.unplaced", d),
    do:
      gettext("%{name} is on no pairing: %{why}.",
        name: d["name"],
        why: livechess_why(d["why"])
      )

  defp log("livechess.forfeit", d),
    do: gettext("LiveChess says: forfeit (%{side}).", side: forfeit_side(d["side"]))

  defp log("result.suggested", %{"why" => "gesture"} = d),
    do: gettext("The kings are in the centre: %{result}?", result: d["result"])

  defp log("result.suggested", d),
    do: gettext("The position is decided: %{result}?", result: d["result"])

  defp log("result.set", %{"result" => "*"}),
    do: gettext("The game was closed without a result.")

  defp log("result.set", %{"by" => "board"} = d),
    do: gettext("Result %{result}, from the position.", result: d["result"])

  defp log("result.set", %{"by" => "openpairings"} = d),
    do: gettext("Result %{result}, set by the arbiter in OpenPairings.", result: d["result"])

  defp log("result.set", d),
    do: gettext("Result %{result}, set by the arbiter in Alnasl.", result: d["result"])

  defp log("result.reopened", _d), do: gettext("The game was reopened by the arbiter in Alnasl.")

  defp log("game.new", %{"by" => "pieces"} = d),
    do: gettext("The pieces are set up again: game %{n} on this board begins.", n: d["game"])

  defp log("game.new", %{"kind" => "replace"} = d),
    do:
      gettext(
        "Arbiter in Alnasl: a new game on this board, game %{n}. It is the game of the pairing: the one before it stays in Alnasl.",
        n: d["game"]
      )

  defp log("game.new", %{"kind" => "extra"} = d),
    do:
      gettext(
        "Arbiter in Alnasl: an extra game on this board, game %{n}. It stays in Alnasl.",
        n: d["game"]
      )

  defp log("game.new", d),
    do: gettext("Arbiter in Alnasl: a new game on this board, game %{n}.", n: d["game"])

  defp log("game.switched", d),
    do:
      gettext(
        "Game %{n} on this board is the one that leaves Alnasl now, in place of the game before it.",
        n: d["game"]
      )

  defp log("repair.undo", d),
    do: gettext("Arbiter in Alnasl: last move (%{move}) taken back.", move: d["move"] || "-")

  defp log("repair.ended_here", d),
    do:
      ngettext(
        "Arbiter in Alnasl: the game ended after ply %{keep}; the move after it was taken off.",
        "Arbiter in Alnasl: the game ended after ply %{keep}; the %{count} moves after it were taken off.",
        d["removed"] || 0,
        keep: d["keep"]
      )

  defp log("repair.put_back", d),
    do:
      ngettext(
        "Arbiter in Alnasl: the move taken off was put back.",
        "Arbiter in Alnasl: the %{count} moves taken off were put back.",
        d["moves"] || 0
      )

  defp log("repair.append", d),
    do: gettext("Arbiter in Alnasl: moves typed in: %{moves}", moves: moves(d))

  defp log("repair.edit", d),
    do:
      gettext("Arbiter in Alnasl: move %{ply} changed to %{move}.",
        ply: d["ply"],
        move: d["move"]
      )

  defp log("repair.set_fen", _d), do: gettext("Arbiter in Alnasl: a position was set by hand.")

  defp log("repair.resync", %{"outcome" => "accepted"} = d),
    do:
      gettext("Arbiter in Alnasl: \"the board is right\" - found and added %{moves}",
        moves: moves(d)
      )

  defp log("repair.resync", %{"outcome" => "guessed"} = d),
    do:
      gettext(
        "Arbiter in Alnasl: \"the board is right\" - several lines fit, %{moves} was taken",
        moves: moves(d)
      )

  defp log("repair.resync", %{"outcome" => "rejected"} = d),
    do:
      gettext(
        "Arbiter in Alnasl: \"the board is right\" - only the moves just taken back fit (%{moves}); not put back.",
        moves: moves(d)
      )

  defp log("repair.resync", _d),
    do: gettext("Arbiter in Alnasl: \"the board is right\" - nothing was found.")

  defp log("repair.choose", d),
    do: gettext("Arbiter in Alnasl: said which moves were played: %{moves}", moves: moves(d))

  defp log("repair.paused", _d), do: gettext("Arbiter in Alnasl: sending paused for this board.")

  defp log("repair.resumed", _d),
    do: gettext("Arbiter in Alnasl: sending resumed for this board.")

  defp log("pgn.attached", d),
    do:
      gettext("Arbiter in Alnasl: a game of %{moves} moves attached from a PGN.",
        moves: d["moves"]
      )

  defp log("outbox.offline", _d),
    do: gettext("No connection to the results site. Moves are kept.")

  defp log("outbox.online", _d), do: gettext("The results site is back. Sending what was kept.")

  defp log("outbox.blocked", _d),
    do: gettext("The results site refuses what Alnasl sends. Check the relay key.")

  defp log("outbox.conflict", _d),
    do: gettext("The results site held other moves for this game; it was sent again in full.")

  defp log("outbox.live_game_limit", _d),
    do:
      gettext(
        "The results site shows no more live games for this tournament; this game is tried again with its next move."
      )

  defp log("outbox.not_shown", _d),
    do:
      gettext(
        "The results page does not show this board. Its moves are kept until it does; the other boards go on."
      )

  defp log("outbox.discarded", d),
    do:
      gettext("%{n} moves that could not be sent were discarded.",
        n: d["count"] || d[:count] || 0
      )

  defp log("outbox.server_ahead", _d),
    do: gettext("The results site holds more moves for this game than Alnasl does.")

  defp log("destination.offline", d),
    do: gettext("No connection to %{name}. The games are kept for it.", name: destination(d))

  defp log("destination.online", d),
    do: gettext("%{name} is back. Sending what was kept.", name: destination(d))

  defp log("destination.blocked", d),
    do: gettext("%{name} refuses what Alnasl sends. See the Results page.", name: destination(d))

  defp log("destination.enabled", d),
    do: gettext("Arbiter in Alnasl: sending to %{name} switched on.", name: destination(d))

  defp log("destination.disabled", d),
    do: gettext("Arbiter in Alnasl: sending to %{name} switched off.", name: destination(d))

  defp log("table.set", d),
    do: gettext("\"%{name}\" is table %{table}.", name: d["name"], table: d["table"])

  defp log("table.cleared", d),
    do: gettext("\"%{name}\" no longer has a table number.", name: d["name"])

  defp log("table.moved", d),
    do:
      gettext("Table %{table} is now \"%{to}\"; \"%{from}\" lost that number.",
        table: d["table"],
        to: d["to"],
        from: d["from"]
      )

  defp log("table.remap_dropped", d),
    do:
      gettext(
        "\"%{name}\" (table %{table}) fed board %{board} in the round before; that does not carry into round %{round}, and it follows its table number again.",
        name: d["name"],
        table: d["table"],
        board: d["board"],
        round: d["round"]
      )

  defp log("table.remapped", d),
    do:
      gettext("\"%{name}\" (table %{table}) feeds this board for the round.",
        name: d["name"],
        table: d["table"]
      )

  defp log("table.swapped", d),
    do: gettext("\"%{a}\" and \"%{b}\" changed places for the round.", a: d["a"], b: d["b"])

  defp log("board.recognised", d),
    do:
      gettext(
        "Board %{serial} is back on another port (%{to}): recognised as \"%{name}\", it keeps its number.",
        serial: d["serial"],
        to: d["to"],
        name: d["name"]
      )

  defp log("table.merged", %{"table" => nil} = d),
    do:
      gettext(
        "Table %{dropped} was given to board %{serial} on another port; that row went when the board was recognised as \"%{name}\", which has no table number.",
        dropped: d["dropped"],
        serial: d["serial"],
        name: d["name"]
      )

  defp log("table.merged", d),
    do:
      gettext(
        "Table %{dropped} was given to board %{serial} on another port; that row went when the board was recognised as \"%{name}\", and it stays table %{table}.",
        dropped: d["dropped"],
        serial: d["serial"],
        name: d["name"],
        table: d["table"]
      )

  defp log("loop.read", d),
    do:
      ngettext(
        "%{port} is a loop: %{count} board answers on it. Each has its own row now.",
        "%{port} is a loop: %{count} boards answer on it. Each has its own row now.",
        d["boards"] || 0,
        port: d["port"]
      )

  defp log("loop.joined", d),
    do:
      gettext("A board was plugged into the loop on %{port}: added as \"%{name}\".",
        port: d["port"],
        name: d["name"]
      )

  defp log("board.other_serial", d),
    do:
      gettext(
        "The board on this cable says it is serial %{seen}, not %{serial}. Left alone: a game is under way.",
        seen: d["seen"],
        serial: d["serial"]
      )

  defp log("board.replaced", %{"from" => from, "to" => to}),
    do:
      gettext("Board \"%{from}\" was replaced with spare board \"%{to}\".",
        from: from,
        to: to
      )

  defp log("board.replaced", d),
    do:
      gettext(
        "Another board (serial %{seen}) is on the cable of \"%{name}\": it was added as \"%{new}\", and \"%{name}\" waits for its own board.",
        seen: d["seen"],
        name: d["name"],
        new: d["new"]
      )

  defp log("bridge.joined", d),
    do: gettext("The bridge \"%{name}\" joined.", name: d["name"])

  defp log("bridge.renamed", d),
    do: gettext("A bridge was renamed \"%{name}\".", name: d["name"])

  defp log("bridge.removed", d),
    do: gettext("The bridge \"%{name}\" was removed; its boards with it.", name: d["name"])

  defp log("bridge.event_set_aside", d),
    do:
      gettext(
        "Something that came in for the board \"%{name}\" could not be taken in and was set aside. Compare its moves with the board.",
        name: d["name"]
      )

  defp log("door.unlocked", d), do: gettext("The PIN was given from %{from}.", from: d["from"])

  defp log("bridge.moved", d),
    do:
      gettext("The bridge \"%{name}\" moved to another hall, its boards with it.",
        name: d["name"]
      )

  # A spare box taking over (`Alnasl.Takeover`).
  defp log("takeover.box_paired", d),
    do: gettext("The box \"%{name}\" was paired with this hall.", name: d["name"])

  defp log("takeover.box_removed", d),
    do:
      gettext("The box \"%{name}\" was removed from its hall; its key no longer works.",
        name: d["name"]
      )

  defp log("takeover.taken_over", d),
    do: gettext("The box \"%{name}\" took its hall over.", name: d["name"])

  defp log("takeover.handed_over", d),
    do: gettext("The hall was handed to the box \"%{name}\".", name: d["name"])

  defp log("takeover.paired", d),
    do: gettext("This box was paired with the hall \"%{hall}\" in the cloud.", hall: d["hall"])

  defp log("takeover.standing_by", _d), do: gettext("This box stands by as a spare.")
  defp log("takeover.left", _d), do: gettext("This box left its hall in the cloud.")

  defp log("takeover.handed_over_here", _d),
    do: gettext("The cloud handed the hall to this box.")

  defp log("takeover.silent_taken", _d),
    do: gettext("The active box went silent; this spare took the hall.")

  defp log("takeover.took_over", d),
    do:
      gettext("This box took the hall over: %{games} games and %{boards} boards copied.",
        games: d["games"],
        boards: d["boards"]
      )

  defp log("takeover.replica_used", d),
    do:
      gettext("The replica was newer than the cloud for %{games} games; those came from it.",
        games: d["games"]
      )

  defp log("takeover.replica_stopped", d),
    do:
      gettext("Replicating the database stopped (exit %{status}); trying again.",
        status: d["status"]
      )

  defp log("takeover.restore_failed", d),
    do:
      gettext("Copying the hall from the cloud failed (%{why}); this box stays a spare.",
        why: d["why"]
      )

  defp log("takeover.superseded", _d),
    do: gettext("Another box runs this hall now. This box stopped reading the boards.")

  defp log("takeover.revoked", _d),
    do: gettext("This box was removed from its hall in the cloud and runs on its own.")

  defp log("takeover.queue_full", d),
    do:
      gettext(
        "The queue for the cloud is full (%{cap} events); the whole state goes up when the line is back.",
        cap: d["cap"]
      )

  defp log("hall.created", d), do: gettext("A hall was made: %{name}.", name: d["name"])
  defp log("hall.deleted", d), do: gettext("A hall was deleted: %{name}.", name: d["name"])

  defp log("account.first", _d),
    do: gettext("The box's first account was made. Every page asks who is there from now on.")

  defp log("account.invited", d),
    do:
      gettext("Someone was invited to %{hall} as %{role}.",
        hall: d["hall"],
        role: role(d["role"])
      )

  defp log("account.joined", d),
    do:
      gettext("An invitation to %{hall} was taken up (%{role}).",
        hall: d["hall"],
        role: role(d["role"])
      )

  defp log("account.made", _d),
    do: gettext("An admin's account was made at the first 02cloud sign-in.")

  defp log("account.temporary_password", _d),
    do: gettext("An admin gave an account a temporary password.")

  defp log("account.refused", d),
    do: gettext("A wrong password was tried from %{from}.", from: d["from"])

  defp log("account.throttled", d),
    do: gettext("%{from} tried passwords too often and was made to wait.", from: d["from"])

  defp log("door.refused", d), do: gettext("A wrong PIN was tried from %{from}.", from: d["from"])

  defp log("door.throttled", d),
    do: gettext("%{from} tried the PIN too often and was made to wait.", from: d["from"])

  defp log("setup.saved", _d), do: gettext("Setup was changed.")

  defp log("link.added", %{"reason" => _} = d),
    do:
      gettext(
        "A connect code for %{server} was added. It could not be checked yet; Alnasl keeps asking.",
        server: d["server"]
      )

  defp log("link.added", d),
    do: gettext("A connect code for %{server} was added and accepted.", server: d["server"])

  defp log("link.connect_failed", d),
    do:
      gettext("Connecting an account on %{server} did not finish: it could not be asked.",
        server: d["server"]
      )

  defp log("link.removed", d),
    do: gettext("The connect code for %{server} was removed from Alnasl.", server: d["server"])

  defp log("link.ok", d), do: gettext("%{server} answers again.", server: d["server"])

  defp log("link.unreachable", d),
    do:
      gettext("%{server} does not answer. The boards go on with the pairings Alnasl has.",
        server: d["server"]
      )

  defp log("link.unauthorized", d),
    do:
      gettext(
        "%{server} refuses the connect code: wrong, or withdrawn there. Alnasl has stopped asking.",
        server: d["server"]
      )

  defp log("link.unsupported", d),
    do:
      gettext("%{server} speaks a version of the board link this Alnasl does not know.",
        server: d["server"]
      )

  defp log("tournament.added", d),
    do: gettext("A tournament arrived over the link: %{name}.", name: tournament(d))

  defp log("tournament.back", d),
    do: gettext("The pairing program lists %{name} again.", name: tournament(d))

  defp log("tournament.gone", d),
    do:
      gettext(
        "The pairing program no longer lists %{name}. Nothing is reported to it any more.",
        name: tournament(d)
      )

  defp log("tournament.elsewhere", d),
    do:
      gettext(
        "A connect code for %{server} reaches %{name}, which Alnasl already has through another code. No second copy was made.",
        server: d["server"],
        name: tournament(d)
      )

  defp log("tournament.code_replaced", d),
    do:
      gettext("%{name} is asked through the connect code for %{server} from now on.",
        name: tournament(d),
        server: d["server"]
      )

  defp log("tournament.merged", d),
    do:
      gettext(
        "%{name} was in Alnasl twice, through two connect codes. Made one: %{boards} board(s) and %{games} game(s) moved to the first.",
        name: tournament(d),
        boards: d["boards"] || 0,
        games: d["games"] || 0
      )

  defp log("tournament.merge_failed", d),
    do:
      gettext("Two copies of one tournament could not be made one: %{reason}",
        reason: d["reason"]
      )

  defp log("tournament.tables", d),
    do:
      gettext("Tables %{from}-%{to} play in %{name}.",
        from: d["from"],
        to: d["to"],
        name: tournament(d)
      )

  defp log("tournament.hall_removed", d),
    do:
      gettext("%{name} is no longer played in %{hall}.",
        name: tournament(d),
        hall: d["hall"] || ""
      )

  defp log("hall.waiting", d),
    do:
      gettext(
        "%{name} arrived for %{hall}, which plays something else. It waits in Setup until someone says what the hall plays.",
        name: d["tournaments"] || "",
        hall: d["hall"] || ""
      )

  defp log("hall.replaced", d),
    do:
      gettext("%{hall} plays %{to} now. %{from} is set aside there, games and all.",
        hall: d["hall"] || "",
        to: d["to"] || "",
        from: d["from"] || ""
      )

  defp log("hall.tidied", d),
    do:
      gettext(
        "%{hall} played more than one tournament that had nothing to do with the others. It keeps %{kept}; %{aside} is set aside, games and all.",
        hall: d["hall"] || "",
        kept: d["kept"] || "",
        aside: d["aside"] || ""
      )

  defp log("hall.tidy_failed", d),
    do:
      gettext("Could not check which tournament each hall plays: %{reason}",
        reason: d["reason"]
      )

  defp log("table.tournament", d),
    do: gettext("\"%{name}\" plays in %{tournament}.", name: d["name"], tournament: tournament(d))

  defp log("seating.joined", d),
    do:
      ngettext(
        "The board now plays in %{tournament}.",
        "All %{count} boards now play in %{tournament}.",
        d["count"] || 0,
        tournament: d["tournament"],
        count: d["count"] || 0
      )

  defp log("seating.undone", d),
    do: gettext("Undone: the boards left %{tournament}.", tournament: d["tournament"])

  defp log("table.game_carried", d),
    do:
      gettext("The game under way on \"%{name}\" (%{moves} moves) went with it to %{tournament}.",
        name: d["name"],
        moves: d["moves"],
        tournament: d["tournament"]
      )

  defp log("table.game_fresh", d),
    do:
      gettext(
        "The game under way on \"%{name}\" (%{moves} moves) was closed without a result; the board begins again.",
        name: d["name"],
        moves: d["moves"]
      )

  defp log("table.game_left", d),
    do:
      gettext("The game under way on \"%{name}\" (%{moves} moves) stayed where it was.",
        name: d["name"],
        moves: d["moves"]
      )

  defp log("round.started", d),
    do: gettext("Round %{round} started: %{name}.", round: d["round"], name: tournament(d))

  defp log("pairing.changed", _d),
    do:
      gettext(
        "The pairing of this board changed in OpenPairings after the game had begun. The game is kept; the arbiter decides."
      )

  defp log("pairing.gone", _d),
    do:
      gettext(
        "The pairing of this board is gone in OpenPairings: the round was paired again after the game had begun. The game is kept; the arbiter decides."
      )

  defp log("pairing.board_moved", d),
    do:
      gettext("OpenPairings moved this game from board %{from} to board %{to}; it went along.",
        from: d["from"],
        to: d["to"]
      )

  defp log("pairing.adopted", _d),
    do: gettext("Arbiter in Alnasl: the game is the new pairing's. The moves stand.")

  defp log("game.deleted", d),
    do:
      gettext("A game was deleted: %{white} - %{black}, %{moves} moves, result %{result}.",
        white: d["white"] || "?",
        black: d["black"] || "?",
        moves: d["moves"] || 0,
        result: d["result"] || "*"
      )

  defp log("pairing.set_aside", _d),
    do:
      gettext(
        "Arbiter in Alnasl: the game is set aside and a new one begins for the pairing as it is now."
      )

  defp log("destination.forced", d),
    do:
      gettext(
        "Arbiter in Alnasl: %{games} game(s) sent to %{name} again, to replace what it holds.",
        games: d["games"],
        name: destination(d)
      )

  # From the hall's network, with the PIN given again (`AlnaslWeb.UpdatePin`).
  defp log("update.requested", %{"forced" => true, "from" => from} = d) when is_binary(from),
    do:
      gettext("Update to %{version} started from %{from}, with games in progress.",
        version: d["version"],
        from: from
      )

  defp log("update.requested", %{"from" => from} = d) when is_binary(from),
    do: gettext("Update to %{version} started from %{from}.", version: d["version"], from: from)

  defp log("update.requested", %{"forced" => true} = d),
    do:
      gettext("Update to %{version} started by the arbiter, with games in progress.",
        version: d["version"]
      )

  defp log("update.requested", d),
    do: gettext("Update to %{version} started by the arbiter.", version: d["version"])

  defp log("command.done", d),
    do: gettext("Arbiter via OpenPairings: %{what}. Done.", what: command(d))

  defp log("command.failed", %{"kind" => _} = d),
    do:
      gettext("Arbiter via OpenPairings: %{what}. Not done: %{why}",
        what: command(d),
        why: d["detail"] || d["error"] || ""
      )

  defp log("command.failed", d),
    do:
      gettext("A command from OpenPairings could not be carried out: %{why}",
        why: d["reason"] || ""
      )

  defp log(kind, _d), do: kind

  # What an arbiter asked of a board from OpenPairings (or Manubrium), in
  # words (`Alnasl.OpenPairings.Commands`).
  defp command(%{"kind" => "confirm_guess"}), do: gettext("keep the guessed moves")
  defp command(%{"kind" => "reject_guess"}), do: gettext("take the guessed moves back")
  defp command(%{"kind" => "accept_draft"}), do: gettext("use the board's memory")
  defp command(%{"kind" => "dismiss_draft"}), do: gettext("set the board's memory aside")
  defp command(%{"kind" => "set_position"}), do: gettext("set the position")
  defp command(%{"kind" => "takeback"}), do: gettext("take moves back")
  defp command(%{"kind" => "flip"}), do: gettext("turn the board round")
  defp command(%{"kind" => "link"}), do: gettext("link the board to a game")
  defp command(%{"kind" => "unlink"}), do: gettext("unlink the board")
  defp command(%{"kind" => "restart"}), do: gettext("restart the board")
  defp command(%{"kind" => "resync"}), do: gettext("look at the board afresh")
  defp command(%{"kind" => "finish"}), do: gettext("finish the game on the box")
  defp command(d), do: to_string(d["kind"] || "?")

  @doc "The one sentence a \"new game\" asks to be confirmed with (`nil`: nothing to ask)."
  def new_game_confirm(:replace, finished?) do
    if finished?,
      do:
        gettext(
          "Start a new game on this board? It becomes the game of the pairing and is the one sent to the results site, OpenPairings and Lichess; this one is kept in Alnasl."
        ),
      else:
        gettext(
          "Close this game without a result and start a new one? The new game becomes the game of the pairing and is the one sent to the results site, OpenPairings and Lichess; this one is kept in Alnasl."
        )
  end

  def new_game_confirm(:extra, finished?) do
    if finished?,
      do: nil,
      else:
        gettext(
          "Close this game without a result and start an extra one? The extra game stays in Alnasl."
        )
  end

  def new_game_confirm(:replace_decided, _finished?),
    do:
      gettext(
        "This game has a result. Start a new game that replaces it as the game of the pairing? The result already sent is replaced by the new game; this one is kept in Alnasl."
      )

  def send_this_confirm,
    do:
      gettext(
        "Send this game instead? It becomes the game of the pairing and replaces what the results site, OpenPairings and Lichess hold for this board; the game that was sent is kept in Alnasl."
      )

  @doc "A size in bytes as megabytes, the way a download is spoken of: \"41 MB\", \"0.4 MB\"."
  def megabytes(bytes) when is_integer(bytes) do
    mb = bytes / 1_048_576
    if mb >= 10, do: "#{round(mb)} MB", else: "#{Float.round(mb, 1)} MB"
  end

  @doc "A destination's name, as people call it."
  def destination(%{"destination" => id}), do: destination(id)
  def destination("openresults"), do: gettext("the results site")
  def destination("lichess"), do: "Lichess"
  def destination("openpairings"), do: "OpenPairings"
  def destination(other) when is_binary(other), do: other
  def destination(_none), do: gettext("a destination")

  defp tournament(%{"tournament" => name}) when is_binary(name) and name != "", do: name
  defp tournament(_unnamed), do: gettext("the hall's own tournament")

  defp moves(%{"moves" => moves}) when is_list(moves), do: Enum.join(moves, " ")
  defp moves(_other), do: ""

  @doc "The kinds the log can be filtered on."
  def log_kinds(may_arbiter \\ false) do
    touches = if may_arbiter, do: [{gettext("Lifted and put back"), "touch."}], else: []

    [
      {gettext("Everything"), ""},
      {gettext("Boards"), "board."},
      {gettext("Moves"), "move."},
      {gettext("Clocks"), "clock."},
      {gettext("Results"), "result."},
      {gettext("Repairs"), "repair."},
      {gettext("Connection"), "outbox."},
      {gettext("Other destinations"), "destination."},
      {gettext("Table numbers"), "table."},
      {gettext("Pairing program"), "link."},
      {gettext("Tournaments"), "tournament."},
      {gettext("Pairings"), "pairing."}
    ] ++ touches
  end

  @doc "`\"1.2 MB\"`."
  def size(bytes) when bytes >= 1_000_000, do: "#{Float.round(bytes / 1_000_000, 1)} MB"
  def size(bytes) when bytes >= 1_000, do: "#{Float.round(bytes / 1_000, 1)} kB"
  def size(bytes), do: "#{bytes} B"

  @doc "A time of day in the hall's time zone (the box's own without one)."
  def time(%DateTime{} = at), do: Calendar.strftime(local(at), "%H:%M:%S")
  def time(_none), do: "-"

  @doc "A time of day without the seconds."
  def hm(%DateTime{} = at), do: Calendar.strftime(local(at), "%H:%M")
  def hm(_none), do: "-"

  @doc "A date."
  def date(%DateTime{} = at), do: Calendar.strftime(local(at), "%Y-%m-%d")
  def date(_none), do: "-"

  def datetime(%DateTime{} = at), do: Calendar.strftime(local(at), "%Y-%m-%d %H:%M")

  def datetime(seconds) when is_integer(seconds),
    do: seconds |> DateTime.from_unix!() |> datetime()

  def datetime(_none), do: "-"

  # The wall clock of the hall the page is for (`put_zone/1`, set once per
  # LiveView by `AlnaslWeb.Hall`), else the box's own: the offset the
  # operating system reports.
  defp local(%DateTime{} = at), do: Alnasl.Zone.shift(at, Process.get(:alnasl_zone))

  @doc "Sets the time zone this process shows times in (`nil`: the box's own)."
  def put_zone(zone) do
    Process.put(:alnasl_zone, zone)
    :ok
  end

  @doc "How this copy was started (`Alnasl.BoxInfo.kind/0`)."
  def install_kind(:installed), do: gettext("Installed (Windows installer)")
  def install_kind(:service), do: gettext("Installed as a service (Linux)")
  def install_kind(:mac_app), do: gettext("The Mac app (Alnasl.app)")
  def install_kind(:portable), do: gettext("Portable copy (a release folder)")
  def install_kind(:source), do: gettext("From source (a checkout)")

  @doc "A role in a hall, in a word."
  def role("owner"), do: gettext("owner")
  def role("arbiter"), do: gettext("arbiter")
  def role("viewer"), do: gettext("viewer")
  def role(_none), do: ""

  @doc "What a role may do, in a sentence."
  def role_means("owner"),
    do: gettext("Adds and removes bridges, invites people, and everything an arbiter does.")

  def role_means("arbiter"),
    do: gettext("Games, corrections, rounds, and the links to OpenPairings and the results site.")

  def role_means("viewer"), do: gettext("Follows the games and changes nothing.")
  def role_means(_none), do: ""
end
