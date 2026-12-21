defmodule Alnasl.PgnWriter do
  @moduledoc """
  Asynchronous debounced PGN file writer.

  Keeps synchronous disk I/O (`File.write` + `File.rename`) off `Alnasl.BoardServer`
  and `Alnasl.Games.save/2`. Rapid updates to the same game are coalesced inside
  a short debounce window (`debounce_ms`, default `400` ms) so hundreds of active
  boards write cleanly without stalling move tracking.

  When the process is not running, or when `:pgn_writer_sync` is configured to
  `true` (such as in tests checking PGN files immediately), `schedule/1` falls
  back to writing synchronously. Tests that run in async mode can call `flush/0`
  to drain all pending writes immediately.
  """

  use GenServer

  alias Alnasl.Games
  alias Alnasl.Games.Game

  @default_debounce_ms 400

  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc "Schedules an async debounced PGN write for `game` (or writes synchronously if configured/not running)."
  def schedule(%Game{} = game, server \\ __MODULE__) do
    if sync?() or is_nil(whereis(server)) do
      Games.write_pgn_now(game)
    else
      GenServer.cast(server, {:schedule, game})
    end
  end

  @doc "Cancels any pending debounced write for `game_id` (e.g. before deleting or moving a game)."
  def cancel(game_id, server \\ __MODULE__) when is_integer(game_id) do
    if pid = whereis(server) do
      GenServer.cast(pid, {:cancel, game_id})
    end

    :ok
  end

  @doc "Immediately writes all pending PGNs to disk and returns once complete."
  def flush(server \\ __MODULE__) do
    case whereis(server) do
      nil -> :ok
      pid -> GenServer.call(pid, :flush, 15_000)
    end
  catch
    :exit, _reason -> :ok
  end

  @doc "Returns the number of games currently queued for debounced PGN writing."
  def pending_count(server \\ __MODULE__) do
    case whereis(server) do
      nil -> 0
      pid -> GenServer.call(pid, :pending_count, 5_000)
    end
  catch
    :exit, _reason -> 0
  end

  defp sync?, do: Application.get_env(:alnasl, :pgn_writer_sync, false) == true

  defp whereis(pid) when is_pid(pid), do: if(Process.alive?(pid), do: pid)
  defp whereis(name) when is_atom(name), do: Process.whereis(name)

  # --- GenServer ---------------------------------------------------------------

  @impl true
  def init(opts) do
    Process.flag(:trap_exit, true)
    debounce_ms = Keyword.get(opts, :debounce_ms, default_debounce_ms())
    {:ok, %{pending: %{}, timers: %{}, debounce_ms: debounce_ms}}
  end

  @impl true
  def handle_cast({:schedule, %Game{id: id} = game}, state) do
    timers =
      case Map.get(state.timers, id) do
        nil ->
          ref = Process.send_after(self(), {:write, id}, state.debounce_ms)
          Map.put(state.timers, id, ref)

        _existing ->
          state.timers
      end

    {:noreply, %{state | pending: Map.put(state.pending, id, game), timers: timers}}
  end

  def handle_cast({:cancel, id}, state) do
    if ref = Map.get(state.timers, id), do: Process.cancel_timer(ref)

    {:noreply,
     %{state | pending: Map.delete(state.pending, id), timers: Map.delete(state.timers, id)}}
  end

  @impl true
  def handle_call(:flush, _from, state) do
    {:reply, :ok, flush_all(state)}
  end

  def handle_call(:pending_count, _from, state) do
    {:reply, map_size(state.pending), state}
  end

  @impl true
  def handle_info({:write, id}, state) do
    {game, pending} = Map.pop(state.pending, id)
    timers = Map.delete(state.timers, id)
    if game, do: safe_write(game)
    {:noreply, %{state | pending: pending, timers: timers}}
  end

  def handle_info(_other, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, state) do
    flush_all(state)
    :ok
  end

  defp flush_all(state) do
    for {_id, ref} <- state.timers, do: Process.cancel_timer(ref)
    for {_id, game} <- state.pending, do: safe_write(game)
    %{state | pending: %{}, timers: %{}}
  end

  defp safe_write(game) do
    Games.write_pgn_now(game)
  rescue
    _error -> :error
  catch
    :exit, _reason -> :error
  end

  defp default_debounce_ms,
    do: Application.get_env(:alnasl, :pgn_writer_debounce_ms, @default_debounce_ms)
end
