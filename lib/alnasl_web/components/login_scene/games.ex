defmodule AlnaslWeb.LoginScene.Games do
  @moduledoc """
  The games on the boards of the sign-in page (`AlnaslWeb.LoginScene`): old
  masterpieces from `priv/games`, replayed by the box's own rules
  (`Alnasl.Chess`), so a board never shows a move that cannot be played.

  Read while Alnasl is compiled. A game that is not there, or a move that is
  not legal, stops the build and not the sign-in page.
  """

  alias Alnasl.{Chess, PgnReader, Position}

  @files for name <- ~w(classics opera-game-1858),
             do: Path.expand("../../../../priv/games/#{name}.pgn", __DIR__)

  for file <- @files, do: @external_resource(file)
  @games Enum.flat_map(@files, &(&1 |> File.read!() |> PgnReader.parse()))

  # Three rounds of four boards. Board 1 is the one in the hall and is played
  # from the first move to the last; the other three are joined `last` plies
  # before the end. `upto` stops a game early: a draw agreed.
  @rounds [
    [
      {"R. Schulder", "Samuel Boden", []},
      {"Adolf Anderssen", "Lionel Kieseritzky", last: 6},
      {"Jose Raul Capablanca", "Marc Fonaroff", upto: 26, result: "1/2-1/2", last: 7},
      {"Georg Rotlewi", "Akiba Rubinstein", last: 9}
    ],
    [
      {"Paul Morphy", "Duke Karl of Brunswick and Count Isouard", []},
      {"Carl Hamppe", "Philipp Meitner", last: 5},
      {"Stepan Levitsky", "Frank Marshall", last: 7},
      {"Wilhelm Steinitz", "Curt von Bardeleben", last: 8}
    ],
    [
      {"Edward Lasker", "George Thomas", []},
      {"Max Euwe", "Richard Reti", last: 6},
      {"Adolf Anderssen", "Jean Dufresne", last: 8},
      {"Aron Nimzowitsch", "Siegbert Tarrasch", last: 9}
    ]
  ]

  @type game :: %{
          start: String.t(),
          moves: [String.t()],
          sans: [String.t()],
          from: non_neg_integer(),
          result: String.t()
        }

  @doc """
  The rounds, each a list of games: `start` the 64 squares it is joined at,
  `from` how many plies had been played by then, `moves` and `sans` what
  follows, `result` how it ended.
  """
  @spec rounds() :: [[game()]]
  def rounds, do: for(round <- @rounds, do: Enum.map(round, &game/1))

  defp game({white, black, opts}) do
    %{moves: all, result: result} =
      Enum.find(@games, &(&1.headers["White"] == white and &1.headers["Black"] == black)) ||
        raise "no game #{white} - #{black} in priv/games"

    played = Enum.take(all, opts[:upto] || length(all))
    from = if opts[:last], do: length(played) - opts[:last], else: 0
    {before, rest} = Enum.split(played, from)

    joined = Enum.reduce(before, Chess.start(), fn san, pos -> pos |> ply(san) |> elem(0) end)

    {plies, _end} =
      Enum.map_reduce(rest, joined, fn san, pos ->
        {next, move} = ply(pos, san)
        {{hops(move), Chess.san(pos, move)}, next}
      end)

    %{
      start: Position.to_text(joined.board),
      from: from,
      moves: Enum.map(plies, &elem(&1, 0)),
      sans: Enum.map(plies, &elem(&1, 1)),
      result: opts[:result] || result
    }
  end

  defp ply(pos, san) do
    {:ok, move} = Chess.parse_san(pos, san)
    {Chess.apply_move(pos, move), move}
  end

  # What a move does to the pieces, for the browser: "e2e4", with the rook's
  # own way after a castling king's ("e1g1+h1f1"), the pawn taken en passant
  # ("e5d6xd5"), and what a pawn becomes ("e7e8=Q").
  defp hops(%{from: from, to: to} = move) do
    Chess.name(from) <>
      Chess.name(to) <>
      case move.kind do
        :castle_k -> "+" <> Chess.name(to + 1) <> Chess.name(to - 1)
        :castle_q -> "+" <> Chess.name(to - 2) <> Chess.name(to + 1)
        :ep -> "x" <> Chess.name(div(from, 8) * 8 + rem(to, 8))
        _plain -> if(move.promo, do: "=" <> String.upcase(to_string(move.promo)), else: "")
      end
  end

  @hops ~r/^(..)(..)(?:x(..))?(?:\+(..)(..))?(?:=(.))?$/

  @doc """
  The 64 squares after a move, worked out from its text alone: what the
  browser does, in Elixir. For the first picture, and for the tests.
  """
  @spec play(String.t(), String.t()) :: String.t()
  def play(text, hops) do
    {:ok, board} = Position.from_text(text)
    [from, to, taken, rook, rook_to, promo] = parts(hops)
    piece = elem(board, from)

    piece =
      if promo == "",
        do: piece,
        else: {elem(piece, 0), promo |> String.downcase() |> String.to_existing_atom()}

    board
    |> put_elem(from, nil)
    |> then(&if taken, do: put_elem(&1, taken, nil), else: &1)
    |> put_elem(to, piece)
    |> then(
      &if rook, do: &1 |> put_elem(rook_to, elem(&1, rook)) |> put_elem(rook, nil), else: &1
    )
    |> Position.to_text()
  end

  @doc "The two squares a move leaves marked."
  def squares(hops), do: hops |> parts() |> Enum.take(2) |> List.to_tuple()

  defp parts(hops) do
    [_all | found] = Regex.run(@hops, hops)
    {squares, promo} = (found ++ List.duplicate("", 6 - length(found))) |> Enum.split(5)
    Enum.map(squares, &Position.square_index/1) ++ promo
  end
end
