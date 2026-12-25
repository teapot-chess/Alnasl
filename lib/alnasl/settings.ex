defmodule Alnasl.Settings do
  @moduledoc """
  What the arbiter set up for the box as a whole, kept in the database so it
  survives the plug being pulled: the language, the box's name and the
  tracker's timings.

  What belongs to a tournament - its results page and relay key, its Lichess
  round, the round in play - is the tournament's (`Alnasl.Tournaments`): a
  box serves more than one.

  The PIN is not here: it is `Alnasl.AccessPin`'s, in a file of its own.
  Alnasl 0.17 and before kept a salted hash under "pin", retired at the
  first start since.
  """

  import Ecto.Query

  alias Alnasl.{Cache, Repo}
  alias Alnasl.Settings.Setting

  @defaults %{
    "box_name" => "Alnasl",
    "locale" => "en",
    "pin" => nil,
    "auto_suggest" => false,
    "new_game_on_setup" => "unpaired",
    "clock_heartbeat_s" => 20,
    "capture_cap_mb" => 4096,
    # Setup > Advanced: the board debug log beside each board (`Alnasl.BoardLog`).
    "board_debug_log" => false,
    "tracker" => %{},
    # Simple mode (`AlnaslWeb.Mode`): what a new installation starts with.
    # One that was in use before simple mode existed was given "full" when
    # it was upgraded (the `ui_mode` migration).
    "ui_mode" => "simple"
  }

  @topic "settings"

  def subscribe, do: Phoenix.PubSub.subscribe(Alnasl.PubSub, @topic)

  @doc "Clears the in-memory ETS settings cache (used for test isolation)."
  def clear_cache, do: Cache.clear(Cache.settings_table())

  @doc "A setting, or its default."
  def get(key) when is_binary(key) do
    if cache_active?() do
      case :ets.lookup(Cache.settings_table(), key) do
        [{^key, value}] ->
          value

        [] ->
          value = fetch_db(key)
          :ets.insert(Cache.settings_table(), {key, value})
          value
      end
    else
      fetch_db(key)
    end
  rescue
    ArgumentError -> fetch_db(key)
  end

  defp fetch_db(key) do
    case Repo.get(Setting, key) do
      nil -> Map.get(@defaults, key)
      %Setting{value: json} -> Jason.decode!(json)
    end
  end

  @doc "Several settings in one query, as a map."
  def get_many(keys) do
    if cache_active?() do
      table = Cache.settings_table()

      {hits, misses} =
        Enum.reduce(keys, {%{}, []}, fn key, {hits, misses} ->
          case :ets.lookup(table, key) do
            [{^key, value}] -> {Map.put(hits, key, value), misses}
            [] -> {hits, [key | misses]}
          end
        end)

      if misses == [] do
        hits
      else
        fetched = fetch_many_db(misses)
        for {k, v} <- fetched, do: :ets.insert(table, {k, v})
        Map.merge(hits, fetched)
      end
    else
      fetch_many_db(keys)
    end
  rescue
    ArgumentError -> fetch_many_db(keys)
  end

  defp fetch_many_db(keys) do
    stored =
      Setting
      |> where([s], s.key in ^keys)
      |> Repo.all()
      |> Map.new(&{&1.key, Jason.decode!(&1.value)})

    Map.new(keys, &{&1, Map.get(stored, &1, Map.get(@defaults, &1))})
  end

  def put(key, value) when is_binary(key) do
    Repo.insert!(%Setting{key: key, value: Jason.encode!(value)},
      on_conflict: {:replace, [:value]},
      conflict_target: :key
    )

    if cache_active?(), do: safe_ets_insert(key, value)
    Phoenix.PubSub.broadcast(Alnasl.PubSub, @topic, {:setting, key})
    :ok
  end

  @doc "Deletes a stored setting so it reverts to its default."
  def delete(key) when is_binary(key) do
    Repo.delete_all(from s in Setting, where: s.key == ^key)
    if cache_active?(), do: safe_ets_delete(key)
    Phoenix.PubSub.broadcast(Alnasl.PubSub, @topic, {:setting, key})
    :ok
  end

  def put_many(map), do: Enum.each(map, fn {key, value} -> put(to_string(key), value) end)

  # Skip global ETS when a test runs against an isolated dynamic Repo (e.g. MigrationTest).
  defp cache_active? do
    Repo.get_dynamic_repo() == Repo and :ets.whereis(Cache.settings_table()) != :undefined
  end

  defp safe_ets_insert(key, value) do
    :ets.insert(Cache.settings_table(), {key, value})
  rescue
    ArgumentError -> :ok
  end

  defp safe_ets_delete(key) do
    :ets.delete(Cache.settings_table(), key)
  rescue
    ArgumentError -> :ok
  end

  # --- reading what was typed -------------------------------------------------

  @doc """
  Reads what an arbiter pastes: a bare slug, or a link to the tournament on
  the results site (`https://host/t/<slug>/...`). `{server_url | nil, slug}`.
  """
  def parse_tournament(text) do
    text = String.trim(text || "")

    case URI.parse(text) do
      %URI{scheme: scheme, host: host, path: path} = uri
      when scheme in ["http", "https"] and is_binary(host) ->
        slug =
          case String.split(path || "", "/", trim: true) do
            ["t", slug | _] -> slug
            ["api", "tournaments", slug | _] -> slug
            _other -> ""
          end

        port = if uri.port in [80, 443, nil], do: "", else: ":#{uri.port}"
        {"#{scheme}://#{host}#{port}", slug}

      _not_a_link ->
        {nil, text}
    end
  end

  @doc "The address as it is used: scheme added, trailing slash removed."
  def normalize_url(text) do
    text = String.trim(text || "")

    cond do
      text == "" ->
        ""

      String.starts_with?(text, ["http://", "https://"]) ->
        String.trim_trailing(text, "/")

      String.starts_with?(text, ["localhost", "127.", "192.168.", "10."]) ->
        "http://" <> String.trim_trailing(text, "/")

      true ->
        "https://" <> String.trim_trailing(text, "/")
    end
  end

  # --- the tracker -------------------------------------------------------------

  @doc "The tracker options: its defaults with what the arbiter changed."
  def tracker_opts do
    stored = get("tracker") || %{}

    Enum.reduce(Alnasl.Tracker.defaults(), [], fn {key, default}, acc ->
      case Map.get(stored, Atom.to_string(key)) do
        nil ->
          acc

        value when is_integer(default) and is_integer(value) and value >= 0 ->
          [{key, value} | acc]

        value when is_boolean(default) and is_boolean(value) ->
          [{key, value} | acc]

        value when key == :promotion_default and value in ~w(q r b n) ->
          [{key, String.to_existing_atom(value)} | acc]

        _bad ->
          acc
      end
    end)
  end
end
