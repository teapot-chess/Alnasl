defmodule Alnasl.Housekeeper do
  @moduledoc """
  Periodic retention pruning for SQLite tables that grow monotonically during
  multi-day tournaments (`outbox` and `events`).

  By default, runs every 6 hours (first run 5 minutes after boot):
  - Prunes `sent` and `superseded` outbox rows older than 48 hours (`outbox_retention_hours`).
  - Prunes arbiter log `events` older than 14 days (`log_retention_days`) and caps at 20,000 rows.
  - Prunes, with the log, what boards could not take in (`Alnasl.Bridges.Waiting`).
  """

  use GenServer

  require Logger

  alias Alnasl.{Log, Outbox}

  @default_interval_ms 6 * 3_600 * 1_000
  @default_initial_delay_ms 5 * 60 * 1_000
  @default_outbox_hours 48
  @default_log_days 14

  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc "Runs one pruning pass immediately and returns `%{outbox: n, log_age: m, log_cap: k}`."
  def run_now(opts \\ []) do
    outbox_hours =
      Keyword.get(
        opts,
        :outbox_hours,
        Application.get_env(:alnasl, :outbox_retention_hours, @default_outbox_hours)
      )

    log_days =
      Keyword.get(
        opts,
        :log_days,
        Application.get_env(:alnasl, :log_retention_days, @default_log_days)
      )

    outbox_deleted = Outbox.prune_hours(outbox_hours)
    log_age_deleted = Log.prune_days(log_days)
    log_cap_deleted = Log.prune()
    Alnasl.Bridges.Waiting.prune_days(log_days)

    %{outbox: outbox_deleted, log_age: log_age_deleted, log_cap: log_cap_deleted}
  end

  @impl true
  def init(opts) do
    interval_ms =
      Keyword.get(
        opts,
        :interval_ms,
        Application.get_env(:alnasl, :housekeeper_interval_ms, @default_interval_ms)
      )

    initial_delay_ms = Keyword.get(opts, :initial_delay_ms, @default_initial_delay_ms)

    if interval_ms != :disabled do
      Process.send_after(self(), :prune, initial_delay_ms)
    end

    {:ok, %{interval_ms: interval_ms}}
  end

  @impl true
  def handle_info(:prune, %{interval_ms: interval_ms} = state) do
    try do
      result = run_now()

      if result.outbox + result.log_age + result.log_cap > 0 do
        Logger.info(
          "housekeeper: pruned outbox=#{result.outbox} log_age=#{result.log_age} log_cap=#{result.log_cap}"
        )
      end
    rescue
      error ->
        Logger.warning("housekeeper: pruning skipped: #{Exception.message(error)}")
    catch
      :exit, reason ->
        Logger.warning("housekeeper: pruning skipped: #{inspect(reason)}")
    end

    if is_integer(interval_ms) and interval_ms > 0 do
      Process.send_after(self(), :prune, interval_ms)
    end

    {:noreply, state}
  end

  def handle_info(_other, state), do: {:noreply, state}
end
