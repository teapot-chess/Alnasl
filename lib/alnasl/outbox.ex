defmodule Alnasl.Outbox do
  @moduledoc """
  What must reach the results server, and the proof that it did.

  ## The guarantee

  Every change to a game - a move, a clock reading, a result, a correction -
  is written to the `outbox` table **first**, numbered per game, and only
  then sent. A row leaves `pending` when the server has answered for it and
  not before. So a pulled plug, a crashed process or a hall without a network
  for three hours lose nothing: when the box and the server can talk again,
  the queue drains in the order things happened.

  ## Why a retry can never do harm

  Each message is the **whole game so far** (the server's own rule,
  docs/live-boards-api.md in OpenResults). The server decides by the number
  of plies: fewer than it holds is ignored, equal refreshes the clocks, more
  must extend what it holds. A clock reading goes out with its age
  (`on_the_wire/1`). So a message sent twice is harmless, and since
  the queue is strictly in order, a message is never sent before an older
  one for the same game.

  A correction (a takeback, an edited move) is sent with `replace: true`:
  the statement "this is the game now", which the server takes whatever it
  holds.

  ## What the answers mean

  | answer | what the outbox does |
  |---|---|
  | 200 | `sent` (also `applied: false, older_than_stored`: the server already knew) |
  | 409 `moves_conflict` | the server holds other moves: the row is `rejected` and the game is queued again in full with `replace: true` - the board is the authority |
  | 409 `board_not_published` | the results page does not show this board: its round is not published yet, the arbiter hid it, or it is a spare one with a free game. **That board** waits, a second at first and up to a minute, and the queue moves on; an announcement (`announce/1`, no moves yet) is dropped instead |
  | 409 `live_game_limit` | the tournament shows as many live games as it may: `rejected` with that reason, the queue moves on |
  | 422 | this message is wrong and stays wrong: `rejected`, shown to the arbiter, the queue moves on |
  | 401, 403, 404 | the key or the tournament is wrong - nothing a retry of this row fixes, and nothing to throw moves away for: the queue **waits**, says why, and tries again every 30 s and when the settings change |
  | 429, 5xx, no answer | the same row again, after a pause that doubles up to a minute (`Retry-After` is obeyed) |

  ## One queue a tournament

  A row belongs to a tournament and goes to that tournament's results page,
  with that tournament's relay key. The order that matters is the order
  within a game, so each tournament's rows are sent oldest first and a
  tournament whose key is refused, or which has no results page (yet),
  holds up nobody else's.

  ## One destination among several

  The results server is one of the places games go (`Alnasl.Destination`);
  this queue is its place in line and nobody else's. Another destination
  being offline, refused or switched off changes nothing here, and the
  other way round.

  One economy: a pending row is skipped (`superseded`) when the next pending
  row of the same game has the same number of plies - a clock refresh that a
  newer clock refresh makes pointless. Rows that add a ply are never skipped,
  so the server hears every move with the clock that belonged to it.
  """

  import Ecto.Query

  alias Alnasl.{BroadcastDelay, Cache, Games, Log, Repo, Tournaments}
  alias Alnasl.Destination.Delivery
  alias Alnasl.Tournaments.Tournament
  alias Alnasl.Games.Game
  alias Alnasl.Outbox.Entry

  @topic "outbox"

  # How long a board that the results page does not show waits before it is
  # asked about again: the first time, and at most.
  @first_wait 1_000
  @longest_wait 60_000

  # --- queueing (any process) --------------------------------------------------

  def subscribe, do: Phoenix.PubSub.subscribe(Alnasl.PubSub, @topic)

  @doc """
  Queues the current state of `game` for the server. `clock` is a reading or
  `nil`; `replace?` marks a correction. Nothing is queued while sending is
  paused for the game. Returns the game with its new sequence number.
  """
  def enqueue(game, clock \\ nil, replace? \\ false)

  def enqueue(%Game{paused: true} = game, _clock, _replace?), do: game

  # A second game on the same board of the same round, or a game set aside:
  # the server knows a game by round and board, and sending this one would
  # overwrite the other. It stays on the box.
  def enqueue(%Game{local: true} = game, _clock, _replace?), do: game

  def enqueue(%Game{} = game, clock, replace?) do
    body = game |> Games.body(clock, replace?) |> stamp_clock()
    row? = wanted?(game.tournament_id)

    {:ok, game} =
      Repo.transaction(
        fn ->
          game = game |> Ecto.Changeset.change(%{seq: game.seq + 1}) |> Repo.update!()

          if row?,
            do:
              Repo.insert!(%Entry{
                game_id: game.id,
                tournament_id: game.tournament_id,
                round: game.round,
                board_no: game.board_no,
                seq: game.seq,
                plies: length(body["moves"]),
                replace: replace?,
                body: Jason.encode!(body)
              })

          game
        end,
        mode: :immediate
      )

    Phoenix.PubSub.broadcast(Alnasl.PubSub, @topic, :outbox_changed)
    kick()
    game
  end

  @doc """
  Tells the results site that a board has a game before it has a move: an
  empty game, from its start position, with the clocks if the box has them.
  The site lists the boards a hall reports, and until one has, every board
  of the round - thirty-two tiles for a hall with eight boards.

  Once a game: not when the game has a row already (it was announced, or
  has moved), not for a game that has begun, is finished, stays on the box
  or is paused, and only for a tournament of a pairing program with a
  results page. Returns the game.
  """
  def announce(%Game{} = game) do
    if announce?(game) do
      body = game |> Games.body(game.clock && decode_clock(game.clock), false) |> stamp_clock()

      Repo.insert!(%Entry{
        game_id: game.id,
        tournament_id: game.tournament_id,
        round: game.round,
        board_no: game.board_no,
        seq: game.seq,
        plies: 0,
        replace: false,
        body: Jason.encode!(body)
      })

      Phoenix.PubSub.broadcast(Alnasl.PubSub, @topic, :outbox_changed)
      kick()
    end

    game
  end

  defp announce?(%Game{} = game) do
    not game.local and not game.paused and game.status != "finished" and
      not Games.begun?(game) and
      match?(%Tournament{kind: "linked"}, Tournaments.get(game.tournament_id)) and
      wanted?(game.tournament_id) and
      not Repo.exists?(from e in Entry, where: e.game_id == ^game.id)
  end

  # When the clocks in a row were read, by this box's own clock. Never sent
  # as it is: `on_the_wire/1` turns it into how long ago, which no
  # difference between the box's clock and the server's can make wrong.
  @read_at "clock_read_at_ms"
  # The longest age a row says: the server takes up to a day.
  @max_age_ms 86_400_000

  defp stamp_clock(body) do
    if Map.has_key?(body, "white_ms") or Map.has_key?(body, "black_ms"),
      do: Map.put(body, @read_at, System.os_time(:millisecond)),
      else: body
  end

  @doc """
  The body of a row as it goes out: its clocks say how long ago they were
  read (`clock_age_ms`), so a row that waited in the queue - a slow line, a
  server that said "later" - does not make the server count from the moment
  it arrived. A server that does not know the field ignores it, and counts
  from arrival as it always did.
  """
  def on_the_wire(json, now_ms \\ System.os_time(:millisecond)) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, %{@read_at => at} = body} when is_integer(at) ->
        age = (now_ms - at) |> max(0) |> min(@max_age_ms)
        body |> Map.delete(@read_at) |> Map.put("clock_age_ms", age) |> Jason.encode!()

      _other ->
        json
    end
  end

  # A tournament of a pairing program that is not on a results site has
  # nowhere for a row to go, and may never have: the change is counted (the
  # other destinations go by the count) and no row is written. When its
  # results page arrives, `requeue/1` sends each game as it stands then. The
  # box's own tournament keeps its rows, as it always did: there the results
  # page is typed in by somebody who may be about to.
  defp wanted?(tournament_id) do
    case Tournaments.get(tournament_id) do
      %Tournament{kind: "linked"} = tournament -> Tournaments.openresults_configured?(tournament)
      _own -> true
    end
  end

  @doc """
  Queues every game of a tournament again, in full: its results page has
  just arrived, or is another one than it was.
  """
  def requeue(tournament_id) do
    for round <- Games.rounds(tournament_id),
        game <- Games.list(tournament_id, round),
        not game.local,
        Games.begun?(game) or game.status == "finished" do
      enqueue(game, game.clock && decode_clock(game.clock), true)
    end

    :ok
  end

  @doc "Forgets what waits for a game under its old place: it has a new place and says it in full there."
  def drop_pending(%Game{id: id}) do
    Repo.update_all(
      from(e in Entry, where: e.game_id == ^id and e.state == "pending"),
      set: [state: "superseded"]
    )

    Phoenix.PubSub.broadcast(Alnasl.PubSub, @topic, :outbox_changed)
    :ok
  end

  @doc "Wakes the senders that are running - every destination's, not only the results server's."
  def kick, do: Alnasl.Destination.kick()

  # --- reading -----------------------------------------------------------------

  def pending_count, do: Repo.aggregate(where(Entry, [e], e.state == "pending"), :count)

  @doc """
  How many rows wait for the tournaments in `ids` (the tournaments of one
  hall: `Alnasl.Halls.tournament_ids/1`); every row when `ids` is `nil`.
  """
  def pending_count(nil), do: pending_count()

  def pending_count(ids) when is_list(ids),
    do:
      Repo.aggregate(where(Entry, [e], e.state == "pending" and e.tournament_id in ^ids), :count)

  def counts(ids \\ nil) do
    Entry
    |> only(ids)
    |> group_by([e], e.state)
    |> select([e], {e.state, count(e.id)})
    |> Repo.all()
    |> Map.new()
  end

  def list(state, limit \\ 100, ids \\ nil) do
    order = if state == "pending", do: [asc: :id], else: [desc: :id]

    Entry
    |> only(ids)
    |> where([e], e.state == ^state)
    |> order_by(^order)
    |> limit(^limit)
    |> Repo.all()
  end

  @doc "Newest outbox entries for a single game, for the board debug inspector."
  def for_game(game_id, limit \\ 15)

  def for_game(game_id, limit) when is_integer(game_id) do
    Entry
    |> where([e], e.game_id == ^game_id)
    |> order_by([e], desc: :id)
    |> limit(^limit)
    |> Repo.all()
  end

  def for_game(_game_id, _limit), do: []

  defp only(query, nil), do: query
  defp only(query, ids), do: where(query, [e], e.tournament_id in ^ids)

  @doc """
  The connection as the arbiter should see it: `%{state, pending, last_ok,
  last_error, next_try_ms}` with `state` one of `:unconfigured | :idle |
  :connected | :offline | :blocked`.
  """
  def status do
    base =
      __MODULE__
      |> Alnasl.Destination.Sender.status()
      |> Map.put(:pending, pending_count())
      |> Map.put(:stuck, stuck_count())

    cond do
      not configured?() ->
        %{base | state: :unconfigured}

      not Alnasl.Destination.enabled?(Alnasl.Destination.OpenResults) ->
        %{base | state: :disabled}

      true ->
        base
    end
  end

  @doc """
  The connection as one hall sees it: `status/0`, with `pending` counting
  only what the scope's current hall sends (`Alnasl.Halls.tournament_ids/1`).
  This is what the badge in the frame shows. A scope with no hall to keep
  to (a box without accounts, or none at all) sees the whole queue.
  """
  def status(scope) do
    ids = if scope, do: Alnasl.Halls.tournament_ids(scope)
    %{status() | pending: pending_count(ids), stuck: stuck_count(ids)}
  end

  @doc "Removes sent and superseded rows older than `days`; all of them when `days` is 0."
  def prune(days \\ 7) do
    cutoff = DateTime.add(DateTime.utc_now(:second), -days * 86_400 + 1)

    Entry
    |> where([e], e.state in ["sent", "superseded"] and e.inserted_at < ^cutoff)
    |> Repo.delete_all()
    |> elem(0)
  end

  @doc "Removes sent and superseded rows older than `hours` (default 48h)."
  def prune_hours(hours \\ 48) when is_integer(hours) and hours >= 0 do
    cutoff = DateTime.add(DateTime.utc_now(:second), -hours * 3600 + 1)

    Entry
    |> where([e], e.state in ["sent", "superseded"] and e.inserted_at < ^cutoff)
    |> Repo.delete_all()
    |> elem(0)
  end

  @doc "Age in seconds of the oldest pending outbox row, or `0` when none are pending."
  def oldest_pending_seconds(now \\ DateTime.utc_now(:second)) do
    case Repo.one(
           from e in Entry,
             where: e.state == "pending",
             order_by: [asc: e.inserted_at, asc: e.id],
             limit: 1,
             select: e.inserted_at
         ) do
      %DateTime{} = inserted_at -> max(DateTime.diff(now, inserted_at, :second), 0)
      nil -> 0
    end
  end

  @doc "Has any tournament a results page to send to?"
  def configured?, do: Enum.any?(Tournaments.list(), &Tournaments.openresults_configured?/1)

  @doc "How many rows wait for each tournament: `%{tournament_id => count}`."
  def pending_by_tournament do
    Entry
    |> where([e], e.state == "pending")
    |> group_by([e], e.tournament_id)
    |> select([e], {e.tournament_id, count(e.id)})
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  Why rows wait, one entry a tournament: `%{tournament_id, title, count,
  why}`, biggest first. `why` is

  - `:gone` - the tournament is not on the box any more; nothing will ever send these;
  - `:no_page` - the tournament has no results page (or no relay key) yet;
  - `{:blocked, reason}` / `{:offline, reason}` - it can send, and the sender
    says what stops it;
  - `{:not_shown, [{round, board_no}]}` - these boards are not on the results
    page, and their moves wait until they are; the other boards go on;
  - `:sending` - it can send and nothing is said against it.

  `ids` keeps to the tournaments of one hall; every tournament when `nil`.
  """
  def waiting_report(ids \\ nil) do
    sender = Alnasl.Destination.Sender.status(__MODULE__)
    tournaments = Map.new(Tournaments.list(), &{&1.id, &1})

    for {id, count} <- pending_by_tournament(), is_nil(ids) or id in ids do
      tournament = Map.get(tournaments, id)

      %{
        tournament_id: id,
        title: tournament && Tournaments.title(tournament),
        count: count,
        why: why_waiting(tournament, sender)
      }
    end
    |> Enum.sort_by(&{-&1.count, &1.tournament_id})
  end

  defp why_waiting(nil, _sender), do: :gone

  defp why_waiting(%Tournament{} = tournament, sender) do
    cond do
      not Tournaments.openresults_configured?(tournament) -> :no_page
      state = refusal(sender, tournament) -> state
      true -> not_shown(tournament.id)
    end
  end

  defp not_shown(tournament_id) do
    places =
      Repo.all(
        from e in Entry,
          where: e.state == "pending" and e.tournament_id == ^tournament_id,
          distinct: true,
          order_by: [e.round, e.board_no],
          select: {e.round, e.board_no}
      )

    case Enum.filter(places, fn {round, board} -> waits({tournament_id, round, board}) end) do
      [] -> :sending
      places -> {:not_shown, places}
    end
  end

  # What stops this tournament, if anything does: the sender keeps that apart
  # for each (`:all` is trouble with the results server as a whole).
  defp refusal(%{pauses: pauses}, tournament) do
    case pauses[tournament.id] || pauses[:all] do
      %{state: state, reason: {:tournament, _name, reason}} -> {state, reason}
      %{state: state, reason: reason} -> {state, reason}
      nil -> nil
    end
  end

  @doc "How many pending rows can go nowhere: their tournament is gone or has no results page."
  def stuck_count(ids \\ nil) do
    ids
    |> waiting_report()
    |> Enum.filter(&(&1.why in [:gone, :no_page]))
    |> Enum.map(& &1.count)
    |> Enum.sum()
  end

  @doc """
  The arbiter's "Discard these moves" for one tournament: its pending rows are
  marked `discarded` (kept, never sent, no longer counted). Only for rows that
  cannot go anywhere - a tournament that is gone or has no results page; one
  that could still send is refused with `{:error, :has_page}`. Returns
  `{:ok, how_many}`.
  """
  def discard(tournament_id) do
    case Tournaments.get(tournament_id) do
      %Tournament{} = tournament ->
        if Tournaments.openresults_configured?(tournament),
          do: {:error, :has_page},
          else: do_discard(tournament_id)

      nil ->
        do_discard(tournament_id)
    end
  end

  defp do_discard(tournament_id) do
    {count, _} =
      Repo.update_all(
        from(e in Entry, where: e.state == "pending" and e.tournament_id == ^tournament_id),
        set: [state: "discarded", error: "discarded_by_arbiter"]
      )

    if count > 0 do
      Log.add(:info, "outbox.discarded", %{count: count, tournament_id: tournament_id})
    end

    Phoenix.PubSub.broadcast(Alnasl.PubSub, @topic, :outbox_changed)
    {:ok, count}
  end

  # --- one step of delivery (pure of process state; the tests call it) ---------

  @doc """
  Tries to deliver the oldest pending row of one tournament. Returns

  - `:empty` - nothing is waiting;
  - `{:sent, entry}`, `{:rejected, entry}`, `{:superseded, entry}` - that row
    is done with, call again;
  - `{:retry, reason, wait_ms | nil}` - the server could not take it now;
  - `{:blocked, reason}` - the key or the tournament is refused;
  - `:unconfigured` - the tournament has no results page to send to.
  """
  def step(%Tournament{} = tournament, now_ms \\ System.os_time(:millisecond)) do
    if Tournaments.openresults_configured?(tournament) do
      query =
        from e in Entry,
          where: e.state == "pending" and e.tournament_id == ^tournament.id,
          order_by: e.id,
          limit: 1

      case Repo.one(query) do
        nil ->
          :empty

        entry ->
          deliver_entry(entry, tournament, now_ms)
      end
    else
      :unconfigured
    end
  end

  defp deliver_entry(%Entry{} = entry, %Tournament{} = tournament, now_ms) do
    if superseded?(entry) do
      {:superseded, mark(entry, "superseded")}
    else
      delay = BroadcastDelay.delay_seconds(tournament)

      if delay > 0 do
        post_delayed(entry, tournament, delay, now_ms)
      else
        post(entry, tournament)
      end
    end
  end

  defp superseded?(%Entry{} = entry) do
    next =
      Repo.one(
        from e in Entry,
          where: e.game_id == ^entry.game_id and e.state == "pending" and e.id > ^entry.id,
          order_by: [desc: e.id],
          limit: 1
      )

    # Every OpenResults row carries the whole game so far: a newer pending row
    # for the same game supersedes an older one when it has at least as many
    # plies (or replaces the game outright), preserves any correction flag,
    # and does not regress a finished state back to live.
    next != nil and
      (next.replace or next.plies >= entry.plies) and
      (next.replace or not entry.replace) and
      finished?(next) >= finished?(entry)
  end

  defp finished?(%Entry{body: body}), do: String.contains?(body, ~s("status":"finished"))

  # Each try is a line in the board's debug log (`Alnasl.BoardLog`), with
  # what the server answered.
  defp post(%Entry{} = entry, %Tournament{} = tournament) do
    result = send_entry(entry, tournament, entry |> played_when() |> on_the_wire(), true)
    if match?({:sent, _}, result), do: BroadcastDelay.put_given(entry.game_id, entry.plies)
    debug_sent(entry, result)
    result
  end

  # The row's body with what is known of the moves the results site has not
  # been given yet: when each was played, and the clocks then. Without it the
  # site dates them all by the moment they arrive, which after an hour offline
  # is one moment for an hour of chess. Worked out here and not kept in the
  # row, which holds the whole game each time as it is.
  defp played_when(%Entry{body: json} = entry) do
    from = if entry.replace, do: 0, else: BroadcastDelay.given(entry.game_id) || 0

    with true <- entry.plies > from or finished?(entry),
         %Game{} = game <- Repo.get(Game, entry.game_id),
         {:ok, %{"moves" => moves} = body} <- Jason.decode(json),
         now_ms = System.os_time(:millisecond),
         plies =
           game
           |> BroadcastDelay.filter_state(0)
           |> Map.fetch!(:plies)
           |> Enum.take(length(moves)),
         # The game went on, or was corrected, since the row was written.
         true <- Enum.map(plies, & &1["san"]) == moves do
      body
      |> put_timeline(BroadcastDelay.timeline(game, plies, from, now_ms))
      |> Map.merge(if(finished?(entry), do: BroadcastDelay.finished_age(game, now_ms), else: %{}))
      |> Jason.encode!()
    else
      _nothing_to_add -> json
    end
  end

  defp put_timeline(body, []), do: body
  defp put_timeline(body, timeline), do: Map.put(body, "timeline", timeline)

  # Delayed broadcast delivery: filters moves/result/clock against
  # `now_ms - delay * 1000`. Keeps the row pending until all plies and any
  # result have matured, while streaming mature prefixes as they cross the cutoff.
  defp post_delayed(%Entry{} = entry, %Tournament{} = tournament, delay, now_ms) do
    case entry.game_id && Repo.get(Game, entry.game_id) do
      %Game{} = game ->
        state = BroadcastDelay.filter_state(game, delay, now_ms)
        still = standstill(entry, game, state)
        body = still || BroadcastDelay.delayed_body(game, entry.replace, delay, now_ms)
        # Of what it says, not of how long ago that was: an age changes every
        # time, and would be sent every time.
        digest = BroadcastDelay.body_digest(body)
        given = length(body["moves"])
        wire = Jason.encode!(if still, do: body, else: dated(body, entry, game, state, now_ms))

        said = fn ->
          BroadcastDelay.put_sent_digest(game.id, digest)
          BroadcastDelay.put_given(game.id, given)
        end

        cond do
          state.next_mature_ms == nil ->
            result = send_entry(entry, tournament, wire, true)
            if match?({:sent, _}, result), do: said.()
            debug_sent(entry, result)
            result

          BroadcastDelay.last_sent_digest(game.id) == digest ->
            {:delay, state.next_mature_ms}

          body["moves"] == [] and entry.plies > 0 ->
            {:delay, state.next_mature_ms}

          true ->
            result = send_entry(entry, tournament, wire, false)
            debug_sent(entry, result)

            case result do
              {:sent, updated} ->
                said.()
                {:sent_partial, updated, state.next_mature_ms}

              other ->
                other
            end
        end

      nil ->
        # Fallback if the game row was deleted: hold until entry.inserted_at + delay.
        inserted_ms = DateTime.to_unix(entry.inserted_at, :millisecond)
        wait_ms = inserted_ms + delay * 1_000 - now_ms

        if wait_ms > 0 do
          {:delay, wait_ms}
        else
          post(entry, tournament)
        end
    end
  end

  # `delayed_body/4` with when each move was played: of the moves in it, and
  # of no other.
  defp dated(body, entry, game, state, now_ms) do
    from = if entry.replace, do: 0, else: BroadcastDelay.given(game.id) || 0

    body
    |> put_timeline(BroadcastDelay.timeline(game, state.plies, from, now_ms))
    |> Map.merge(
      if(state.status == "finished", do: BroadcastDelay.finished_age(game, now_ms), else: %{})
    )
  end

  # The delay was switched on in the middle of the game: the site has more
  # moves than may be seen from now on (`BroadcastDelay.standstill_body/2`).
  # `nil` in every other case.
  defp standstill(%Entry{replace: true}, _game, _state), do: nil
  defp standstill(_entry, _game, %{next_mature_ms: nil}), do: nil

  defp standstill(_entry, game, state) do
    public = BroadcastDelay.given(game.id) || last_sent_plies(game.id)
    visible = length(state.plies)

    if public > visible and public <= visible + state.hidden_count,
      do: BroadcastDelay.standstill_body(game, public)
  end

  # Before a restart of the box: the last row the site took says it.
  defp last_sent_plies(game_id) do
    Repo.one(
      from e in Entry,
        where: e.game_id == ^game_id and e.state == "sent",
        order_by: [desc: e.id],
        limit: 1,
        select: e.plies
    ) || 0
  end

  defp debug_sent(entry, result) do
    {outcome, detail} =
      case result do
        {:sent, %Entry{error: note}} -> {:sent, note}
        {:rejected, %Entry{error: code}} -> {:rejected, code}
        {:retry, reason, _wait} -> {:retry, inspect(reason)}
        {:blocked, reason} -> {:blocked, inspect(reason)}
        _other -> {:other, nil}
      end

    Alnasl.BoardLog.for_game(
      entry.tournament_id,
      entry.round,
      entry.board_no,
      :sent,
      "sent",
      %{destination: "openresults", outcome: outcome, detail: detail, seq: entry.seq},
      "outbox row #{entry.id}, #{entry.plies} plies#{if entry.replace, do: ", replace"}",
      if(outcome == :sent, do: :info, else: :warn)
    )
  end

  defp send_entry(%Entry{} = entry, %Tournament{} = tournament, wire_body, mark_sent?) do
    url = tournament.server_url <> "/api/tournaments/" <> URI.encode(tournament.slug) <> "/live"

    request =
      [
        url: url,
        headers: [
          {"authorization", "Bearer " <> tournament.relay_key},
          {"content-type", "application/json"}
        ],
        body: wire_body,
        retry: false,
        # No `connect_options` here: with them Req starts a connection pool
        # of its own for every request, and a queue of a hundred moves takes
        # minutes instead of a second.
        receive_timeout: 10_000
      ]
      |> Keyword.merge(Alnasl.Http.req_options())
      |> Req.new()
      |> Alnasl.Http.guard()

    entry = entry |> Ecto.Changeset.change(%{attempts: entry.attempts + 1}) |> Repo.update!()

    case Req.post(request) do
      {:ok, %{status: 200, body: body}} ->
        note = if is_map(body) and body["applied"] == false, do: body["reason"]

        if mark_sent? do
          entry = mark(entry, "sent", note)
          if note == "older_than_stored", do: server_ahead(entry)
          {:sent, entry}
        else
          {:sent, entry}
        end

      # A 409 is three different answers, and only one of them is about the
      # moves. Treating them all as a conflict used to resend a game with
      # `replace: true` to a server that had not refused its moves at all.
      {:ok, %{status: 409, body: body}} ->
        conflict(entry, error_code(body), body)

      {:ok, %{status: 422, body: body}} ->
        {:rejected, mark(entry, "rejected", error_code(body), detail(body))}

      {:ok, %{status: 429} = response} ->
        {:retry, :rate_limited, retry_after(response)}

      {:ok, %{status: status, body: body}} when status in [401, 403, 404] ->
        {:blocked, {status, error_code(body)}}

      {:ok, %{status: 503, body: body}} ->
        {:retry, {:http, 503, error_code(body)}, nil}

      {:ok, %{status: status}} when status >= 500 ->
        {:retry, {:http, status, nil}, nil}

      {:ok, %{status: status, body: body}} ->
        {:rejected, mark(entry, "rejected", error_code(body) || "http_#{status}", detail(body))}

      {:error, %{reason: reason}} ->
        {:retry, {:unreachable, reason}, nil}

      {:error, _exception} ->
        {:retry, {:unreachable, :unknown}, nil}
    end
  end

  # The server holds other moves: the board wins, the game goes again in full.
  defp conflict(entry, "moves_conflict", body) do
    entry = mark(entry, "rejected", "moves_conflict", detail(body))
    resend_in_full(entry)
    {:rejected, entry}
  end

  # The results page does not show this board - its round is not published
  # yet, or the arbiter hid it, or nobody is paired there. Nothing is wrong
  # with the row, and nothing with the other boards: draining the queue sets
  # this board aside for a while (`wait_for_page/2`) and goes on.
  # An announcement (`announce/1`: no moves, no correction) is not worth
  # holding the tournament's queue for, or being counted as waiting: it is
  # put away and said again later (`announce_again/2`).
  defp conflict(%Entry{plies: 0, replace: false} = entry, "board_not_published", _body) do
    if finished?(entry),
      do: {:retry, {:http, 409, "board_not_published"}, nil},
      else: {:superseded, mark(entry, "superseded", "board_not_published")}
  end

  defp conflict(_entry, "board_not_published", _body),
    do: {:retry, {:http, 409, "board_not_published"}, nil}

  # The tournament shows as many live games as it may. This message is set
  # aside, said, and the queue moves on; the game's next message carries the
  # whole game anyway, so nothing is lost once a slot is free.
  defp conflict(entry, "live_game_limit", body) do
    Log.add(:warn, "outbox.live_game_limit", %{limit: body["limit"]}, %{
      round: entry.round,
      board_no: entry.board_no
    })

    {:rejected, mark(entry, "rejected", "live_game_limit", detail(body))}
  end

  # A 409 the contract does not name: refused, with the server's own word.
  defp conflict(entry, code, body),
    do: {:rejected, mark(entry, "rejected", code || "http_409", detail(body))}

  defp mark(entry, state, error \\ nil, detail \\ nil) do
    entry =
      entry
      |> Ecto.Changeset.change(%{
        state: state,
        error: error,
        detail: detail,
        sent_at: if(state == "sent", do: DateTime.utc_now(:second))
      })
      |> Repo.update!()

    Phoenix.PubSub.broadcast(Alnasl.PubSub, @topic, :outbox_changed)
    entry
  end

  # The server holds different moves for this game. What is on the board
  # wins: queue the game as it is now, as a replacement.
  defp resend_in_full(%Entry{replace: true}), do: :ok

  defp resend_in_full(%Entry{} = entry) do
    game = Games.get!(entry.game_id)
    clock = game.clock && decode_clock(game.clock)
    enqueue(game, clock, true)

    Log.add(:warn, "outbox.conflict", %{}, %{round: entry.round, board_no: entry.board_no})
    :ok
  end

  # The server holds MORE moves for this game than the newest thing the box
  # has to say about it. Not an error the server reports - it just ignores
  # us - so the box says it: the arbiter should look at that board.
  defp server_ahead(%Entry{} = entry) do
    newer? =
      Repo.exists?(from e in Entry, where: e.game_id == ^entry.game_id and e.id > ^entry.id)

    unless newer? do
      Log.add(:warn, "outbox.server_ahead", %{plies: entry.plies}, %{
        round: entry.round,
        board_no: entry.board_no
      })
    end
  end

  defp decode_clock(json) do
    case Jason.decode(json) do
      {:ok, %{} = c} ->
        %{white_ms: c["white_ms"], black_ms: c["black_ms"], running: running(c["running"])}

      _other ->
        nil
    end
  end

  defp running("white"), do: :white
  defp running("black"), do: :black
  defp running(_other), do: :none

  defp error_code(%{"error" => code}) when is_binary(code), do: code
  defp error_code(_other), do: nil

  defp detail(%{"detail" => detail}) when is_binary(detail), do: String.slice(detail, 0, 500)
  defp detail(_other), do: nil

  defp retry_after(response) do
    with [value | _] <- Req.Response.get_header(response, "retry-after"),
         {seconds, _} <- Integer.parse(value) do
      seconds * 1000
    else
      _none -> nil
    end
  end

  @doc """
  Delivers until the queue is empty or the server stops taking, the boards
  that were waiting for the results page included. For tests and by hand.
  """
  def drain(limit \\ 10_000, now_ms \\ System.os_time(:millisecond)) do
    forget_waits()
    limit |> deliver_batch(now_ms) |> elem(0)
  end

  @doc """
  One batch, as one answer: `{result, how many rows were sent}`. The result
  is the worst of how the tournaments went: one tournament's refused key is
  said, and the others' rows have gone out all the same.
  """
  def deliver_batch(limit, now_ms \\ System.os_time(:millisecond)) do
    limit
    |> deliver_each(MapSet.new(), now_ms)
    |> Delivery.worst(if(configured?(), do: :empty, else: :unconfigured))
  end

  @doc """
  One batch for the sender: an answer for every tournament that has
  something waiting, each in its own order (`Alnasl.Destination.Delivery`).
  The tournaments in `skip` are left alone.
  """
  def deliver_each(limit, skip, now_ms \\ System.os_time(:millisecond)) do
    waiting = Map.merge(unannounced_by_tournament(), pending_by_tournament())
    tournaments = Tournaments.list()

    tournaments
    |> Enum.filter(&(is_map_key(waiting, &1.id) and &1.id not in skip))
    |> Delivery.each(
      Enum.count(tournaments, &Tournaments.openresults_configured?/1) > 1,
      &drain_tournament(&1, limit, now_ms)
    )
  end

  defp drain_tournament(tournament, limit, now_ms) do
    {result, sent} =
      if BroadcastDelay.delay_seconds(tournament) > 0,
        do: drain_delayed_tournament(tournament, limit, now_ms),
        else: drain_live_tournament(tournament, limit, now_ms)

    # Only when the queue itself went well, and never in its way.
    case result do
      :empty -> after_announcing(:empty, sent, announce_again(tournament, now_ms))
      {:delay, _} -> after_announcing(result, sent, announce_again(tournament, now_ms))
      _stopped -> {result, sent}
    end
  end

  defp after_announcing(result, sent, {again, nil}), do: {result, sent + again}

  defp after_announcing(result, sent, {again, wait}) do
    wait = with {:delay, before} <- result, do: min(before, wait), else: (_empty -> wait)
    {{:delay, wait}, sent + again}
  end

  # --- announcements the results page was not ready for -------------------------
  #
  # The hall is usually set up before the round is online, so the site says
  # "that board is not published" to every announcement there is. The round
  # comes online as one: one board of it is tried, and the others only once
  # that one is taken. Said to nobody and counted nowhere, since nothing is
  # wrong and nobody can do anything about it.

  # `{how many were taken, the wait until the next try or nil}`.
  defp announce_again(tournament, now_ms) do
    if Tournaments.openresults_configured?(tournament) do
      tournament.id
      |> unannounced()
      |> Repo.all()
      |> Enum.group_by(& &1.round)
      |> Enum.reduce({0, nil}, fn {round, entries}, {sent, wait} ->
        key = {:unannounced, tournament.id, round}

        with :now <- wait_left(key, now_ms),
             # Another board each time: the first may be one the arbiter hid.
             {taken, :refused} <- announce_round(Enum.shuffle(entries), tournament) do
          {sent + taken, min_wait(wait, wait_to_announce(key, now_ms))}
        else
          {taken, :done} ->
            shown(key)
            {sent + taken, wait}

          left when is_integer(left) ->
            {sent, min_wait(wait, left)}
        end
      end)
    else
      {0, nil}
    end
  end

  defp announce_round(entries, tournament) do
    Enum.reduce_while(entries, {0, :done}, fn entry, {taken, _so_far} ->
      case post(entry, tournament) do
        {:sent, _entry} -> {:cont, {taken + 1, :done}}
        # Refused for good: it is not asked again (`unannounced/1`).
        {:rejected, _entry} -> {:cont, {taken, :done}}
        _not_yet -> {:halt, {taken, :refused}}
      end
    end)
  end

  defp wait_to_announce(key, now_ms) do
    wait =
      case waits(key) do
        {_until, before} -> min(before * 2, @longest_wait)
        nil -> @first_wait
      end

    remember(key, now_ms + wait, wait)
    wait
  end

  # The games that were announced in vain and are still waiting for their
  # first move, on the board they were announced for.
  defp unannounced(tournament_id) do
    from [e] in unannounced(),
      where: e.tournament_id == ^tournament_id,
      order_by: e.id
  end

  defp unannounced do
    from e in Entry,
      join: g in Game,
      on: g.id == e.game_id,
      left_join: newer in Entry,
      on: newer.game_id == e.game_id and newer.id > e.id,
      where:
        e.state == "superseded" and e.error == "board_not_published" and e.plies == 0 and
          is_nil(newer.id) and g.plies == "[]" and g.status != "finished" and not g.local and
          not g.paused and g.round == e.round and g.board_no == e.board_no and
          g.tournament_id == e.tournament_id
  end

  defp unannounced_by_tournament do
    unannounced()
    |> group_by([e], e.tournament_id)
    |> select([e], {e.tournament_id, count(e.id)})
    |> Repo.all()
    |> Map.new()
  end

  defp drain_live_tournament(tournament, limit, now_ms) do
    if Tournaments.openresults_configured?(tournament),
      do: drain_live(tournament, [], 0, limit, now_ms, {:empty, 0, nil}),
      else: {:unconfigured, 0}
  end

  # Row by row, oldest first; `last_id` is the last row looked at. A board
  # that waits for the results page is passed over, and nothing else is.
  defp drain_live(_tournament, _rows, _last_id, 0, _now_ms, {last, sent, _wait}),
    do: {last, sent}

  # At the end of what was there: what came in since, a correction that a
  # conflict put there for one.
  defp drain_live(tournament, [], last_id, left, now_ms, {_last, sent, wait} = so_far) do
    case pending_after(tournament.id, last_id) do
      [] -> {if(wait, do: {:delay, wait}, else: :empty), sent}
      rows -> drain_live(tournament, rows, last_id, left, now_ms, so_far)
    end
  end

  defp drain_live(tournament, [{id, round, board} | rows], _last_id, left, now_ms, so_far) do
    {_last, sent, wait} = so_far
    place = {tournament.id, round, board}
    next = &drain_live(tournament, rows, id, &1, now_ms, &2)

    with :now <- wait_left(place, now_ms),
         %Entry{} = entry <- Repo.get_by(Entry, id: id, state: "pending") do
      case deliver_entry(entry, tournament, now_ms) do
        {:sent, _entry} = done ->
          shown(place)
          next.(left - 1, {done, sent + 1, wait})

        {:rejected, _entry} = done ->
          shown(place)
          next.(left - 1, {done, sent, wait})

        # Superseded rows do no HTTP I/O; do not burn the HTTP batch budget.
        {:superseded, _entry} = done ->
          next.(left, {done, sent, wait})

        {:retry, {:http, 409, "board_not_published"}, _wait} ->
          next.(left - 1, {:more, sent, min_wait(wait, wait_for_page(place, now_ms))})

        other ->
          {other, sent}
      end
    else
      # Done with in the meantime.
      nil -> next.(left, so_far)
      ms -> next.(left, put_elem(so_far, 2, min_wait(wait, ms)))
    end
  end

  defp pending_after(tournament_id, id) do
    Repo.all(
      from e in Entry,
        where: e.state == "pending" and e.tournament_id == ^tournament_id and e.id > ^id,
        order_by: e.id,
        select: {e.id, e.round, e.board_no}
    )
  end

  # For a delayed tournament, inspect pending entries per game so one immature
  # game never head-of-line-blocks another game whose moves have already matured.
  defp drain_delayed_tournament(%Tournament{} = tournament, limit, now_ms) do
    if not Tournaments.openresults_configured?(tournament) do
      {:unconfigured, 0}
    else
      entries =
        Repo.all(
          from e in Entry,
            where: e.state == "pending" and e.tournament_id == ^tournament.id,
            order_by: e.id
        )

      {result, sent, min_wait} =
        Enum.reduce_while(entries, {:empty, 0, nil}, fn entry, {_last, sent, min_wait} ->
          if sent >= limit do
            {:halt, {:more, sent, min_wait}}
          else
            place = {tournament.id, entry.round, entry.board_no}

            case with(
                   :now <- wait_left(place, now_ms),
                   do: deliver_entry(entry, tournament, now_ms)
                 ) do
              {:superseded, _e} ->
                {:cont, {:empty, sent, min_wait}}

              {:sent, _e} ->
                shown(place)
                {:cont, {:empty, sent + 1, min_wait}}

              {:sent_partial, _e, wait_ms} ->
                shown(place)
                {:cont, {:empty, sent + 1, min_wait(min_wait, wait_ms)}}

              # The results page does not show this board: since before, or now.
              wait_ms when is_integer(wait_ms) ->
                {:cont, {:empty, sent, min_wait(min_wait, wait_ms)}}

              {:retry, {:http, 409, "board_not_published"}, _wait} ->
                {:cont, {:empty, sent, min_wait(min_wait, wait_for_page(place, now_ms))}}

              {:delay, wait_ms} ->
                {:cont, {:empty, sent, min_wait(min_wait, wait_ms)}}

              {:rejected, _e} ->
                shown(place)
                {:cont, {:empty, sent, min_wait}}

              other ->
                {:halt, {other, sent, min_wait}}
            end
          end
        end)

      final =
        case {result, min_wait} do
          {:empty, wait} when is_integer(wait) -> {:delay, wait}
          {other, _wait} -> other
        end

      {final, sent}
    end
  end

  defp min_wait(nil, wait), do: wait
  defp min_wait(a, b), do: min(a, b)

  # --- boards the results page does not show ------------------------------------
  #
  # Kept in memory, by place (`{tournament, round, board}`): when to ask again
  # and how long the wait has become. A restart forgets it and asks at once.

  # `:now`, or how many milliseconds this board still waits. A clock that was
  # set back does not make that longer than the longest wait there is.
  defp wait_left(place, now_ms) do
    case waits(place) do
      {until, _wait} when until > now_ms and until - now_ms <= @longest_wait -> until - now_ms
      _none_or_over -> :now
    end
  end

  defp waits(place) do
    case :ets.lookup(Cache.not_shown_table(), place) do
      [{^place, until, wait}] -> {until, wait}
      [] -> nil
    end
  rescue
    ArgumentError -> nil
  end

  # The results page does not show this board: how long it waits now.
  defp wait_for_page({_tournament_id, round, board_no} = place, now_ms) do
    wait =
      case waits(place) do
        {_until, before} ->
          min(before * 2, @longest_wait)

        nil ->
          Log.add(:warn, "outbox.not_shown", %{}, %{round: round, board_no: board_no})
          @first_wait
      end

    remember(place, now_ms + wait, wait)
    wait
  end

  defp remember(place, until, wait) do
    :ets.insert(Cache.not_shown_table(), {place, until, wait})
  rescue
    ArgumentError -> false
  end

  # The server took something for this board, or judged it: it is shown.
  defp shown(place) do
    :ets.delete(Cache.not_shown_table(), place)
  rescue
    ArgumentError -> false
  end

  @doc """
  Every board that waits for the results page is asked about again at once.
  One that is still not shown waits on from where it was.
  """
  def forget_waits do
    for {place, _until, wait} <- :ets.tab2list(Cache.not_shown_table()),
        do: remember(place, 0, wait)

    :ok
  rescue
    ArgumentError -> :ok
  end

  # --- the sender --------------------------------------------------------------

  # The sender is `Alnasl.Destination.Sender`, the same process every
  # destination has; the results server's is registered under this module's
  # name, as it always was.

  def child_spec(opts) do
    %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}}
  end

  def start_link(opts \\ []) do
    Alnasl.Destination.Sender.start_link(
      destination: Alnasl.Destination.OpenResults,
      name: Keyword.get(opts, :name, __MODULE__)
    )
  end

  @doc "\"Send now\": forget the pause and try at once."
  def send_now, do: Alnasl.Destination.send_now(Alnasl.Destination.OpenResults)
end
