defmodule Alnasl.PgnMatch do
  @moduledoc """
  Which board of which round a game read from a PGN is. The players are
  looked up among the pairings of every round of the tournament
  (`Alnasl.Tournaments.round_players/2`), the same way a LiveChess game is
  (`Alnasl.LiveChessMatch`): by FIDE ID when both sides have one, else by
  name with case, accents, punctuation and word order set aside. Reversed
  colours still fit, and are said.

  What comes back for each game (`how`):

    * `:straight` / `:reversed` - one pairing fits; `sure?` is true;
    * `:tag` - no pairing fits, but the game says where it belongs (`Board`,
      or `Round "4.7"`); `sure?` only when the tournament has no pairings to
      contradict it;
    * `:ambiguous` - pairings of more than one round fit (the same two meet
      again) and nothing says which; `options` lists them;
    * `:duplicate` - another game of the same file fits the same board;
    * `:none` - nothing fits.

  A game that fits several rounds is narrowed by its `Round` tag, then by
  the round the page stands on. Pure apart from reading the pairings.
  """

  alias Alnasl.{LiveChessMatch, Tournaments}

  @type found :: %{
          how: :straight | :reversed | :tag | :ambiguous | :duplicate | :none,
          sure?: boolean(),
          round: pos_integer() | nil,
          board: pos_integer() | nil,
          white: String.t() | nil,
          black: String.t() | nil,
          options: [{pos_integer(), pos_integer()}],
          with: [pos_integer()]
        }

  @doc """
  `games` is `[{game, index}]` as the PGN page holds them; `prefer` the
  round the page stands on. `by` is `:names` (who plays) or `:tag` (what the
  game's `Round` and `Board` tags say, whoever plays). Returns `%{index => found}`.
  """
  @spec match(integer(), [{map(), pos_integer()}], pos_integer(), :names | :tag) ::
          %{pos_integer() => found()}
  def match(tid, games, prefer, by \\ :names) do
    pairings =
      for round <- Tournaments.rounds(tid),
          p <- Tournaments.round_players(tid, round),
          do: Map.put(p, :round, round)

    games
    |> Map.new(fn {game, index} -> {index, one(game, pairings, prefer, by)} end)
    |> flag_duplicates()
  end

  @doc "The round most games that surely have a board belong to, or `nil`."
  def dominant_round(matches) do
    matches
    |> Map.values()
    |> Enum.filter(&(&1.sure? and &1.round))
    |> Enum.frequencies_by(& &1.round)
    |> Enum.max_by(&elem(&1, 1), fn -> nil end)
    |> then(&(&1 && elem(&1, 0)))
  end

  # --- one game ----------------------------------------------------------------

  # By the game's own word: `Round "4.7"` or `Board`, whoever the players are.
  defp one(game, pairings, prefer, :tag) do
    {tag_round, tag_board} = tag(game.headers)
    round = tag_round || prefer

    case Enum.find(pairings, &(&1.round == round and &1.board == tag_board)) do
      nil when pairings == [] and tag_board != nil ->
        %{blank(:tag) | sure?: true, round: round, board: tag_board}

      %{} = p when tag_board != nil ->
        %{found(p, :straight) | how: :tag}

      _unknown ->
        blank(:none)
    end
  end

  defp one(game, pairings, prefer, :names) do
    {tag_round, tag_board} = tag(game.headers)

    case LiveChessMatch.judge(facts(game.headers), pairings) do
      [] -> by_tag(pairings, tag_round || prefer, tag_board)
      [{p, how}] -> found(p, how)
      fits -> narrow(fits, tag_round, prefer)
    end
  end

  defp narrow(fits, tag_round, prefer) do
    pick =
      Enum.find_value([tag_round, prefer], fn round ->
        case Enum.filter(fits, fn {p, _how} -> p.round == round end) do
          [{p, how}] -> {p, how}
          _none_or_many -> nil
        end
      end)

    case pick do
      {p, how} ->
        found(p, how)

      nil ->
        options = for {p, _how} <- fits, do: {p.round, p.board}
        blank(:ambiguous) |> Map.put(:options, options)
    end
  end

  defp found(p, how) do
    %{
      blank(how)
      | sure?: true,
        round: p.round,
        board: p.board,
        white: p.white && p.white.name,
        black: p.black && p.black.name
    }
  end

  # No pairing has these players. The game's own word for where it belongs
  # is a suggestion: sure only when there are no pairings to disagree.
  defp by_tag(_pairings, _round, nil), do: blank(:none)

  defp by_tag(pairings, round, board) do
    case Enum.find(pairings, &(&1.round == round and &1.board == board)) do
      nil when pairings == [] -> %{blank(:tag) | sure?: true, round: round, board: board}
      nil -> blank(:none)
      p -> %{blank(:tag) | round: round, board: board, white: name(p.white), black: name(p.black)}
    end
  end

  defp name(%{name: name}), do: name
  defp name(_none), do: nil

  defp blank(how),
    do: %{
      how: how,
      sure?: false,
      round: nil,
      board: nil,
      white: nil,
      black: nil,
      options: [],
      with: []
    }

  # --- what the game says about itself ------------------------------------------

  defp facts(headers) do
    %{
      white: %{name: headers["White"], fide_id: int(headers["WhiteFideId"])},
      black: %{name: headers["Black"], fide_id: int(headers["BlackFideId"])}
    }
  end

  # `Round "4.7"` is round 4, board 7 (what Alnasl writes); `Round "4"` is a
  # round; `Board "7"` is a board.
  defp tag(headers) do
    {round, board} =
      case Regex.run(~r/^\s*(\d+)(?:\.(\d+))?\s*$/, headers["Round"] || "") do
        [_, r] -> {number(r), nil}
        [_, r, b] -> {number(r), number(b)}
        _none -> {nil, nil}
      end

    {round, number(headers["Board"]) || board}
  end

  # A round or a board; anything longer is a damaged tag, not a number of one.
  defp number(text) do
    case int(text) do
      n when n in 1..9999 -> n
      _none -> nil
    end
  end

  defp int(text) when is_binary(text) do
    case Integer.parse(String.trim(text)) do
      {n, ""} when n > 0 -> n
      _bad -> nil
    end
  end

  defp int(_none), do: nil

  # --- two games, one board -----------------------------------------------------

  defp flag_duplicates(matches) do
    claimed =
      matches
      |> Enum.filter(fn {_i, m} -> m.sure? or m.how == :tag end)
      |> Enum.group_by(fn {_i, m} -> {m.round, m.board} end, &elem(&1, 0))
      |> Enum.filter(fn {_place, indexes} -> length(indexes) > 1 end)

    Enum.reduce(claimed, matches, fn {_place, indexes}, acc ->
      Enum.reduce(indexes, acc, fn i, acc ->
        Map.update!(acc, i, &%{&1 | how: :duplicate, sure?: false, with: indexes -- [i]})
      end)
    end)
  end
end
