defmodule Alnasl.Cache do
  @moduledoc """
  Owns the in-memory ETS caches used on hot read paths:

  - `:alnasl_settings_cache` — read-through cache for `Alnasl.Settings`;
  - `:alnasl_tournament_docs_cache` — decoded pairing documents for `Alnasl.Tournaments`;
  - `:alnasl_broadcast_sent_cache` — last delayed OpenResults payload digest per game,
    so delayed tournaments avoid re-sending identical payloads before the next ply matures.
  """

  use GenServer

  @settings_table :alnasl_settings_cache
  @tournament_docs_table :alnasl_tournament_docs_cache
  @broadcast_sent_table :alnasl_broadcast_sent_cache

  def settings_table, do: @settings_table
  def tournament_docs_table, do: @tournament_docs_table
  def broadcast_sent_table, do: @broadcast_sent_table

  def start_link(_opts \\ []) do
    GenServer.start_link(__MODULE__, nil, name: __MODULE__)
  end

  @impl true
  def init(nil) do
    ensure_table(@settings_table, [:set, :public, :named_table, read_concurrency: true])
    ensure_table(@tournament_docs_table, [:set, :public, :named_table, read_concurrency: true])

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

  @doc "Clears all ETS caches. Primarily for test isolation."
  def clear_all do
    clear(@settings_table)
    clear(@tournament_docs_table)
    clear(@broadcast_sent_table)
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
