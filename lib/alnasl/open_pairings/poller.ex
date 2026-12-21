defmodule Alnasl.OpenPairings.Poller do
  @moduledoc """
  Asks the pairing programs, on time.

  Once a second this process looks which links are due - each at the pace
  its pairing program asked for (`poll_seconds`, five by default) - and
  asks them, one after the other, in a task: a request that hangs on a dead
  line does not keep this process from answering, and a link is never asked
  twice at once.

  A link that does not answer is asked again after a pause that doubles up
  to a minute, and at once when the arbiter says so. A link whose code was
  refused is not asked at all (`Alnasl.OpenPairings.polled?/1`): that is
  for the arbiter.

  When the listing says the arbiter has asked something of the boards
  (board link revision 2), the commands are fetched and carried out
  (`Alnasl.OpenPairings.Commands`) in the same task.

  When a link is new, and whenever the number of boards a tournament has
  been given changes, the pairing program is told about the box (`POST
  /box`), so its settings page can say which box is which.
  """

  use GenServer

  alias Alnasl.{OpenPairings, Tournaments}

  @tick 1_000
  @max_backoff 60_000
  @force_cooldown_ms 5_000

  def start_link(_opts \\ []), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc "Ask every link now, whatever its pace or pause."
  def poll_now do
    if pid = Process.whereis(__MODULE__), do: send(pid, :poll_now)
    :ok
  end

  @doc """
  Ask one link right now (without `ETag`), debounced to at most once every
  #{div(@force_cooldown_ms, 1000)} seconds per link. Used when a board is linked
  to a round/board whose pairing is not cached locally yet.
  """
  def poll_link(link_id) when is_integer(link_id) do
    if pid = Process.whereis(__MODULE__), do: send(pid, {:poll_link, link_id})
    :ok
  end

  def poll_link(_other), do: :ok

  @impl true
  def init(_arg) do
    # Stopped between two conversations, not in the middle of one (as
    # `Alnasl.Destination.Sender` is): see `terminate/2`.
    Process.flag(:trap_exit, true)

    # A box from before one tournament was one row may hold two rows of
    # one tournament, reached through two codes: made one before anybody
    # is asked anything.
    try do
      Alnasl.OpenPairings.Duplicates.merge_all()
    rescue
      error ->
        Alnasl.Log.add(:error, "tournament.merge_failed", %{reason: Exception.message(error)})
    end

    # A box from before one hall played one tournament or one group may
    # have a hall playing two: it keeps the one its boards are on.
    try do
      Alnasl.HallPlay.tidy()
    rescue
      error ->
        Alnasl.Log.add(:error, "hall.tidy_failed", %{reason: Exception.message(error)})
    end

    Process.send_after(self(), :tick, 200)
    # `due`: link id => monotonic ms; `backoff`: link id => ms; `told`: link
    # id => what the pairing program was last told about the box.
    {:ok,
     %{task: nil, due: %{}, backoff: %{}, told: %{}, forced_at: %{}, force_ids: MapSet.new()}}
  end

  @impl true
  def handle_info(:tick, state) do
    Process.send_after(self(), :tick, @tick)
    {:noreply, run(state)}
  end

  def handle_info(:poll_now, state), do: {:noreply, run(%{state | due: %{}, backoff: %{}})}

  def handle_info({:poll_link, link_id}, state) do
    now = System.monotonic_time(:millisecond)
    last = Map.get(state.forced_at, link_id)

    if last != nil and now - last < @force_cooldown_ms do
      {:noreply, state}
    else
      state = %{
        state
        | due: Map.delete(state.due, link_id),
          backoff: Map.delete(state.backoff, link_id),
          forced_at: Map.put(state.forced_at, link_id, now),
          force_ids: MapSet.put(state.force_ids, link_id)
      }

      {:noreply, run(state)}
    end
  end

  def handle_info({ref, results}, %{task: ref} = state) do
    Process.demonitor(ref, [:flush])
    now = System.monotonic_time(:millisecond)

    state =
      Enum.reduce(results, %{state | task: nil}, fn {id, result, pace, told}, state ->
        case result do
          {:ok, _link} ->
            %{
              state
              | due: Map.put(state.due, id, now + pace),
                backoff: Map.delete(state.backoff, id),
                told: if(told, do: Map.put(state.told, id, told), else: state.told)
            }

          {:error, {:rate_limited, wait}} ->
            %{state | due: Map.put(state.due, id, now + wait)}

          {:error, _reason} ->
            wait = Map.get(state.backoff, id, pace)

            %{
              state
              | due: Map.put(state.due, id, now + wait),
                backoff: Map.put(state.backoff, id, min(wait * 2, @max_backoff))
            }
        end
      end)

    {:noreply, state}
  end

  def handle_info({:DOWN, ref, :process, _pid, _reason}, %{task: ref} = state),
    do: {:noreply, %{state | task: nil}}

  def handle_info(_other, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, %{task: ref}) when is_reference(ref) do
    receive do
      {^ref, _results} -> :ok
      {:DOWN, ^ref, :process, _pid, _reason} -> :ok
    after
      4_000 -> :ok
    end
  end

  def terminate(_reason, _state), do: :ok

  defp run(%{task: task} = state) when task != nil, do: state

  defp run(state) do
    now = System.monotonic_time(:millisecond)

    due =
      for link <- Tournaments.links(),
          OpenPairings.polled?(link),
          # A link nobody has asked yet is due now. (Not "at 0": the monotonic
          # clock is free to be negative, and on some machines it is.)
          Map.get(state.due, link.id, now) <= now,
          do: link

    case due do
      [] ->
        state

      links ->
        told = state.told
        force_ids = state.force_ids
        ran_ids = MapSet.new(links, & &1.id)

        task =
          Task.Supervisor.async_nolink(Alnasl.TaskSupervisor, fn ->
            Enum.map(links, &ask(&1, told[&1.id], MapSet.member?(force_ids, &1.id)))
          end)

        %{state | task: task.ref, force_ids: MapSet.difference(force_ids, ran_ids)}
    end
  end

  # `{link id, result, pace in ms, what the pairing program was told | nil}`.
  defp ask(link, told, force?) do
    result =
      try do
        OpenPairings.poll(link, force: force?)
      rescue
        error -> {:error, {:crash, Exception.message(error)}}
      end

    # What the arbiter asked of the boards from OpenPairings (revision 2),
    # when the listing says something waits.
    with {:ok, fresh} <- result do
      try do
        Alnasl.OpenPairings.Commands.run(fresh)
      rescue
        error ->
          Alnasl.Log.add(:error, "command.failed", %{reason: Exception.message(error)})
      end
    end

    counts = OpenPairings.board_counts(link)

    told =
      with {:ok, _link} <- result,
           true <- counts != told,
           :ok <- OpenPairings.tell(link) do
        counts
      else
        _no -> nil
      end

    pace =
      case result do
        {:ok, fresh} -> fresh.poll_seconds * 1000
        _error -> link.poll_seconds * 1000
      end

    {link.id, result, pace, told}
  end
end
