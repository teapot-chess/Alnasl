defmodule AlnaslWeb.PhoneState do
  @moduledoc """
  What the phone API says about the hall: the boards, the tournaments and
  the walk that numbers boards by touch. Sentences are said here, in the
  asker's language (`AlnaslWeb.Words`), so the phone does not have to
  invent its own.
  """

  use Gettext, backend: AlnaslWeb.Gettext

  alias Alnasl.{Boards, Finder, Games, Halls, Position, Tables, Tournaments}
  alias Alnasl.Accounts.Scope
  alias Alnasl.OpenPairings.TablesReporter
  alias AlnaslWeb.{TableWords, Words}

  @doc "Everything the phone's list needs, in one answer."
  def state(%Scope{} = scope) do
    boards = boards(scope)
    snapshots = Enum.zip(boards, boards |> page_snapshots())
    walk = Finder.state(Halls.filter_id(scope))

    %{
      boards: Enum.map(snapshots, fn {board, s} -> board_summary(board, s) end),
      tournaments: Enum.map(tournaments(scope), &tournament(&1, boards)),
      walk: walk(walk.wizard, boards),
      last_touch: touch(walk.last, boards),
      may: %{
        change: Scope.can?(scope, :arbiter, here(scope)),
        add_boards: Boards.local?() and Scope.can?(scope, :arbiter, Halls.own_id())
      }
    }
  end

  @doc "One board with its moves: `{:ok, map}` or `{:error, :not_found}`."
  def board(%Scope{} = scope, id) do
    case find_board(scope, id) do
      nil ->
        {:error, :not_found}

      board ->
        s = Boards.page_snapshot(board)

        detail = %{
          plies:
            for p <- s[:plies] || [] do
              %{san: p.san, flags: Enum.map(p.flags || [], &to_string/1)}
            end,
          start_fen: s[:start_fen],
          games: games(board)
        }

        {:ok, Map.merge(board_summary(board, s), detail)}
    end
  end

  @doc "The boards the asker may see."
  def boards(%Scope{} = scope), do: Halls.here(scope, Boards.list())

  @doc "One of them by id (as it came in a path), or `nil`."
  def find_board(%Scope{} = scope, id) do
    case int(id) do
      nil -> nil
      id -> Enum.find(boards(scope), &(&1.id == id))
    end
  end

  @doc "The tournaments the asker may see."
  def tournaments(%Scope{} = scope), do: Halls.active(scope)

  def find_tournament(%Scope{} = scope, id) do
    case int(id) do
      nil -> nil
      id -> Enum.find(tournaments(scope), &(&1.id == id))
    end
  end

  def here(%Scope{} = scope), do: Scope.hall_id(scope) || Halls.own_id()

  def int(n) when is_integer(n), do: n

  def int(text) when is_binary(text) do
    case Integer.parse(text) do
      {n, ""} -> n
      _other -> nil
    end
  end

  def int(_other), do: nil

  # --- a board ---------------------------------------------------------------

  # Asked all at once, and a busy board is not waited for (as the pages do).
  defp page_snapshots(boards), do: Enum.map(boards, &Boards.page_snapshot/1)

  defp board_summary(board, s) do
    table = TablesReporter.table(board, s)

    %{
      "id" => board.id,
      "enabled" => board.enabled,
      "driver" => board.driver,
      "tournament" => board.tournament_id,
      "linked" => s[:linked?] == true,
      "game_status" => s[:game_status],
      "result" => s[:result],
      "official" => s[:official],
      "suggestion" => s[:suggestion],
      "paused" => s[:paused] == true,
      "pairing_flag" => s[:pairing_flag],
      "move_missing" => s[:warning] == :move_missing,
      "missing" =>
        for m <- s[:missing] || [] do
          %{square: Position.square_name(m.square), text: Words.missing(m), ack: m.ack}
        end,
      "start_wrong" => start_wrong(s),
      "no_clock" => s[:no_clock] == true,
      "clock_check" => s[:clock_check] && to_string(s.clock_check),
      "white" => s[:white],
      "black" => s[:black],
      "game_no" => s[:game_no],
      "raw_fen" => raw_fen(s),
      "diff_squares" => diff_squares(s),
      "notes" => notes(s)
    }
    |> then(&Map.merge(table, &1))
  end

  # The raw physical sensor reading as a FEN string (for Manubrium to compare
  # raw board sensors against the tracked game position).
  defp raw_fen(%{raw: raw} = s) when is_binary(raw) do
    case Position.from_text(raw) do
      {:ok, board} ->
        turn =
          case s[:fen] && Alnasl.Chess.parse_fen(s.fen) do
            {:ok, %{turn: t}} -> t
            _none -> if(match?(%{running: :black}, s[:clock]), do: :b, else: :w)
          end

        Position.fen(board, turn)

      _bad ->
        nil
    end
  end

  defp raw_fen(_snapshot), do: nil

  # Algebraic square names where the raw sensor reading differs from the
  # tracked ("certain") board position.
  defp diff_squares(%{raw: raw} = s) when is_binary(raw) do
    certain = s[:certain] || (is_binary(s[:fen]) && fen_board_text(s.fen))

    with true <- is_binary(certain),
         {:ok, read} <- Position.from_text(raw),
         {:ok, expected} <- Position.from_text(certain) do
      expected
      |> Position.diff(read)
      |> Enum.map(&Position.square_name/1)
    else
      _none -> []
    end
  end

  defp diff_squares(_snapshot), do: []

  defp fen_board_text(fen) do
    case Position.from_fen(fen) do
      nil -> nil
      board -> Position.to_text(board)
    end
  end

  # A start set up wrong: what is wrong with it, and whether the game may be
  # started from what stands there ("Start from this position").
  defp start_wrong(%{wrong_start: [first | _] = findings}),
    do: %{findings: findings(findings), startable: first != :turned}

  defp start_wrong(%{problems: [_ | _] = problems}),
    do: %{findings: findings(problems), startable: false}

  defp start_wrong(_snapshot), do: nil

  defp findings([:turned | rest]), do: [Words.problem(:turned) | findings(rest)]
  defp findings(list), do: list |> Enum.take(8) |> Enum.map(&Words.problem/1)

  # What needs saying about this board, as the board's page says it.
  defp notes(s) do
    alarm = s[:detail] && Words.alarm(s.detail)
    clock = s[:clock_alarm] && Words.clock_alarm(s.clock_alarm)

    [alarm, clock]
    |> Enum.concat(Enum.map(s[:dead] || [], &Words.dead/1))
    |> Enum.concat(Enum.map(s[:phantoms] || [], &Words.phantom/1))
    |> Enum.concat(Enum.map(s[:confused] || [], &Words.confused/1))
    |> Enum.concat(Enum.map(s[:unseen] || [], &Words.unseen/1))
    |> Enum.filter(&is_binary/1)
    |> Enum.take(8)
  end

  # The games begun on the board's pairing, oldest first: which one leaves
  # the box can be said ("Send this one instead").
  defp games(%{round: round, board_no: no} = board) when is_integer(round) and is_integer(no) do
    for g <- Games.history(board.tournament_id, round, no) do
      %{game_no: g.game_no, status: g.status, result: g.result, plies: length(Games.sans(g))}
    end
  end

  defp games(_unlinked), do: []

  # --- a tournament ------------------------------------------------------------

  defp tournament(t, boards) do
    round = t.round

    %{
      id: t.id,
      name: Tournaments.title(t) || "",
      linked: Tournaments.linked?(t),
      round: round,
      remote_round: t.remote_round,
      no_clock: Tournaments.no_clock?(t.id),
      pairings:
        for p <- Tournaments.boards(t.id, round) do
          %{
            board: p.board,
            label: p.label && to_string(p.label),
            white: p.white,
            black: p.black,
            result: p.result,
            board_id:
              Enum.find_value(boards, fn b ->
                if b.tournament_id == t.id and b.round == round and b.board_no == p.board,
                  do: b.id
              end)
          }
        end,
      changes:
        for c <- Boards.pairing_changes(t.id, round) do
          %{
            board_no: c.board_no,
            was: Tuple.to_list(c.was),
            now: c.now && Tuple.to_list(c.now),
            adoptable: c.adoptable?
          }
        end,
      checks: checks(t.id, round, boards)
    }
  end

  defp checks(tournament_id, round, boards) do
    mine = MapSet.new(boards, & &1.id)

    for check <- Tables.checks(tournament_id, round),
        check.board_id == nil or check.board_id in mine do
      {tone, text} = TableWords.check(check)

      %{
        level: to_string(check.level),
        tone: to_string(tone),
        text: text,
        board_id: check.board_id
      }
    end
  end

  # --- numbering by touch --------------------------------------------------------

  defp walk(nil, _boards), do: nil

  defp walk(wizard, boards) do
    mine = MapSet.new(boards, & &1.id)

    %{
      next: wizard.next,
      first: wizard.first,
      skipped: wizard.skipped,
      total: MapSet.size(mine),
      done:
        for d <- wizard.done, d.board_id in mine do
          %{board_id: d.board_id, table: d.table, name: d.name, serial: d.serial}
        end
    }
  end

  # "Which board is this?": the one touched last, and how long ago.
  defp touch(nil, _boards), do: nil

  defp touch(%{board_id: id, at: at}, boards) do
    if Enum.any?(boards, &(&1.id == id)),
      do: %{board_id: id, ms_ago: max(System.system_time(:millisecond) - at, 0)}
  end
end
