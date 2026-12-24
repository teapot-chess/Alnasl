defmodule Alnasl.Cache do
  @moduledoc """
  Owns the in-memory ETS caches used on hot read paths:

  - `:alnasl_settings_cache` — read-through cache for `Alnasl.Settings`;
  - `:alnasl_tournament_docs_cache` — decoded pairing documents for `Alnasl.Tournaments`;
  - `:alnasl_broadcast_sent_cache` — last delayed OpenResults payload digest per game,
    so delayed tournaments avoid re-sending identical payloads before the next ply matures;
  - `:alnasl_not_shown_cache` — the boards the results page does not show, and when
    `Alnasl.Outbox` asks about each again;
  - `:alnasl_ids_cache` — the ids of the box's own hall and own tournament (`id/2`), which
    every link on every page asks for and which never change.
  """

  use GenServer

  alias Alnasl.Repo

  @settings_table :alnasl_settings_cache
  @tournament_docs_table :alnasl_tournament_docs_cache
  @broadcast_sent_table :alnasl_broadcast_sent_cache
  @not_shown_table :alnasl_not_shown_cache
  @ids_table :alnasl_ids_cache

  def settings_table, do: @settings_table
  def tournament_docs_table, do: @tournament_docs_table
  def broadcast_sent_table, do: @broadcast_sent_table
  def not_shown_table, do: @not_shown_table

  def start_link(_opts \\ []) do
    GenServer.start_link(__MODULE__, nil, name: __MODULE__)
  end

  @impl true
  def init(nil) do
    ensure_table(@settings_table, [:set, :public, :named_table, read_concurrency: true])
    ensure_table(@tournament_docs_table, [:set, :public, :named_table, read_concurrency: true])
    ensure_table(@not_shown_table, [:set, :public, :named_table, read_concurrency: true])
    ensure_table(@ids_table, [:set, :public, :named_table, read_concurrency: true])

    ensure_table(@broadcast_sent_table, [
      :set,
      :public,
      :named_table,
      read_concurrency: true,
      write_concurrency: true
    ])

    {:ok, nil}
  end

  defp ensure_table(name, opts) do
    case :ets.whereis(name) do
      :undefined -> :ets.new(name, opts)
      _ref -> name
    end
  end

  @doc """
  The id `fun` finds, asked once: for a row that is never deleted and never
  replaced by another. One found inside a transaction is not kept, since a
  rollback would take the row away again.
  """
  def id(key, fun) do
    case known(key) do
      {:ok, id} ->
        id

      asked ->
        id = fun.()
        if asked == :unknown and not Repo.in_transaction?(), do: keep(key, id)
        id
    end
  end

  # `:off` when a test runs against a database of its own (MigrationTest).
  defp known(key) do
    if Repo.get_dynamic_repo() == Repo do
      case :ets.lookup(@ids_table, key) do
        [{^key, id}] -> {:ok, id}
        [] -> :unknown
      end
    else
      :off
    end
  rescue
    ArgumentError -> :off
  end

  defp keep(key, id) do
    :ets.insert(@ids_table, {key, id})
  rescue
    ArgumentError -> false
  end

  @doc "Clears all ETS caches. Primarily for test isolation."
  def clear_all do
    clear(@settings_table)
    clear(@tournament_docs_table)
    clear(@broadcast_sent_table)
    clear(@not_shown_table)
    clear(@ids_table)
    :ok
  end

  def clear(table) do
    if :ets.whereis(table) != :undefined do
      :ets.delete_all_objects(table)
    end

    :ok
  rescue
    ArgumentError -> :ok
  end
end
