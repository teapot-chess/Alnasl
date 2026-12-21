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
  | 409 `board_not_published` | the round is not on the results page yet: the same row again, after the same doubling pause as a 5xx, until it is; an announcement (`announce/1`, no moves yet) is dropped instead |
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

  alias Alnasl.{BroadcastDelay, Games, Log, Repo, Tournaments}
  alias Alnasl.Tournaments.Tournament
  alias Alnasl.Games.Game
  alias Alnasl.Outbox.Entry

  @topic "outbox"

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
      true -> :sending
    end
  end

  # The sender says one thing for all tournaments; with several, the reason
  # names whose it is, and it is only said of that one.
  defp refusal(%{state: state, last_error: {:tournament, name, reason}}, tournament)
       when state in [:blocked, :offline],
       do: if(name == Tournaments.title(tournament), do: {state, reason})

  defp refusal(%{state: state, last_error: reason}, _tournament)
       when state in [:blocked, :offline] and reason != nil,
       do: {state, reason}

  defp refusal(_sender, _tournament), do: nil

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
    result = send_entry(entry, tournament, on_the_wire(entry.body), true)
    debug_sent(entry, result)
    result
  end

  # Delayed broadcast delivery: filters moves/result/clock against
  # `now_ms - delay * 1000`. Keeps the row pending until all plies and any
  # result have matured, while streaming mature prefixes as they cross the cutoff.
  defp post_delayed(%Entry{} = entry, %Tournament{} = tournament, delay, now_ms) do
    case entry.game_id && Repo.get(Game, entry.game_id) do
      %Game{} = game ->
        state = BroadcastDelay.filter_state(game, delay, now_ms)
        body = BroadcastDelay.delayed_body(game, entry.replace, delay, now_ms)
        digest = BroadcastDelay.body_digest(body)

        cond do
          state.next_mature_ms == nil ->
            result = send_entry(entry, tournament, Jason.encode!(body), true)
            if match?({:sent, _}, result), do: BroadcastDelay.put_sent_digest(game.id, digest)
            debug_sent(entry, result)
            result

          BroadcastDelay.last_sent_digest(game.id) == digest ->
            {:delay, state.next_mature_ms}

          body["moves"] == [] and entry.plies > 0 ->
            {:delay, state.next_mature_ms}

          true ->
            result = send_entry(entry, tournament, Jason.encode!(body), false)
            debug_sent(entry, result)

            case result do
              {:sent, updated} ->
                BroadcastDelay.put_sent_digest(game.id, digest)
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

  defp debug_sent(entry, result) do
    {outcome, detail} =
      case result do
        {:sent, %Entry{error: note}} -> {:sent, note}
        {:sent_partial, %Entry{error: note}, _wait} -> {:sent, note}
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

  # The round is not on the results page yet - a board started before
  # somebody pressed publish. Nothing is wrong with the row; it is early.
  # The same row again after the usual growing pause, and it goes through
  # once the pairings are out.
  # An announcement (`announce/1`: no moves, no correction) is not worth
  # holding the tournament's queue for: the game's first move says it all
  # again, by which time the round is out.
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

  @doc "Delivers until the queue is empty or the server stops taking. For tests and `Send now`."
  def drain(limit \\ 10_000, now_ms \\ System.os_time(:millisecond)),
    do: limit |> drain_counting(now_ms) |> elem(0)

  @doc "One batch for the sender: `{last result, how many rows were sent}`."
  def deliver_batch(limit, now_ms \\ System.os_time(:millisecond)),
    do: drain_counting(limit, now_ms)

  # Every tournament that has something waiting, each in its own order. What
  # comes back is the worst of how they went: one tournament's refused key
  # is said, and the others' rows have gone out all the same.
  defp drain_counting(limit, now_ms) do
    waiting = pending_by_tournament()

    results =
      for tournament <- Tournaments.list(), is_map_key(waiting, tournament.id) do
        {tournament, drain_tournament(tournament, limit, now_ms)}
      end

    sent = results |> Enum.map(fn {_t, {_result, sent}} -> sent end) |> Enum.sum()
    several? = length(results) > 1

    result =
      results
      |> Enum.map(fn {tournament, {result, _sent}} -> {rank(result), tournament, result} end)
      |> Enum.max_by(&elem(&1, 0), fn ->
        {0, nil, if(configured?(), do: :empty, else: :unconfigured)}
      end)
      |> then(fn
        {2, _tournament, {:delay, _}} ->
          min_wait =
            results
            |> Enum.flat_map(fn
              {_t, {{:delay, wait}, _s}} -> [wait]
              _other -> []
            end)
            |> Enum.min()

          {:delay, min_wait}

        {_rank, tournament, result} ->
          if several?, do: named(result, tournament), else: result
      end)

    {result, sent}
  end

  defp drain_tournament(tournament, limit, now_ms) do
    if BroadcastDelay.delay_seconds(tournament) > 0 do
      drain_delayed_tournament(tournament, limit, now_ms)
    else
      drain_live_tournament(tournament, limit, now_ms)
    end
  end

  defp drain_live_tournament(tournament, limit, now_ms) do
    do_drain_live(tournament, limit, now_ms, :empty, 0)
  end

  defp do_drain_live(_tournament, 0, _now_ms, last, sent), do: {last, sent}

  defp do_drain_live(tournament, remaining, now_ms, _last, sent) do
    case step(tournament, now_ms) do
      {:sent, _entry} = done ->
        do_drain_live(tournament, remaining - 1, now_ms, done, sent + 1)

      {:rejected, _entry} = done ->
        do_drain_live(tournament, remaining - 1, now_ms, done, sent)

      {:superseded, _entry} = done ->
        # Superseded rows do no HTTP I/O; do not burn the HTTP batch budget.
        do_drain_live(tournament, remaining, now_ms, done, sent)

      other ->
        {other, sent}
    end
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
            case deliver_entry(entry, tournament, now_ms) do
              {:superseded, _e} ->
                {:cont, {:empty, sent, min_wait}}

              {:sent, _e} ->
                {:cont, {:empty, sent + 1, min_wait}}

              {:sent_partial, _e, wait_ms} ->
                {:cont, {:empty, sent + 1, min_wait(min_wait, wait_ms)}}

              {:delay, wait_ms} ->
                {:cont, {:empty, sent, min_wait(min_wait, wait_ms)}}

              {:rejected, _e} ->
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

  defp rank({:blocked, _reason}), do: 5
  defp rank({:retry, _reason, _wait}), do: 4
  defp rank({:delay, _wait}), do: 2
  defp rank(:empty), do: 1
  defp rank(:unconfigured), do: 0
  # The batch limit was reached with rows still waiting.
  defp rank(_more), do: 3

  # With several tournaments, a refusal says whose it is.
  defp named({:blocked, reason}, tournament),
    do: {:blocked, {:tournament, Tournaments.title(tournament), reason}}

  defp named({:retry, reason, wait}, tournament),
    do: {:retry, {:tournament, Tournaments.title(tournament), reason}, wait}

  defp named(result, _tournament), do: result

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
