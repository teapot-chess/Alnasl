defmodule Alnasl.Games do
  @moduledoc """
  The games of the rounds, as the box holds them: the move list with its
  flags and clock times, the result, and the PGN written from them.

  A game is found by tournament, round and board - within a tournament the
  same pair the results server keys it by. It exists from the moment a
  board is linked to it (or a PGN is attached), and every change is in the
  database before anything else happens with it.
  """

  import Ecto.Query

  alias Alnasl.{Chess, Log, Paths, Pgn, Repo, Tournaments}
  alias Alnasl.Games.Game

  @flags %{
    "recovered" => :recovered,
    "guessed" => :guessed,
    "rewritten" => :rewritten,
    "alone" => :alone,
    "long_gap" => :long_gap,
    "assumed" => :assumed,
    "unseen" => :unseen,
    "arbiter" => :arbiter,
    "imported" => :imported,
    "capture" => :capture,
    "memory" => :memory,
    "took_unseen" => :took_unseen,
    "as_if_empty" => :as_if_empty
  }

  # --- finding a game ----------------------------------------------------------

  @doc "The game being played on that board of that round of that tournament: the last one begun there."
  def current(tournament_id, round, board_no),
    do: tournament_id |> history(round, board_no) |> List.last()

  @doc """
  The game before `game` that a board's recording holds, or `nil`. `links`
  are the recording's `cfg` lines since the starting position last stood on
  the board, `since` is when that was (wall clock ms).

  A game counts as before this one when it is finished, or of an earlier
  round of the same tournament; a game still going on in this round is a
  board linked to another table halfway, and its moves are wanted. It is in
  the recording when a move of it was made after that starting position -
  not when its result was entered after it: arbiters are slower than players
  setting up the pieces.
  """
  def earlier_in(%Game{} = game, links, since) do
    links
    |> Enum.map(&linked_game(&1, game))
    |> Enum.uniq()
    |> Enum.find(&(&1 && before?(&1, game) && played_since?(&1, since)))
  end

  defp linked_game(%{"game_id" => id}, _game) when is_integer(id), do: Repo.get(Game, id)

  # Recorded before lines had the game's id: this game's tournament, then.
  defp linked_game(%{"round" => round, "board" => no, "game" => game_no}, game)
       when is_integer(round) and is_integer(no) and is_integer(game_no),
       do: fetch(game.tournament_id, round, no, game_no)

  defp linked_game(_line, _game), do: nil

  defp before?(%Game{id: id}, %Game{id: id}), do: false
  defp before?(%Game{status: "finished"}, _game), do: true

  defp before?(%Game{} = other, game),
    do: other.tournament_id == game.tournament_id and other.round < game.round

  defp played_since?(other, since) do
    case for(%{at: at} when is_integer(at) <- plies(other), do: at) do
      # Read back whole from a recording: no move has a time.
      [] ->
        other.finished_at != nil and DateTime.to_unix(other.finished_at, :millisecond) >= since

      times ->
        Enum.max(times) >= since
    end
  end

  # A game this short is an opening somebody else may play too.
  @told_apart_plies 6

  @doc """
  The game before `game`, in the same tournament, that the line `sans` is, or
  carries on from; `nil` when it is a line of its own. For a board's own
  memory, which has the moves but not when they were made.
  """
  def earlier_line(%Game{} = game, sans) do
    from(g in Game,
      where:
        g.tournament_id == ^game.tournament_id and g.id != ^game.id and g.round <= ^game.round and
          is_nil(g.start_fen) and g.plies != "[]",
      order_by: [desc: g.round, desc: g.id]
    )
    |> Repo.all()
    |> Enum.find(fn other ->
      line = sans(other)

      before?(other, game) and
        (line == sans or (length(line) >= @told_apart_plies and List.starts_with?(sans, line)))
    end)
  end

  @doc "One particular game of that board, by its number (from 1)."
  def fetch(tournament_id, round, board_no, game_no) do
    Repo.get_by(Game,
      tournament_id: tournament_id,
      round: round,
      board_no: board_no,
      game_no: game_no
    )
  end

  def get!(id), do: Repo.get!(Game, id)

  @doc "Every game that board of that round has seen, in the order they were played."
  def history(tournament_id, round, board_no) do
    Game
    |> where(
      [g],
      g.tournament_id == ^tournament_id and g.round == ^round and g.board_no == ^board_no
    )
    |> order_by([g], g.game_no)
    |> Repo.all()
  end

  @doc "The games of a round of a tournament, one a board: the one being played there."
  def list(tournament_id, round) do
    tournament_id
    |> all(round)
    |> Enum.group_by(& &1.board_no)
    |> Enum.map(fn {_board_no, games} -> List.last(games) end)
    |> Enum.sort_by(& &1.board_no)
  end

  @doc "Every game of a round of a tournament, earlier games on a board included."
  def all(tournament_id, round) do
    Game
    |> where([g], g.tournament_id == ^tournament_id and g.round == ^round)
    |> order_by([g], [g.board_no, g.game_no])
    |> Repo.all()
  end

  @doc "The board numbers a tournament has a stored game on, any round."
  def board_numbers(tournament_id) do
    Game
    |> where([g], g.tournament_id == ^tournament_id)
    |> select([g], g.board_no)
    |> distinct(true)
    |> Repo.all()
  end

  @doc "The ids of the tournaments that have at least one game stored."
  def tournament_ids do
    Game |> select([g], g.tournament_id) |> distinct(true) |> Repo.all() |> MapSet.new()
  end

  @doc "Which of `ids` have at least one game stored: the same question, asked of a few."
  def tournament_ids(ids) when is_list(ids) do
    Game
    |> where([g], g.tournament_id in ^ids)
    |> select([g], g.tournament_id)
    |> distinct(true)
    |> Repo.all()
    |> MapSet.new()
  end

  @doc "The rounds a tournament has games of."
  def rounds(tournament_id) do
    Game
    |> where([g], g.tournament_id == ^tournament_id)
    |> select([g], g.round)
    |> distinct(true)
    |> order_by([g], g.round)
    |> Repo.all()
  end

  # The same, for the box's own tournament: what "round 3, board 2" means on
  # a box that serves one.

  @doc "`current/3` in the box's own tournament."
  def get(round, board_no), do: current(Tournaments.default_id(), round, board_no)

  @doc "`fetch/4` in the box's own tournament."
  def get(round, board_no, game_no),
    do: fetch(Tournaments.default_id(), round, board_no, game_no)

  def history(round, board_no), do: history(Tournaments.default_id(), round, board_no)
  def list(round), do: list(Tournaments.default_id(), round)
  def all(round), do: all(Tournaments.default_id(), round)
  def rounds, do: rounds(Tournaments.default_id())
  def round_pgn(round), do: round_pgn(Tournaments.default_id(), round)

  def ensure(round, board_no), do: ensure(Tournaments.default_id(), round, board_no, %{})

  def ensure(round, board_no, %{} = attrs),
    do: ensure(Tournaments.default_id(), round, board_no, attrs)

  @decisive ["1-0", "0-1", "1/2-1/2"]

  @doc "Has the game a result a pairing can carry - not \"no result\", not still going?"
  def decided?(%Game{status: "finished", result: result}), do: result in @decisive
  def decided?(_none), do: false

  @doc "The live games that stay on the box, one a board, in a round: what the arbiter should be told about."
  def staying_home(tournament_id, round) do
    tournament_id |> list(round) |> Enum.filter(&(&1.local and &1.status == "live"))
  end

  @doc """
  The game of a board of a round that leaves the box: the one that is not
  kept at home. `nil` when every game there stays.
  """
  def sendable(tournament_id, round, board_no) do
    tournament_id |> history(round, board_no) |> Enum.reverse() |> Enum.find(&(not &1.local))
  end

  @doc """
  What "a new game on this board" would be, for the board of `game`:

    * `:replace` - the board has a pairing in this round and the game that
      leaves the box has no result (abandoned, a false start, "No result").
      The new game is the board's game of the round and goes where the
      games go; the one before it is kept at home.
    * `:extra` - the game that leaves the box is decided, or no pairing says
      who plays here. The new game stays on the box: a second game must not
      overwrite a finished tournament game.
  """
  def next_kind(%Game{} = game) do
    history = history(game.tournament_id, game.round, game.board_no)
    kind_for(history, Tournaments.board(game.tournament_id, game.round, game.board_no) != nil)
  end

  @doc "`next_kind/1` for a board's games (oldest first) and whether a pairing names its players."
  def kind_for(history, paired?) do
    leaving = history |> Enum.reverse() |> Enum.find(&(not &1.local))

    cond do
      not paired? -> :extra
      decided?(leaving) -> :extra
      true -> :replace
    end
  end

  @doc """
  A new game on the board of `game`: the next number, the same players, no
  moves. The game before it is left as it is - finished, or not.

  With `:extra` (the default) the new one stays on the box: the places games
  go to have room for one a board. With `:replace` it is the one that leaves
  the box from now on - with the names and the id of the pairing as it is,
  or the old game's if nothing says otherwise - and every other game of the
  board is kept at home.
  """
  def next(game, kind \\ :extra)

  def next(%Game{} = game, :extra) do
    %Game{
      tournament_id: game.tournament_id,
      round: game.round,
      board_no: game.board_no,
      game_no: game.game_no + 1
    }
    |> Game.changeset(%{white: game.white, black: game.black, local: true})
    |> Repo.insert!()
  end

  def next(%Game{} = game, :replace) do
    pairing = Tournaments.board(game.tournament_id, game.round, game.board_no)

    attrs =
      if pairing do
        pairing_attrs(pairing)
      else
        Map.take(game, [:white, :black, :remote_game, :remote_white, :remote_black])
      end

    keep_at_home(game.tournament_id, game.round, game.board_no)

    %Game{
      tournament_id: game.tournament_id,
      round: game.round,
      board_no: game.board_no,
      game_no: game.game_no + 1
    }
    |> Game.changeset(attrs)
    |> Repo.insert!()
  end

  # Every game the board has seen in the round stays on the box.
  defp keep_at_home(tournament_id, round, board_no) do
    Repo.update_all(
      from(g in Game,
        where: g.tournament_id == ^tournament_id and g.round == ^round and g.board_no == ^board_no
      ),
      set: [local: true, pairing_flag: nil]
    )

    :ok
  end

  @doc """
  The game becomes the one of its board that leaves the box: every other
  game of the board stays at home, and this one takes the pairing's id and
  players (the pairing as it is, else what the game that was leaving had).
  Whatever the places games go to hold for the board is to be replaced:
  the pairing program is told "replace" and Lichess is sent the game anew.
  The caller queues it (`Alnasl.Outbox.enqueue/3`, with `replace?`).
  """
  def make_sendable(%Game{} = game) do
    pairing = Tournaments.board(game.tournament_id, game.round, game.board_no)
    old = sendable(game.tournament_id, game.round, game.board_no)

    attrs =
      cond do
        pairing -> pairing_attrs(pairing)
        old && old.id != game.id -> Map.take(old, [:remote_game, :remote_white, :remote_black])
        true -> %{}
      end

    keep_at_home(game.tournament_id, game.round, game.board_no)

    game =
      game
      |> Game.changeset(Map.put(attrs, :local, false))
      |> Repo.update!()
      |> tap(&write_pgn/1)

    resend(game)
    game
  end

  @doc "Whatever the other destinations hold for this game, they get it again, replacing."
  def resend(%Game{id: id}) do
    Repo.delete_all(
      from c in Alnasl.Destination.Cursor, where: c.game_id == ^id and c.destination == "lichess"
    )

    case Repo.get_by(Alnasl.Destination.Cursor, game_id: id, destination: "openpairings") do
      nil ->
        Repo.insert!(%Alnasl.Destination.Cursor{
          game_id: id,
          destination: "openpairings",
          force: true
        })

      cursor ->
        cursor
        |> Ecto.Changeset.change(%{force: true, acked_seq: 0, error: nil, digest: nil})
        |> Repo.update!()
    end

    :ok
  end

  @doc """
  Boxes from before a new game could replace the game of its pairing: a
  board whose current game stays at home only because of that rule, where a
  pairing says who plays and the game that was leaving has no result, plays
  the game that now leaves. Returns the games switched, each queued in full.
  Run once at start-up; there is nothing to do on a box it has run on.
  """
  def switch_over do
    for candidate <- legacy_candidates() do
      game = make_sendable(candidate)

      Log.add(:info, "game.switched", %{game: game.game_no}, %{
        round: game.round,
        board_no: game.board_no
      })

      Alnasl.Outbox.enqueue(game, nil, true)
    end
  end

  defp legacy_candidates do
    Game
    |> where([g], g.local and g.status == "live")
    |> Repo.all()
    |> Enum.filter(fn game ->
      history = history(game.tournament_id, game.round, game.board_no)
      sendable = sendable(game.tournament_id, game.round, game.board_no)

      List.last(history).id == game.id and
        Tournaments.board(game.tournament_id, game.round, game.board_no) != nil and
        history |> Enum.reject(&(&1.id == game.id)) |> Enum.any?() and
        not decided?(sendable) and
        not Enum.any?(history, &(&1.id != game.id and decided?(&1)))
    end)
  end

  @doc """
  What a pairing (`Alnasl.Tournaments.board/3`) says about a game: the names,
  and - for a pairing program's - the game's id there and its two players.
  """
  def pairing_attrs(nil), do: %{}

  def pairing_attrs(%{} = pairing) do
    %{
      white: pairing[:white],
      black: pairing[:black],
      remote_game: pairing[:game],
      remote_white: pairing[:white_id],
      remote_black: pairing[:black_id]
    }
  end

  @doc """
  The game of that board of that round, made if it is not there yet.

  Names given are filled in. What a pairing program says about the game
  (`remote_game` and its players) is taken when the game is new or has
  nothing to contradict it; a game that already belongs to another pairing
  is left as it is - that is `Alnasl.OpenPairings.Sync`'s to judge, and
  the arbiter's.
  """
  def ensure(tournament_id, round, board_no, attrs) do
    attrs = Map.new(attrs)

    case current(tournament_id, round, board_no) do
      nil ->
        %Game{tournament_id: tournament_id, round: round, board_no: board_no}
        |> Game.changeset(
          Map.take(attrs, [:white, :black, :start_fen, :remote_game, :remote_white, :remote_black])
        )
        |> Repo.insert!()

      game ->
        names =
          attrs
          |> Map.take([:white, :black, :start_fen])
          |> Map.reject(fn {key, value} ->
            value in [nil, ""] or (key == :start_fen and game.plies != "[]")
          end)

        cond do
          # A game kept on the box is nobody's pairing.
          game.local ->
            game

          # Another pairing than the one this game was begun for.
          attrs[:remote_game] != nil and game.remote_game != nil and
              not same_pairing?(game, attrs) ->
            game

          attrs[:remote_game] != nil ->
            game
            |> Game.changeset(
              Map.merge(names, Map.take(attrs, [:remote_game, :remote_white, :remote_black]))
            )
            |> Repo.update!()

          true ->
            game |> Game.changeset(names) |> Repo.update!()
        end
    end
  end

  @doc "Is the game the one that pairing describes: the same id there, the same two players, the same colours?"
  def same_pairing?(%Game{} = game, attrs) do
    game.remote_game == attrs[:remote_game] and game.remote_white == attrs[:remote_white] and
      game.remote_black == attrs[:remote_black]
  end

  @doc "Has anything been played in it?"
  def begun?(%Game{plies: plies}), do: plies != "[]"

  @doc """
  The game is taken to be the one `pairing` describes: its names, its id at
  the pairing program, its players. With `nil`, the game is nobody's.
  Clears a pairing flag.
  """
  def adopt(%Game{} = game, pairing) do
    attrs =
      Map.merge(
        %{white: nil, black: nil, remote_game: nil, remote_white: nil, remote_black: nil},
        pairing_attrs(pairing)
      )

    game
    |> Ecto.Changeset.change(Map.put(attrs, :pairing_flag, nil))
    |> Repo.update!()
    |> tap(&write_pgn/1)
  end

  @doc "Marks a game whose pairing changed under it (`\"changed\"`, `\"gone\"`), or clears the mark (`nil`)."
  def flag(%Game{pairing_flag: flag} = game, flag), do: game

  def flag(%Game{} = game, flag) when flag in [nil, "changed", "gone"],
    do: game |> Ecto.Changeset.change(%{pairing_flag: flag}) |> Repo.update!()

  @doc """
  The game is set aside - kept on the box, closed without a result if it
  had none - and a new one begins on its board for `pairing`, which is the
  one that leaves the box from now on. `{set aside, new}`.
  """
  def set_aside(%Game{} = game, pairing) do
    aside =
      game
      |> Ecto.Changeset.change(%{
        local: true,
        pairing_flag: nil,
        status: "finished",
        result: game.result || "*",
        suggestion: nil,
        finished_at: game.finished_at || DateTime.utc_now(:second)
      })
      |> Repo.update!()
      |> tap(&write_pgn/1)

    fresh =
      %Game{
        tournament_id: game.tournament_id,
        round: game.round,
        board_no: game.board_no,
        game_no: game.game_no + 1
      }
      |> Game.changeset(pairing_attrs(pairing))
      |> Repo.insert!()

    {aside, fresh}
  end

  @doc """
  Deletes a game: its moves, its row, its PGN file, and what waited to be
  sent of it. The pairing's slot on that board is empty again. What was
  already sent (to the results site, the pairing program) is not taken back
  from them. The line in the log stays, with who played and how far it got.
  """
  # sobelow_skip ["Traversal.FileModule"]
  def delete(%Game{} = game) do
    Alnasl.Outbox.drop_pending(game)
    Alnasl.PgnWriter.cancel(game.id)
    File.rm(pgn_path(game))
    Repo.delete!(game)

    Log.add(
      :warn,
      "game.deleted",
      %{white: game.white, black: game.black, moves: length(plies(game)), result: game.result},
      %{round: game.round, board_no: game.board_no}
    )

    Tournaments.notify(game.tournament_id)
    :ok
  end

  @doc """
  The game is played on another tournament's board now: a board was given to
  a tournament while the game was under way. It takes the next game number
  of its new place, its PGN follows, and what was waiting to be sent for the
  tournament it left is not sent (the new place has its own). `:taken` when
  the place holds a game with moves already.
  """
  # sobelow_skip ["Traversal.FileModule"]
  def carry(%Game{} = game, tournament_id, round, board_no) do
    there = history(tournament_id, round, board_no)

    if Enum.any?(there, &begun?/1) do
      :taken
    else
      # What the board's process made when it was linked: an empty game.
      for empty <- there, do: Repo.delete(empty)
      Alnasl.PgnWriter.cancel(game.id)
      File.rm(pgn_path(game))

      Alnasl.Outbox.drop_pending(game)

      moved =
        game
        |> Ecto.Changeset.change(%{
          tournament_id: tournament_id,
          round: round,
          board_no: board_no,
          game_no: 1,
          pairing_flag: nil
        })
        |> Repo.update!()
        |> tap(&write_pgn/1)

      {:ok, moved}
    end
  end

  @doc """
  The game belongs to another row from now on (`changes` names it: a
  tournament, a game number, `local`): two rows of one tournament became
  one. Its PGN moves with it.
  """
  # sobelow_skip ["Traversal.FileModule"]
  def rehome(%Game{} = game, changes) do
    Alnasl.PgnWriter.cancel(game.id)
    File.rm(pgn_path(game))

    game
    |> Ecto.Changeset.change(changes)
    |> Repo.update!()
    |> tap(&write_pgn/1)
  end

  @doc """
  Moves a game to another board of its round: the pairing program gave it
  another number. A number below 1 is a place to wait while two games
  change places.
  """
  # sobelow_skip ["Traversal.FileModule"]
  def move(%Game{} = game, board_no) do
    if game.board_no > 0 do
      Alnasl.PgnWriter.cancel(game.id)
      File.rm(pgn_path(game))
    end

    moved = game |> Ecto.Changeset.change(%{board_no: board_no}) |> Repo.update!()
    if board_no > 0, do: write_pgn(moved)
    moved
  end

  # --- moves -------------------------------------------------------------------

  @doc """
  The plies of a game: `[%{san, flags, at, clock, read, span}]`. `read` is
  what a rewritten move was first read as (`nil` for every other move).
  """
  def plies(%Game{plies: json} = game) do
    # `imported` is a PGN attached by hand. On a game that never had one, it
    # is a line read back from the box's own recording, marked so before
    # 0.26.3 (`Alnasl.BoardHistory.Capture`): said as what it is.
    imported = if game.source == "pgn", do: :imported, else: :capture
    flags = Map.put(@flags, "imported", imported)

    json
    |> Jason.decode!()
    |> Enum.map(fn ply ->
      %{
        san: ply["san"],
        flags: for(flag <- ply["flags"] || [], is_map_key(flags, flag), do: flags[flag]),
        at: ply["at"],
        read: ply["read"],
        span: ply["span"],
        clock:
          case ply["clock"] do
            %{} = clock -> %{white_ms: clock["white_ms"], black_ms: clock["black_ms"]}
            _none -> nil
          end
      }
    end)
  end

  def sans(%Game{} = game), do: game |> plies() |> Enum.map(& &1.san)

  @doc "The FEN after the last move, and the squares of that move (`{from, to}` or `nil`)."
  def position(%Game{} = game) do
    start = game.start_fen || Chess.start_fen()

    case Chess.replay(start, sans(game)) do
      {:ok, []} ->
        {start, nil}

      {:ok, played} ->
        before = if length(played) > 1, do: Enum.at(played, -2).fen, else: start
        {List.last(played).fen, Chess.last_squares(before, List.last(played).san)}

      _broken ->
        {start, nil}
    end
  end

  @doc """
  Applies what the tracker reported to the stored game. `now` is wall-clock
  milliseconds: a ply is stamped with the time it was accepted. Returns the
  game and whether the server must be told to replace what it holds.
  """
  def apply_event(%Game{} = game, event, now) do
    current = Jason.decode!(game.plies)

    case event do
      {:moves, plies} ->
        {save(game, %{plies: current ++ encode(plies, now)}), false}

      {:correction, keep, plies, _reason} ->
        {save(game, %{plies: Enum.take(current, keep) ++ encode(plies, now)}), true}

      {:restart, fen} ->
        fen = if fen == Chess.start_fen(), do: nil, else: fen
        # Chosen by the arbiter is said afterwards (`choose_start/1`).
        {save(game, %{plies: [], start_fen: fen, start_chosen: false}), true}

      # The clock stood the other way round: from `from` on, each move's
      # two times change places.
      {:clock_swapped, from} ->
        swapped = swap_clocks(current, from)
        {save(game, %{plies: swapped}), true}
    end
  end

  @doc """
  "The game ended here": every move after the first `keep` comes off.
  `{game, removed}`, `removed` being those moves as they were stored, for
  `uncut/3` to put back exactly as they were (their marks and clock times
  included).
  """
  def cut(%Game{} = game, keep) when is_integer(keep) and keep >= 0 do
    current = Jason.decode!(game.plies)
    {save(game, %{plies: Enum.take(current, keep)}), Enum.drop(current, keep)}
  end

  @doc """
  Puts back what `cut/2` took off - only while the game is still where the
  cut left it: `keep` moves long. `{:ok, game}` or `{:error, :changed}`.
  """
  def uncut(%Game{} = game, keep, removed) when is_list(removed) do
    current = Jason.decode!(game.plies)

    if length(current) == keep,
      do: {:ok, save(game, %{plies: current ++ removed})},
      else: {:error, :changed}
  end

  @doc """
  The board's own memory agrees with the first `upto` plies: those of them
  marked `:guessed` (and `:alone`, which only qualifies a guess) lose the
  mark and are marked `:memory` instead. Returns `{game, count}`, `count`
  being the moves that were guessed and are not any more; the game is
  saved only when there are some.
  """
  def confirm_guessed(%Game{} = game, upto) do
    stored = Jason.decode!(game.plies)

    {plies, count} =
      stored
      |> Enum.with_index()
      |> Enum.map_reduce(0, fn {ply, i}, count ->
        flags = ply["flags"] || []

        if i < upto and "guessed" in flags do
          kept = flags -- ["guessed", "alone"]
          {Map.put(ply, "flags", Enum.uniq(kept ++ ["memory"])), count + 1}
        else
          {ply, count}
        end
      end)

    if count == 0, do: {game, 0}, else: {save(game, %{plies: plies}), count}
  end

  @doc """
  Stored plies (decoded JSON) with the two times of every ply from index
  `from` on changing places: the clock stood the other way round.
  """
  def swap_clocks(stored, from) do
    stored
    |> Enum.with_index()
    |> Enum.map(fn
      {%{"clock" => %{} = clock} = ply, index} when index >= from ->
        %{
          ply
          | "clock" => %{clock | "white_ms" => clock["black_ms"], "black_ms" => clock["white_ms"]}
        }

      {ply, _index} ->
        ply
    end)
  end

  defp encode(plies, now) do
    Enum.map(plies, fn ply ->
      %{
        "san" => ply.san,
        "flags" => Enum.map(ply[:flags] || [], &Atom.to_string/1),
        "at" => now,
        "clock" => ply[:clock]
      }
      |> then(fn stored ->
        if ply[:read],
          do: Map.merge(stored, %{"read" => ply.read, "span" => ply[:span]}),
          else: stored
      end)
    end)
  end

  defp save(game, changes) do
    changes =
      case changes do
        %{plies: plies} when is_list(plies) -> %{changes | plies: Jason.encode!(plies)}
        other -> other
      end

    # `start_fen: nil` is a change too, which `cast` would drop.
    game
    |> Ecto.Changeset.change(changes)
    |> Repo.update!()
    |> tap(&write_pgn/1)
    |> tap(&fair_play(&1, changes))
    |> tap(&Alnasl.Takeover.Stream.game_saved(game, &1))
  end

  # Fair-play screening is told that the moves or the result changed. A
  # cast to a queue that decides on its own whether the hall wants it:
  # nothing here waits, and nothing of it comes back.
  defp fair_play(game, changes) do
    if Enum.any?([:plies, :status, :result], &Map.has_key?(changes, &1)),
      do: Alnasl.FairPlay.game_changed(game)
  end

  @doc """
  The arbiter chose where this game starts ("Start from this position",
  "Set position"): `repair_start/1` leaves it alone from now on.
  """
  def choose_start(%Game{start_chosen: true} = game), do: game
  def choose_start(%Game{} = game), do: save(game, %{start_chosen: true})

  # --- a piece missing from the start --------------------------------------------

  @colours %{"w" => :w, "b" => :b}
  @kinds %{"p" => :p, "n" => :n, "b" => :b, "r" => :r, "q" => :q, "k" => :k}

  @doc """
  The pieces of the starting position the board never showed and the game
  was followed as if they stood there (`Alnasl.Tracker`, "A piece missing
  from the start"): `[%{square, piece, ack}]`, `ack` once the arbiter said
  "Piece not detected". Kept with the game, so that it outlasts a restart
  of the box and the end of the game, until the piece turns up, moves, is
  taken, or the arbiter answers otherwise.
  """
  def missing(%Game{missing: nil}), do: []

  def missing(%Game{missing: json}) do
    case Jason.decode(json) do
      {:ok, list} when is_list(list) ->
        for %{"square" => sq, "colour" => c, "piece" => k} = m <- list,
            is_integer(sq) and is_map_key(@colours, c) and is_map_key(@kinds, k),
            do: %{square: sq, piece: {@colours[c], @kinds[k]}, ack: m["ack"] == true}

      _broken ->
        []
    end
  end

  @doc """
  The pieces missing from the start are now `pieces` (`[%{square, piece}]`,
  the tracker's): an answer the arbiter gave about a piece still missing is
  kept. Saved only when something changed.
  """
  def put_missing(%Game{} = game, pieces) do
    was = missing(game)
    acked = for %{ack: true, square: sq} <- was, do: sq

    now =
      pieces
      |> Enum.sort_by(& &1.square)
      |> Enum.map(&%{square: &1.square, piece: &1.piece, ack: &1.square in acked})

    if now == Enum.sort_by(was, & &1.square), do: game, else: save_missing(game, now)
  end

  @doc "\"Piece not detected\": the arbiter has seen the warning; the fact stays."
  def ack_missing(%Game{} = game) do
    case missing(game) do
      [] -> game
      list -> save_missing(game, Enum.map(list, &%{&1 | ack: true}))
    end
  end

  @doc """
  "Played without this piece (odds)": the game starts from `fen`, chosen by
  the arbiter, with the moves it has, as `sans` (the same moves, written as
  they read from there). Times, flags and everything else about each move
  stay; "made while a piece stood unseen" goes, there being no such piece.
  """
  def play_without(%Game{} = game, fen, sans) do
    plies =
      game.plies
      |> Jason.decode!()
      |> Enum.zip(sans)
      |> Enum.map(fn {ply, san} ->
        %{ply | "san" => san} |> Map.update("flags", [], &(&1 -- ["unseen"]))
      end)

    save(game, %{plies: plies, start_fen: fen, start_chosen: true, missing: nil})
  end

  defp save_missing(game, []), do: save(game, %{missing: nil})

  defp save_missing(game, list) do
    json =
      Jason.encode!(
        for %{square: sq, piece: {c, k}, ack: ack} <- list,
            do: %{"square" => sq, "colour" => to_string(c), "piece" => to_string(k), "ack" => ack}
      )

    save(game, %{missing: json})
  end

  @doc """
  A game the box began from a starting position set up wrong
  (`Alnasl.StartCheck`) - king and queen swapped, a pawn missing - before
  0.26.2 stopped it from doing so, goes back to the starting position:
  `{game, repaired?}`.

  Only a game that is not finished, has no move, and whose start nobody
  chose. Before `start_chosen` existed nothing said who chose, except the
  arbiter's log: a "Set position" or "Start from this position" for this
  round and board with this very position counts as chosen. A game with
  moves is never touched, whatever it began from.
  """
  def repair_start(%Game{status: "live", plies: "[]", start_fen: fen, start_chosen: false} = game)
      when is_binary(fen) do
    with {:ok, pos} <- Chess.parse_fen(fen),
         [_ | _] <- Alnasl.StartCheck.mistake(Chess.start().board, pos.board),
         false <- chosen_in_log?(game, pos.board) do
      {save(game, %{start_fen: nil}), true}
    else
      _keep -> {game, false}
    end
  end

  def repair_start(%Game{} = game), do: {game, false}

  defp chosen_in_log?(game, board) do
    from(e in Log.Event,
      where:
        e.kind in ["repair.set_fen", "repair.start_here"] and e.round == ^game.round and
          e.board_no == ^game.board_no,
      select: e.data
    )
    |> Repo.all()
    |> Enum.any?(fn data ->
      with {:ok, %{"fen" => fen}} <- Jason.decode(data || ""),
           {:ok, pos} <- Chess.parse_fen(fen) do
        pos.board == board
      else
        _other -> false
      end
    end)
  end

  @doc """
  Replaces the whole game by moves read from a PGN: a game that was not
  captured. `clocks` is what the PGN's `[%clk]` comments gave, in ms after
  each move for the side that made it (`Alnasl.PgnReader`); each ply then
  keeps both sides' times as they stood. A result the pairing program made
  final stays, whatever the PGN says.
  """
  def attach(%Game{} = game, sans, result, start_fen \\ nil, clocks \\ []) do
    plies = imported_plies(sans, clocks, start_fen)

    save(game, %{
      plies: plies,
      start_fen: start_fen,
      start_chosen: start_fen != nil,
      source: "pgn",
      status: "finished",
      result: if(game.official, do: closing_result(game.official), else: result),
      suggestion: nil,
      finished_at: DateTime.utc_now(:second)
    })
  end

  # A PGN clock is the mover's time after the move; the other side's is
  # what it last was. Nothing is made up before a side's first reading.
  defp imported_plies(sans, clocks, start_fen) do
    offset =
      if match?({:ok, %{turn: :b}}, start_fen && Chess.parse_fen(start_fen)), do: 1, else: 0

    {plies, _last} =
      sans
      |> Enum.with_index()
      |> Enum.map_reduce(%{"white_ms" => nil, "black_ms" => nil}, fn {san, i}, last ->
        key = if rem(i + offset, 2) == 0, do: "white_ms", else: "black_ms"

        last =
          case Enum.at(clocks, i) do
            ms when is_integer(ms) -> Map.put(last, key, ms)
            _none -> last
          end

        clock = if Enum.any?(Map.values(last), &is_integer/1), do: last
        {%{"san" => san, "flags" => ["imported"], "at" => nil, "clock" => clock}, last}
      end)

    plies
  end

  # --- result and state --------------------------------------------------------

  def finish(%Game{} = game, result) when result in ["1-0", "0-1", "1/2-1/2", "*"] do
    save(game, %{
      status: "finished",
      result: result,
      suggestion: nil,
      finished_at: game.finished_at || DateTime.utc_now(:second)
    })
  end

  def reopen(%Game{} = game), do: save(game, %{status: "live", result: nil, finished_at: nil})

  @doc """
  What a result entered in the pairing program means for the game on the
  board: `{:played, result}` for a game played to a result (`1-0`,
  `1/2-1/2`, `0-1`, also unrated), `:unplayed` for every other score - a
  forfeit, a double forfeit, a half point to one side - and `:open` for
  none, a game postponed (it is still to be played), or anything the box
  does not know.
  """
  def official_result(raw) when is_binary(raw) do
    played = String.trim_trailing(raw, "U")

    cond do
      played in ["1-0", "0-1", "1/2-1/2"] -> {:played, played}
      raw in ["", "*", "*W", "*B", "bye"] -> :open
      raw =~ ~r{^(1|0|1/2)-(1|0|1/2)(FF)?U?$} -> :unplayed
      true -> :open
    end
  end

  def official_result(_none), do: :open

  @doc """
  The pairing program has a result for this game's pairing: the game is
  closed with it - a forfeit or another score nobody played to as `*` -
  its moves kept as they are, and the box's own suggestion dropped.
  """
  def close_official(%Game{} = game, raw) do
    save(game, %{
      status: "finished",
      result: closing_result(raw),
      suggestion: nil,
      official: raw,
      finished_at: game.finished_at || DateTime.utc_now(:second)
    })
  end

  @doc """
  Is the game finished already as that result closes it? Then only the
  result there is written down: nothing is sent again.
  """
  def closed_as?(%Game{status: "finished", result: result}, raw),
    do: result == closing_result(raw)

  def closed_as?(_game, _raw), do: false

  defp closing_result(raw) do
    case official_result(raw) do
      {:played, result} -> result
      _unplayed -> "*"
    end
  end

  @doc "The pairing program's result is gone again: the game is open as before it."
  def reopen_official(%Game{} = game),
    do: save(game, %{status: "live", result: nil, finished_at: nil, official: nil})

  @doc """
  Was the game still being played: a move on the board in the last
  `within_ms` (three minutes)?
  """
  def being_played?(game, now_ms, within_ms \\ 180_000)

  def being_played?(%Game{status: "live"} = game, now_ms, within_ms) do
    case game.plies |> Jason.decode!() |> List.last() do
      %{"at" => at} when is_integer(at) -> now_ms - at <= within_ms
      _none -> false
    end
  end

  def being_played?(_game, _now_ms, _within_ms), do: false
  def suggest(%Game{} = game, result), do: save(game, %{suggestion: result})
  def pause(%Game{} = game, paused?), do: save(game, %{paused: paused?})

  def remember_clock(%Game{} = game, nil), do: game

  def remember_clock(%Game{} = game, reading) do
    game |> Ecto.Changeset.change(%{clock: Jason.encode!(reading)}) |> Repo.update!()
  end

  # --- what the server is told -------------------------------------------------

  @doc """
  The body of a live-boards update (docs/live-boards-api.md): every move, and the
  start, the standard one too: a site not told keeps the last. `clock` or `nil`.
  """
  def body(%Game{} = game, clock \\ nil, replace? \\ false) do
    %{"round" => game.round, "board" => game.board_no, "moves" => sans(game)}
    |> Map.put("start_fen", game.start_fen || Chess.start_fen())
    |> put_clock(clock, game.status)
    |> put_if("status", if(game.status == "finished", do: "finished"))
    |> put_if("result", if(game.status == "finished", do: game.result))
    |> put_if("replace", if(replace?, do: true))
  end

  defp put_if(map, _key, nil), do: map
  defp put_if(map, key, value), do: Map.put(map, key, value)

  defp put_clock(map, nil, _status), do: map

  defp put_clock(map, clock, status) do
    running = if status == "finished", do: :none, else: clock[:running] || :none

    map
    |> put_if("white_ms", clock[:white_ms])
    |> put_if("black_ms", clock[:black_ms])
    |> Map.put("running", Atom.to_string(running))
  end

  # --- PGN ---------------------------------------------------------------------

  @doc """
  The game as PGN, with the clock after a move as a `[%clk]` comment.

  The one builder behind every PGN the box produces: the file kept on disk,
  the round and tournament downloads, and what goes to Lichess and the
  results site. The players are described as the pairing program describes
  them, so a name is the program's and Elo, titles and FIDE ids ride along as
  `WhiteElo`, `BlackTitle`, `WhiteFideId` and friends - titles in their own
  tag and not in front of the name, which is where Lichess looks for them.
  What the arbiter hides on the public pages (`display` ticks for title and
  rating) stays out here too.
  """
  def pgn(%Game{} = game) do
    plies = plies(game)
    info = Tournaments.info(game.tournament_id)
    players = Tournaments.players(game.tournament_id, game.round, game.board_no)
    shown = fn key -> info.display[key] != false end

    date =
      case List.first(plies) do
        %{at: at} when is_integer(at) ->
          at |> DateTime.from_unix!(:millisecond) |> Calendar.strftime("%Y.%m.%d")

        _none ->
          Calendar.strftime(game.inserted_at || DateTime.utc_now(), "%Y.%m.%d")
      end

    mover = fn index -> if rem(index, 2) == 0, do: :white_ms, else: :black_ms end
    offset = if black_first?(game), do: 1, else: 0

    Pgn.write(%{
      # The rate of play, when the pairing program gave it in PGN's own
      # notation. Never worked out from the words: a wrong one is worse
      # than none.
      headers:
        [
          {"Event", info.name || "?"},
          {"Site", info.city || "?"},
          {"Date", date},
          {"Round", round_tag(game)},
          {"White", player_name(players.white, game.white)},
          {"Black", player_name(players.black, game.black)},
          {"Board", Integer.to_string(game.board_no)}
        ] ++
          team_tags(game) ++
          player_tags("White", players.white, shown) ++
          player_tags("Black", players.black, shown) ++
          if(info.time_control_pgn, do: [{"TimeControl", info.time_control_pgn}], else: []),
      moves: Enum.map(plies, & &1.san),
      clocks:
        plies
        |> Enum.with_index()
        |> Enum.map(fn {ply, index} -> ply.clock && ply.clock[mover.(index + offset)] end),
      result: if(game.status == "finished", do: game.result || "*", else: "*"),
      start_fen: game.start_fen
    })
  end

  defp player_name(%{name: name}, _stored) when is_binary(name) and name != "", do: name
  defp player_name(_none, stored), do: stored || "?"

  defp player_tags(_side, nil, _shown), do: []

  defp player_tags(side, player, shown) do
    for {suffix, value} <- [
          {"Title", shown.("title") && player.title},
          {"Elo", shown.("rating") && player.rating},
          {"FideId", player.fide_id}
        ],
        value not in [nil, false],
        do: {side <> suffix, to_string(value)}
  end

  defp black_first?(%Game{start_fen: nil}), do: false

  defp black_first?(%Game{start_fen: fen}) do
    match?({:ok, %{turn: :b}}, Chess.parse_fen(fen))
  end

  @doc """
  The PGN `Round` of a game: `"3"`, and in a team event `"3.6"` - round and
  board of the round, the board numbered through the round as the pairing
  program and the results site number it. Both of them write `Round` that
  way for a game with moves; the box does it where it matters most, in a
  team event, where "3" is forty games.
  """
  def round_tag(%Game{} = game) do
    if Tournaments.team_event?(game.tournament_id),
      do: "#{game.round}.#{game.board_no}",
      else: Integer.to_string(game.round)
  end

  @doc """
  `WhiteTeam` and `BlackTeam` for a game of a team event, from the players
  the box believes are playing it; `[]` elsewhere. Lichess builds its team
  table of a broadcast from these two.
  """
  def team_tags(%Game{} = game) do
    {white, black} =
      Tournaments.game_teams(game.tournament_id, game.remote_white, game.remote_black)

    for {tag, team} <- [{"WhiteTeam", white}, {"BlackTeam", black}], team != nil, do: {tag, team}
  end

  @doc "Every game of a round of a tournament as one PGN file, earlier games on a board included."
  def round_pgn(tournament_id, round),
    do: tournament_id |> all(round) |> Enum.map_join("\n", &pgn/1)

  @doc """
  Every game of a tournament as one PGN file, round by round, earlier games on
  a board included. Empty when nothing was played.
  """
  def tournament_pgn(tournament_id) do
    tournament_id |> rounds() |> Enum.map_join("\n", &round_pgn(tournament_id, &1))
  end

  @doc """
  Where a game's PGN is kept on the box: `round-3/board-2.pgn` for the
  box's own tournament, as it always was, and under `t<id>/` for another.
  """
  # sobelow_skip ["Traversal.FileModule"]
  def pgn_path(%Game{} = game) do
    base =
      if game.tournament_id in [nil, Tournaments.default_id()],
        do: Paths.pgn(),
        else: Path.join(Paths.pgn(), "t#{game.tournament_id}")

    dir = Path.join(base, "round-#{game.round}")
    File.mkdir_p!(dir)
    Path.join(dir, pgn_name(game))
  end

  @doc "`board-3.pgn`, and `board-3-game-2.pgn` for the games after the first."
  def pgn_name(%Game{game_no: 1} = game), do: "board-#{game.board_no}.pgn"
  def pgn_name(%Game{} = game), do: "board-#{game.board_no}-game-#{game.game_no}.pgn"

  # Schedules an async debounced PGN write (`Alnasl.PgnWriter`), keeping disk
  # I/O off `BoardServer` while still guaranteeing atomic tmp+rename writes.
  defp write_pgn(%Game{} = game), do: Alnasl.PgnWriter.schedule(game)

  @doc false
  # Written through a temporary file: a power cut leaves the old PGN or the
  # new one, never half of one.
  # sobelow_skip ["Traversal.FileModule"]
  def write_pgn_now(%Game{} = game) do
    path = pgn_path(game)
    tmp = path <> ".tmp"

    with :ok <- File.write(tmp, pgn(game)), :ok <- File.rename(tmp, path) do
      :ok
    else
      _error -> :error
    end
  rescue
    _error -> :error
  end

  # A live game nobody has touched for this long is an abandoned one, not a game being played.
  @stale_after_seconds 6 * 3600

  @doc """
  Is a round being played on this box right now?

  Yes when some game that stays on the box (`local`) is still `"live"`, belongs
  to the round its tournament is on, and was written to within the last six
  hours. Boards with no game, finished games, games of earlier rounds, and live
  games left behind and untouched for hours do not count: otherwise one
  forgotten board would hold the nightly OS update off for ever. Asked by the
  loopback-only `GET /local/status`.
  """
  def in_progress?(now \\ DateTime.utc_now()) do
    cutoff = now |> DateTime.add(-@stale_after_seconds, :second) |> DateTime.truncate(:second)

    Repo.exists?(
      from g in Game,
        join: t in Tournaments.Tournament,
        on: t.id == g.tournament_id and t.round == g.round,
        where: g.local and g.status == "live" and g.updated_at >= ^cutoff
    )
  end

  @doc """
  Replaces the moves of a game under way by a line read back from the
  board's captures (`Alnasl.BoardHistory.Capture.plies/3`: stored plies,
  decoded JSON), from the standard starting position. The result and the
  rest of the row stay as they are. (Down here, not beside `attach/4`:
  Sobelow's skips know the lines above by number.)
  """
  def recover_line(%Game{} = game, plies) when is_list(plies),
    do: save(game, %{plies: plies, start_fen: nil})
end
