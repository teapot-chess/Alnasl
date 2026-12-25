defmodule Alnasl.Touches do
  @moduledoc """
  A piece lifted and put back on its own square, with no move made with it:
  j'adoube, second thoughts, or a sleeve. The board cannot tell which, so it
  says what it saw and leaves the judging to the arbiter. A piece touched and
  not lifted it does not see at all.

  `read/4` is pure: the squares whose pieces are in the air, the reading
  before and the reading after, and the game as the tracker has it once it
  has made what it can of the new one. The board server keeps the squares in
  the air and asks only while a game is under way.

  A touch is a line of the arbiter's log (`Alnasl.Log`), kind
  `"touch.put_back"`, so it survives a restart and is in the board debug log
  too. The board's page lists a game's own (`list/1`).
  """

  import Ecto.Query

  alias Alnasl.{Log, Position, Repo}
  alias Alnasl.Log.Event

  @kind "touch.put_back"
  # Shorter than this is a piece nudged off centre, not one picked up.
  @min_ms 300
  # More squares than this emptied at once is somebody tidying up.
  @most_in_air 3
  # A bad sensor makes one a second, and they are counted (`gather/1`).
  @listed 1_000

  @doc """
  One reading. `now` is `%{t, game, plies, board}`: the reading's time in ms,
  the game's id, the tracker's moves and the position the game has.

  Returns `{in_air, put_back}`, `put_back` being `[%{square, piece, ms}]`.
  """
  def read(in_air, before, seen, %{t: t, plies: plies} = now) do
    count = length(plies)

    {in_air, back} =
      before
      |> Position.diff(seen)
      |> Enum.reduce({still_in_air(in_air, count, now), []}, fn square, {in_air, back} ->
        case {elem(before, square), elem(seen, square), Map.pop(in_air, square)} do
          {piece, nil, {_old, rest}} ->
            lifted = %{piece: piece, at: t, ply: count, game: now.game, crowd?: false}
            {Map.put(rest, square, lifted), back}

          {nil, piece, {%{piece: piece} = lifted, rest}} ->
            if t - lifted.at >= @min_ms and not lifted.crowd? and
                 elem(now.board, square) == piece,
               do: {rest, [%{square: square, piece: piece, ms: t - lifted.at} | back]},
               else: {rest, back}

          {_before, _after, {_other, rest}} ->
            {rest, back}
        end
      end)

    in_air =
      if map_size(in_air) > @most_in_air,
        do: Map.new(in_air, fn {square, lifted} -> {square, %{lifted | crowd?: true}} end),
        else: in_air

    {in_air, Enum.reverse(back)}
  end

  # What a move has since accounted for is not in anybody's hand: the piece
  # moved away from that square, or the game no longer has it there (taken,
  # castled past, taken en passant). A move taken back voids the lot. A move
  # that brought the piece there is neither: it was lifted again before the
  # tracker had finished reading its arrival.
  defp still_in_air(in_air, count, %{game: game, plies: plies, board: board}) do
    Map.filter(in_air, fn {square, lifted} ->
      lifted.game == game and
        (count == lifted.ply or
           (count > lifted.ply and elem(board, square) == lifted.piece and
              not Enum.any?(Enum.drop(plies, lifted.ply), &(&1.from == square))))
    end)
  end

  @doc """
  Writes one down. `pos` is the game's position when the piece came back (its
  move number and side to move are the line's), `ref` the board's, as for
  every line of the log.
  """
  def record(%{square: square, piece: {colour, kind}, ms: ms}, pos, game_id, ref) do
    Log.add(
      :info,
      @kind,
      %{
        colour: colour,
        piece: kind,
        square: Position.square_name(square),
        ms: ms,
        move: pos.fullmove,
        turn: pos.turn,
        game: game_id
      },
      ref
    )
  end

  @doc """
  One entry for each piece at each move, however often it was lifted: a
  sensor that blinks fills the page otherwise. `events` are the newest first,
  as `list/1` gives them; the entries are the oldest first, `%{first, last,
  count, ms}`, `ms` the longest it was off the board.
  """
  def gather(events) do
    events
    |> Enum.reverse()
    |> Enum.map(&{&1, Log.data(&1)})
    |> Enum.group_by(fn {_event, d} ->
      {d["move"], d["turn"], d["square"], d["colour"], d["piece"]}
    end)
    |> Enum.map(fn {_piece, [{first, _} | _] = touches} ->
      %{
        first: first,
        last: touches |> List.last() |> elem(0),
        count: length(touches),
        ms: touches |> Enum.map(fn {_event, d} -> d["ms"] || 0 end) |> Enum.max()
      }
    end)
    |> Enum.sort_by(& &1.first.id)
  end

  @doc "A game's touches, the newest first."
  def list(%{id: id, round: round, board_no: board_no}) do
    from(e in Event,
      where: e.kind == ^@kind and e.round == ^round and e.board_no == ^board_no,
      order_by: [desc: e.id],
      limit: @listed
    )
    |> Repo.all()
    |> Enum.filter(&(Log.data(&1)["game"] == id))
  end
end
