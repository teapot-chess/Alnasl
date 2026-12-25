defmodule Alnasl.Destination.LichessBroadcast do
  @moduledoc """
  A Lichess broadcast round, fed by pushing PGN to it.

  ## What is sent

  Not messages: **the game as it is now**. Whenever a game of the round has
  changed - a move, a correction, a result - its whole PGN goes to Lichess
  again, with the players as the pairing program knows them (names, titles,
  ratings, FIDE ids), the round and the board, the result, and the clock
  after each move as a `{[%clk h:mm:ss]}` comment. A correction needs no
  special word: the PGN simply says something else from some move on, and
  Lichess brings its copy into line (see `Alnasl.Destination.LichessApi` for
  how sure that is).

  ## Its place in the queue

  `games.seq` counts every change queued for a game. For each game this
  destination remembers the count at the last push Lichess answered for
  (`destination_cursors`). A game whose count is ahead is waiting. So:

  - nothing is lost by being offline, however long: the count is in the
    database, and what goes out afterwards is the game as it stands then;
  - a push can never undo a newer one: the PGN is made when it is sent;
  - the results server being down, refused or switched off is no concern of
    this queue, nor the other way round.

  ## Not too often

  The sender waits `coalesce_ms/0` (2 s) after being woken, so a burst of
  moves - or a recovery of four at once, or six boards moving in the same
  second - is **one request with every changed game of the round in it**,
  and Lichess is asked at most once every two seconds. A change that leaves
  the PGN as it was (the clock refresh between moves) is not sent at all.
  On `429` it stays silent for as long as Lichess asks, a minute if it does
  not say.

  ## One round, of one tournament

  A Lichess round is one round of one tournament. Each tournament the box
  serves can have its own (`Alnasl.Tournaments.Tournament`):
  `lichess_round_id` (eight characters), `lichess_token` (a secret: stored
  as given because it must be sent, never logged, never shown again in
  full) and `lichess_round`, which says which round of the tournament it is
  (the round in play when the card was saved). Games of other rounds, and
  of tournaments without a Lichess round, are not for this destination and
  do not count as waiting. A push carries the games of one tournament: a
  tournament whose token is refused holds up nobody else's. Each tournament
  has its own switch (`lichess_off`), on Setup; the destination's switch, on
  Delivery, is over all of them.

  ## What is left out

  The pairing program says which of rating, title and federation the
  arbiter shows on the public pages (`display` in the tournament's
  document). What is switched off there is not sent to Lichess either.
  """

  @behaviour Alnasl.Destination

  import Ecto.Query

  alias Alnasl.{BroadcastDelay, Games, Repo, Tournaments}
  alias Alnasl.Destination.{Cursor, Delivery, LichessApi}
  alias Alnasl.Games.Game
  alias Alnasl.Tournaments.Tournament

  @id "lichess"
  @batch 64

  @impl true
  def id, do: @id

  @impl true
  def configured?, do: Enum.any?(Tournaments.list(), &Tournaments.lichess_configured?/1)

  @impl true
  def setting_keys, do: ~w(lichess_url)

  @impl true
  def coalesce_ms, do: Application.get_env(:alnasl, :lichess_coalesce_ms, 2_000)

  @impl true
  def default_enabled?, do: false

  @doc "The round of the box's own tournament that goes to its Lichess round."
  def round, do: Tournaments.lichess_round(Tournaments.default())

  # The tournaments this destination has anything to do with: those with a
  # Lichess round - and the box's own, so that a box with nothing set up
  # still says what would be waiting.
  defp tournaments do
    Enum.filter(
      Tournaments.list(),
      &((&1.kind == "local" or &1.lichess_round_id not in [nil, ""]) and not &1.lichess_off)
    )
  end

  # --- what waits --------------------------------------------------------------

  defp waiting_query(%Tournament{id: id} = tournament) do
    round = Tournaments.lichess_round(tournament)

    from g in Game,
      left_join: c in Cursor,
      on: c.game_id == g.id and c.destination == @id,
      # Not a game that stays on the box: see `Alnasl.Outbox.enqueue/3`.
      where:
        g.tournament_id == ^id and g.round == ^round and not g.local and
          g.seq > coalesce(c.acked_seq, 0),
      order_by: g.board_no
  end

  @impl true
  def pending_count,
    do: tournaments() |> Enum.map(&Repo.aggregate(waiting_query(&1), :count)) |> Enum.sum()

  @doc "How many games wait for each tournament's Lichess round: `%{tournament_id => count}`."
  def pending_by_tournament,
    do: Map.new(tournaments(), &{&1.id, Repo.aggregate(waiting_query(&1), :count)})

  @doc "The games waiting for Lichess, lowest board first."
  def waiting, do: Enum.flat_map(tournaments(), &Repo.all(waiting_query(&1)))

  @doc """
  What Lichess said about the games it refused: `[{game, message}]`, of those
  tournaments only (`Alnasl.Halls.tournament_ids/1`) or, with `nil`, of all.
  """
  def refused(tournament_ids \\ nil) do
    here = Enum.filter(tournaments(), &(tournament_ids == nil or &1.id in tournament_ids))

    Enum.flat_map(here, fn tournament ->
      round = Tournaments.lichess_round(tournament)

      Repo.all(
        from c in Cursor,
          join: g in Game,
          on: g.id == c.game_id,
          where:
            c.destination == @id and not is_nil(c.error) and g.round == ^round and
              g.tournament_id == ^tournament.id,
          order_by: g.board_no,
          select: {g, c.error}
      )
    end)
  end

  # --- sending -----------------------------------------------------------------

  @impl true
  def deliver, do: deliver(System.os_time(:millisecond))

  @doc false
  def deliver(now_ms) when is_integer(now_ms) do
    MapSet.new()
    |> deliver_each(now_ms)
    |> Delivery.worst(if(configured?(), do: :empty, else: :unconfigured))
  end

  @impl true
  def deliver_each(skip), do: deliver_each(skip, System.os_time(:millisecond))

  defp deliver_each(skip, now_ms) do
    configured = Enum.filter(Tournaments.list(), &Tournaments.lichess_on?/1)

    # "Too many requests" is about this box, not about one tournament: the
    # rest of the round is left for later too.
    Enum.reduce_while(configured, [], fn tournament, answers ->
      if tournament.id in skip do
        {:cont, answers}
      else
        [{id, result, sent}] =
          Delivery.each([tournament], length(configured) > 1, &deliver_tournament(&1, now_ms))

        if limited?(result),
          do: {:halt, [{:all, result, sent} | answers]},
          else: {:cont, [{id, result, sent} | answers]}
      end
    end)
    |> Enum.reverse()
  end

  defp limited?({:retry, {:tournament, _name, :rate_limited}, _wait}), do: true
  defp limited?({:retry, :rate_limited, _wait}), do: true
  defp limited?(_result), do: false

  defp deliver_tournament(%Tournament{} = tournament, now_ms) do
    games = tournament |> waiting_query() |> Repo.all()
    cursors = cursors(games)
    delay = BroadcastDelay.delay_seconds(tournament)

    prepared =
      Enum.map(games, fn game ->
        filtered = BroadcastDelay.filter_state(game, delay, now_ms)
        {game, pgn(filtered.game), filtered.next_mature_ms}
      end)

    min_wait =
      prepared
      |> Enum.map(&elem(&1, 2))
      |> Enum.reject(&is_nil/1)
      |> Enum.min(fn -> nil end)

    # A game whose PGN is what Lichess already has is done without a word;
    # so is one it refused, while the broadcast delay holds the rest back.
    {same, changed} =
      Enum.split_with(prepared, fn {game, pgn, wait} ->
        cursor = cursors[game.id]

        cursor != nil and (cursor.error == nil or wait != nil) and cursor.digest == digest(pgn)
      end)

    for {game, pgn, wait} <- same,
        do: ack(cursors[game.id], game, pgn, cursors[game.id].error, false, wait == nil)

    # The batch is what there is to say, not what waits: with a broadcast
    # delay every board waits all the time, and the first sixty-four of them
    # would be looked at for ever.
    case Enum.split(changed, @batch) do
      {[], []} ->
        {next_state(tournament, min_wait), 0}

      {batch, later} ->
        body = Enum.map_join(batch, "\n", &elem(&1, 1))

        case LichessApi.push(
               LichessApi.base(),
               tournament.lichess_round_id,
               tournament.lichess_token,
               body
             ) do
          {:ok, answers} ->
            batch
            |> Enum.with_index()
            |> Enum.each(fn {{game, pgn, wait}, index} ->
              error =
                case Enum.at(answers, index) do
                  {:error, message} -> String.slice(message, 0, 500)
                  _taken -> nil
                end

              ack(cursors[game.id], game, pgn, error, true, wait == nil)
            end)

            Phoenix.PubSub.broadcast(Alnasl.PubSub, "outbox", :outbox_changed)
            {if(later == [], do: next_state(tournament, min_wait), else: :more), length(batch)}

          other ->
            {other, 0}
        end
    end
  end

  defp next_state(_tournament, wait) when is_integer(wait) and wait > 0, do: {:delay, wait}
  defp next_state(tournament, nil), do: if(more?(tournament), do: :more, else: :empty)

  defp more?(tournament), do: Repo.exists?(waiting_query(tournament))

  defp cursors([]), do: %{}

  defp cursors(games) do
    ids = Enum.map(games, & &1.id)

    Cursor
    |> where([c], c.destination == @id and c.game_id in ^ids)
    |> Repo.all()
    |> Map.new(&{&1.game_id, &1})
  end

  # The count that is acknowledged is the one read before the PGN was made:
  # a move that arrived while the request was out leaves the game waiting.
  # When `mature?` is false (moves/result still withheld behind broadcast delay),
  # keep `acked_seq` behind `game.seq` so the game stays waiting for the next
  # maturity check, while saving `digest` to avoid pushing identical PGNs.
  defp ack(cursor, game, pgn, error, sent?, mature?) do
    acked_seq =
      if mature?,
        do: game.seq,
        else: min((cursor && cursor.acked_seq) || 0, max(game.seq - 1, 0))

    changes = %{
      acked_seq: acked_seq,
      error: error,
      digest: digest(pgn)
    }

    changes = if sent?, do: Map.put(changes, :sent_at, DateTime.utc_now(:second)), else: changes

    if sent?, do: debug_sent(game, error)

    (cursor || %Cursor{destination: @id, game_id: game.id})
    |> Ecto.Changeset.change(changes)
    |> Repo.insert_or_update!()
  end

  defp digest(pgn), do: :sha256 |> :crypto.hash(pgn) |> Base.encode16(case: :lower)

  # What the destination said about the game, in the board's debug log.
  defp debug_sent(game, error) do
    Alnasl.BoardLog.for_game(
      game.tournament_id,
      game.round,
      game.board_no,
      :sent,
      "sent",
      %{
        destination: @id,
        outcome: if(error, do: :rejected, else: :sent),
        detail: error,
        seq: game.seq
      },
      nil,
      if(error, do: :warn, else: :info)
    )
  end

  # --- the PGN -----------------------------------------------------------------

  @doc """
  One game as Lichess gets it: the box's own PGN of it (`Games.pgn/1`, the
  single builder), with the players as the pairing program describes them.
  """
  defdelegate pgn(game), to: Games
end
