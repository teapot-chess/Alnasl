defmodule Alnasl.BroadcastDelay do
  @moduledoc """
  FIDE anti-cheating broadcast delay filtering for public game feeds.

  Given a tournament's `broadcast_delay_seconds` and a wall-clock `now_ms`,
  everything newer than `cutoff_ms = now_ms - delay_seconds * 1000` is withheld:

  - Moves are kept only while their `"at"` timestamp is `<= cutoff_ms`
    (plies without a timestamp, such as imported PGNs, are treated as mature).
  - Game results and `"finished"` status are hidden (status reported as `"playing"`
    in filtered state, `"live"` in `Alnasl.Games.Game`) until all moves and
    `finished_at` are `<= cutoff_ms`.
  - A clock reading goes with its move: what is sent are the clocks as they
    stood when the newest move that may be seen was played. The clocks of now
    are not: they would tell of the moves that may not.

  Arbiter UIs and `Alnasl.Destination.OpenPairings` remain real-time.
  """

  alias Alnasl.{Cache, Chess, Games, Tournaments}
  alias Alnasl.Games.Game
  alias Alnasl.Tournaments.Tournament

  @longest_seconds 86_400

  @doc """
  A delay as people say it, in minutes: `900` is `"15"`, `450` is `"7.5"`.
  Kept in seconds, never shown in them: whoever types 15 means minutes.
  """
  def minutes(seconds) when is_integer(seconds) and rem(seconds, 60) == 0,
    do: Integer.to_string(div(seconds, 60))

  def minutes(seconds) when is_integer(seconds),
    do: :erlang.float_to_binary(seconds / 60, [:compact, decimals: 2])

  @doc """
  What was typed as a delay in minutes, in whole seconds: `{:ok, seconds}`, or
  `:error` for what is no number, is below 0 or is longer than a day.
  """
  def parse_minutes(text) do
    with {minutes, ""} <-
           text |> to_string() |> String.trim() |> String.replace(",", ".") |> Float.parse(),
         true <- minutes >= 0 and minutes * 60 <= @longest_seconds do
      {:ok, round(minutes * 60)}
    else
      _bad -> :error
    end
  end

  @doc "The tournament's configured delay in seconds (`0` when live or unknown)."
  def delay_seconds(%Tournament{broadcast_delay_seconds: s}) when is_integer(s) and s > 0, do: s
  def delay_seconds(%Tournament{}), do: 0

  def delay_seconds(id) when is_integer(id) do
    case Tournaments.get(id) do
      %Tournament{} = t -> delay_seconds(t)
      nil -> 0
    end
  end

  def delay_seconds(_other), do: 0

  @doc """
  Filters `game` against `now_ms - delay_seconds * 1000`.

  Returns a map:
  - `:game` — filtered `%Alnasl.Games.Game{}` struct (safe to pass to `Games.pgn/1`)
  - `:status` — `"finished"` when mature and finished, otherwise `"playing"`
  - `:result` — game result when mature and finished, otherwise `nil`
  - `:plies` — visible raw ply maps
  - `:sans` — visible SAN strings
  - `:hidden_count` — number of withheld plies
  - `:clock` — `nil` when delayed beyond cutoff, otherwise the game's decoded clock
  - `:next_mature_ms` — milliseconds until the next withheld ply or finish matures, or `nil`
  """
  def filter_state(game, delay_seconds, now_ms \\ System.os_time(:millisecond))

  def filter_state(%Game{} = game, delay_seconds, _now_ms)
      when not is_integer(delay_seconds) or delay_seconds <= 0 do
    raw_plies = decode_plies(game.plies)

    %{
      game: game,
      status: if(game.status == "finished", do: "finished", else: "playing"),
      result: if(game.status == "finished", do: game.result),
      plies: raw_plies,
      sans: Enum.map(raw_plies, & &1["san"]),
      hidden_count: 0,
      clock: decode_clock(game.clock),
      next_mature_ms: nil
    }
  end

  def filter_state(%Game{} = game, delay_seconds, now_ms)
      when is_integer(delay_seconds) and delay_seconds > 0 and is_integer(now_ms) do
    delay_ms = delay_seconds * 1_000
    cutoff_ms = now_ms - delay_ms
    raw_plies = decode_plies(game.plies)

    visible =
      Enum.take_while(raw_plies, fn ply ->
        at = ply["at"]
        is_nil(at) or (is_integer(at) and at <= cutoff_ms)
      end)

    hidden = Enum.drop(raw_plies, length(visible))
    hidden_count = length(hidden)

    finished_at_ms = finished_at_ms(game)

    finished_mature? =
      game.status == "finished" and hidden_count == 0 and
        (is_nil(finished_at_ms) or finished_at_ms <= cutoff_ms)

    next_mature_ms =
      cond do
        hidden != [] ->
          case hd(hidden)["at"] do
            at when is_integer(at) -> max(at + delay_ms - now_ms, 1)
            _other -> nil
          end

        game.status == "finished" and is_integer(finished_at_ms) and finished_at_ms > cutoff_ms ->
          max(finished_at_ms + delay_ms - now_ms, 1)

        true ->
          nil
      end

    filtered_game =
      if finished_mature? do
        %Game{
          game
          | plies: Jason.encode!(visible),
            clock: nil
        }
      else
        %Game{
          game
          | plies: Jason.encode!(visible),
            status: "live",
            result: nil,
            suggestion: nil,
            official: nil,
            finished_at: nil,
            clock: nil
        }
      end

    %{
      game: filtered_game,
      status: if(finished_mature?, do: "finished", else: "playing"),
      result: if(finished_mature?, do: game.result),
      plies: visible,
      sans: Enum.map(visible, & &1["san"]),
      hidden_count: hidden_count,
      clock: nil,
      next_mature_ms: next_mature_ms
    }
  end

  @doc "Returns the filtered `%Alnasl.Games.Game{}` struct."
  def filter_game(%Game{} = game, delay_seconds, now_ms \\ System.os_time(:millisecond)) do
    filter_state(game, delay_seconds, now_ms).game
  end

  @doc "Milliseconds until the next hidden ply or finish timestamp matures, or `nil` if all mature."
  def next_mature_ms(%Game{} = game, delay_seconds, now_ms \\ System.os_time(:millisecond)) do
    filter_state(game, delay_seconds, now_ms).next_mature_ms
  end

  @doc """
  Builds an OpenResults live-boards payload for `game` filtered by `delay_seconds`.

  - `moves` contains only mature moves (`"at" <= cutoff_ms`).
  - `status` and `result` are omitted until `finished_at <= cutoff_ms`.
  - `white_ms` and `black_ms` are the clocks as they stood when the last of
    those moves was played, `running` the side to move since, and
    `clock_age_ms` how long ago that move left the delay - so a clock runs on
    the page as it ran in the hall, that much later. Nothing of a later
    reading, not even that there was one.
  - `behind_ms` is the delay itself, so a results site with a delay of its own
    does not count it twice.

  The ages change by the second and say nothing new: `body_digest/1` leaves
  them out. `Alnasl.Outbox` adds the `timeline` (`timeline/3`).
  """
  def delayed_body(
        %Game{} = game,
        replace?,
        delay_seconds,
        now_ms \\ System.os_time(:millisecond)
      ) do
    state = filter_state(game, delay_seconds, now_ms)

    %{"round" => game.round, "board" => game.board_no, "moves" => state.sans}
    |> Map.put("start_fen", game.start_fen || Chess.start_fen())
    |> then(fn body ->
      if state.status == "finished" do
        body
        |> Map.put("status", "finished")
        |> then(&if(state.result, do: Map.put(&1, "result", state.result), else: &1))
      else
        body
      end
    end)
    |> Map.merge(clocks_then(state, game, delay_seconds, now_ms))
    |> then(&if(replace?, do: Map.put(&1, "replace", true), else: &1))
  end

  # The clocks after the last move that may be seen.
  defp clocks_then(%{plies: []}, _game, _delay_seconds, _now_ms), do: %{}

  defp clocks_then(%{plies: plies} = state, game, delay_seconds, now_ms) do
    last = List.last(plies)
    delay_ms = max(delay_seconds, 0) * 1_000

    case clocks_of(last) do
      none when none == %{} ->
        %{}

      clocks ->
        running =
          if state.status == "finished", do: "none", else: to_move(game, length(plies))

        clocks
        |> Map.merge(%{"running" => running, "behind_ms" => delay_ms})
        |> put_age("clock_age_ms", last["at"], now_ms - delay_ms)
    end
  end

  @doc """
  What is known of the moves from number `from` on (0 is the first), oldest
  first, an entry a move: how long ago it was played and the clocks as they
  stood then (`timeline` in OpenResults' docs/live-boards-api.md). `plies` are
  the moves as stored, and only those that may be sent.
  """
  def timeline(%Game{} = game, plies, from, now_ms) do
    plies
    |> Enum.with_index(1)
    |> Enum.drop(from)
    |> Enum.map(fn {ply, number} ->
      case clocks_of(ply) do
        none when none == %{} -> none
        clocks -> Map.put(clocks, "running", to_move(game, number))
      end
      |> put_age("age_ms", ply["at"], now_ms)
    end)
  end

  @doc "How long ago the game ended, for a body that says it did."
  def finished_age(%Game{} = game, now_ms) do
    case finished_at_ms(game) do
      nil -> %{}
      at -> put_age(%{}, "finished_age_ms", at, now_ms)
    end
  end

  # A server takes up to a day (`Alnasl.Outbox.on_the_wire/2`).
  @longest_age_ms 86_400_000

  defp put_age(map, key, at, now_ms) when is_integer(at),
    do: Map.put(map, key, (now_ms - at) |> max(0) |> min(@longest_age_ms))

  defp put_age(map, _key, _unknown, _now_ms), do: map

  defp clocks_of(%{"clock" => %{} = clock}) do
    for key <- ["white_ms", "black_ms"], is_integer(clock[key]), into: %{}, do: {key, clock[key]}
  end

  defp clocks_of(_ply), do: %{}

  # Whose clock runs after that many moves: the side to move, which is not
  # White on an even number when the game began with Black to move.
  defp to_move(game, played) do
    first = (game.start_fen || Chess.start_fen()) |> String.split() |> Enum.at(1)
    if first == "b" == (rem(played, 2) == 1), do: "white", else: "black"
  end

  @doc "PGN of a single game filtered by `delay_seconds`."
  def game_pgn(%Game{} = game, delay_seconds, now_ms \\ System.os_time(:millisecond)) do
    game
    |> filter_game(delay_seconds, now_ms)
    |> Games.pgn()
  end

  @doc "PGN of all games in a round of `tournament` filtered by its `broadcast_delay_seconds`."
  def round_pgn(%Tournament{} = tournament, round, now_ms \\ System.os_time(:millisecond))
      when is_integer(round) do
    delay = delay_seconds(tournament)

    tournament.id
    |> Games.all(round)
    |> Enum.map_join("\n", &game_pgn(&1, delay, now_ms))
  end

  @doc "PGN of all games in `tournament` filtered by its `broadcast_delay_seconds`."
  def tournament_pgn(%Tournament{} = tournament, now_ms \\ System.os_time(:millisecond)) do
    tournament.id
    |> Games.rounds()
    |> Enum.map_join("\n", &round_pgn(tournament, &1, now_ms))
  end

  # --- sent digest tracking for delayed OpenResults delivery ------------------

  @doc false
  def last_sent_digest(game_id) when is_integer(game_id) do
    case :ets.lookup(Cache.broadcast_sent_table(), game_id) do
      [{^game_id, digest}] -> digest
      _none -> nil
    end
  rescue
    ArgumentError -> nil
  end

  @doc false
  def put_sent_digest(game_id, digest) when is_integer(game_id) and is_binary(digest) do
    :ets.insert(Cache.broadcast_sent_table(), {game_id, digest})
    :ok
  rescue
    ArgumentError -> :ok
  end

  @doc """
  How many moves of the game the results site has been given since the box
  started, `nil` when none: which moves still need their `timeline`.
  """
  def given(game_id) when is_integer(game_id) do
    case :ets.lookup(Cache.broadcast_sent_table(), {:given, game_id}) do
      [{_key, plies}] -> plies
      _none -> nil
    end
  rescue
    ArgumentError -> nil
  end

  @doc false
  def put_given(game_id, plies) when is_integer(game_id) and is_integer(plies) do
    :ets.insert(Cache.broadcast_sent_table(), {{:given, game_id}, plies})
    :ok
  rescue
    ArgumentError -> :ok
  end

  @doc """
  What is said when the delay is switched on over a game that is public
  already: the first `public` moves, which are online, and that no clock runs.
  The page stands still until the delay has caught up with it, and its clock
  should not go on alone towards a flag that never fell.
  """
  def standstill_body(%Game{} = game, public) do
    %{
      "round" => game.round,
      "board" => game.board_no,
      "moves" => game |> filter_state(0) |> Map.fetch!(:sans) |> Enum.take(public),
      "start_fen" => game.start_fen || Chess.start_fen(),
      "running" => "none"
    }
  end

  # What a body says, whatever the hour: an age that is a second older is not
  # news, and sending it every time would never stop.
  @ages ~w(clock_age_ms finished_age_ms timeline)

  @doc false
  def body_digest(body) when is_map(body) do
    said = body |> Map.drop(@ages) |> Jason.encode!()
    :sha256 |> :crypto.hash(said) |> Base.encode16(case: :lower)
  end

  defp finished_at_ms(%Game{finished_at: %DateTime{} = dt}),
    do: DateTime.to_unix(dt, :millisecond)

  defp finished_at_ms(_game), do: nil

  defp decode_plies(nil), do: []

  defp decode_plies(json) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, list} when is_list(list) -> list
      _bad -> []
    end
  end

  defp decode_clock(nil), do: nil

  defp decode_clock(json) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, %{} = c} -> c
      _bad -> nil
    end
  end
end
