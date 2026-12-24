defmodule Alnasl.Destination.Sender do
  @moduledoc """
  The process that sends for one destination (`Alnasl.Destination`).

  It owns nothing that matters: what is waiting is in the database, and the
  destination's `deliver_each/1` works from there. What this process adds is
  patience - the pause after a failure that doubles up to a minute, the
  thirty seconds between tries when a credential is refused, the short wait
  that lets a burst of moves go out as one - and an honest account of how
  things stand: connected or not, the last success, the last error.

  The pauses are kept **for each tournament**: one that is refused waits by
  itself, and the moves of the others go out as they come. Only trouble with
  the destination as a whole (`:all`: a crash, or "too many requests" where
  that counts for the whole box) stops everything. How things stand is the
  worst of the pauses there are, and `:pauses` in the status has each.

  Each delivery runs in a task, so the process can always answer how things
  stand, also while a request hangs on a dead line. One task at a time: a
  destination is never sent to twice at once, which is what keeps a game's
  messages in order.
  """

  use GenServer

  alias Alnasl.{Destination, Log, Settings}
  alias Alnasl.Destination.Delivery

  @topic "outbox"
  @max_backoff 60_000
  @blocked_retry 30_000

  def start_link(opts) do
    destination = Keyword.fetch!(opts, :destination)
    name = Keyword.get(opts, :name) || Destination.sender(destination)
    GenServer.start_link(__MODULE__, destination, name: name)
  end

  @doc """
  `%{state, last_ok, last_error, next_try_at, pauses}` of the sender registered
  as `name`. `pauses` is `%{tournament id | :all => %{state, reason, until}}`.
  """
  def status(name) do
    case Process.whereis(name) do
      nil -> idle()
      pid -> GenServer.call(pid, :status)
    end
  catch
    # The sender did not answer. That is not a reason to say nothing.
    :exit, _reason -> idle()
  end

  defp idle, do: %{state: :idle, last_ok: nil, last_error: nil, next_try_at: nil, pauses: %{}}

  # --- the process -------------------------------------------------------------

  @impl true
  def init(destination) do
    # Stopped between two things, not in the middle of one: this process
    # writes to the log, and a writer killed mid-statement leaves SQLite
    # locked for everybody else. See `terminate/2` for the batch that is out.
    Process.flag(:trap_exit, true)
    Settings.subscribe()
    send(self(), :send_now)

    {:ok,
     %{
       destination: destination,
       keys: [Destination.enabled_key(destination) | destination.setting_keys()],
       state: :idle,
       last_ok: nil,
       last_error: nil,
       next_try_at: nil,
       pauses: %{},
       # The next look of its own accord, and the short wait that gathers.
       timer: nil,
       gather: nil,
       task: nil,
       # What came in while a batch was out: `nil`, `:deliver` or `:send_now`.
       again: nil
     }}
  end

  @impl true
  def handle_call(:status, _from, s) do
    {:reply, Map.take(s, [:state, :last_ok, :last_error, :next_try_at, :pauses]), s}
  end

  @impl true
  # "Send now", and a change of the settings: no pause, no gathering.
  def handle_info(:send_now, %{task: nil} = s), do: {:noreply, s |> forget_pauses() |> start()}
  def handle_info(:send_now, s), do: {:noreply, %{s | again: :send_now}}

  def handle_info({:setting, key}, s) do
    if key in s.keys, do: handle_info(:send_now, s), else: {:noreply, s}
  end

  # Already gathering: it goes with the rest.
  def handle_info(:deliver, %{gather: gather} = s) when gather != nil, do: {:noreply, s}

  # A wake-up while a batch is out: look again when it is back.
  def handle_info(:deliver, %{task: task} = s) when task != nil,
    do: {:noreply, %{s | again: s.again || :deliver}}

  # Whoever is waiting out a pause is left alone (`start/1`), and so is the
  # whole destination when the pause is everybody's.
  def handle_info(:deliver, s) do
    case s.destination.coalesce_ms() do
      0 -> {:noreply, start(s)}
      wait -> {:noreply, %{s | gather: Process.send_after(self(), :gathered, wait)}}
    end
  end

  def handle_info(:gathered, s), do: look(%{s | gather: nil})
  def handle_info(:retry, s), do: look(%{s | timer: nil})

  def handle_info({ref, answers}, %{task: ref} = s) when is_list(answers) do
    Process.demonitor(ref, [:flush])
    {:noreply, s |> finish(answers) |> again()}
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, %{task: ref} = s) do
    {:noreply, s |> finish([{:all, {:retry, {:crash, inspect(reason)}, nil}, 0}]) |> again()}
  end

  def handle_info(_other, s), do: {:noreply, s}

  # A batch that is out is waited for, not abandoned: what it writes when
  # the destination answers (a row marked sent, a place in the queue) should
  # not be cut in two by the sender being stopped under it.
  @impl true
  def terminate(_reason, %{task: ref}) when is_reference(ref) do
    receive do
      {^ref, _result} -> :ok
      {:DOWN, ^ref, :process, _pid, _reason} -> :ok
    after
      4_000 -> :ok
    end
  end

  def terminate(_reason, _state), do: :ok

  defp look(%{task: nil} = s), do: {:noreply, start(s)}
  defp look(s), do: {:noreply, %{s | again: s.again || :deliver}}

  defp again(%{again: what} = s) do
    if what, do: send(self(), what)
    %{s | again: nil}
  end

  # The pauses are over; what they were about is still said until it is
  # answered, and a pause that comes again is as long as it had become.
  defp forget_pauses(s) do
    if function_exported?(s.destination, :forget_waits, 0), do: s.destination.forget_waits()
    %{s | pauses: Map.new(s.pauses, fn {id, pause} -> {id, %{pause | until: nil}} end)}
  end

  defp start(%{destination: destination} = s) do
    now = DateTime.utc_now()
    waiting = for {id, %{until: until}} <- s.pauses, later?(until, now), do: id

    cond do
      :all in waiting ->
        s

      # A spare box sends nothing: the results are the active box's to send
      # (`Alnasl.Takeover`).
      Destination.enabled?(destination) and Alnasl.Takeover.driving?() ->
        skip = MapSet.new(waiting)

        task =
          Task.Supervisor.async_nolink(Alnasl.TaskSupervisor, fn ->
            try do
              destination.deliver_each(skip)
            rescue
              error -> [{:all, {:retry, {:crash, Exception.message(error)}, nil}, 0}]
            end
          end)

        # What this batch takes along needs no look of its own any more.
        %{s | task: task.ref, gather: cancel(s.gather)}

      # Switched off: quiet, and no stale error left standing.
      s.state == :idle and s.last_error == nil ->
        s

      true ->
        s = %{s | timer: cancel(s.timer), pauses: %{}}
        broadcast(%{s | state: :idle, last_error: nil, next_try_at: nil})
    end
  end

  defp later?(nil, _now), do: false
  defp later?(until, now), do: DateTime.after?(until, now)

  defp cancel(nil), do: nil

  defp cancel(timer) do
    Process.cancel_timer(timer)
    nil
  end

  defp finish(s, answers) do
    now = DateTime.utc_now()
    sent = answers |> Enum.map(&elem(&1, 2)) |> Enum.sum()

    # Whoever was asked has a new answer; whoever was left alone keeps its
    # pause. A pause that is over and whose tournament has nothing to send
    # any more is over for good.
    kept = Map.filter(s.pauses, fn {_id, %{until: until}} -> later?(until, now) end)

    pauses =
      for {id, result, _sent} <- answers, pause = pause(result, s.pauses[id], now), into: kept do
        {id, pause}
      end

    if Enum.any?(answers, fn {_id, result, _sent} -> Delivery.rank(result) == 3 end),
      do: send(self(), :deliver)

    s
    |> Map.merge(%{task: nil, pauses: pauses})
    |> then(&if(sent > 0, do: %{&1 | last_ok: DateTime.utc_now(:second)}, else: &1))
    |> say(sent)
    |> wake(Delivery.shortest(answers), now)
  end

  defp pause({:retry, reason, wait}, before, now) do
    backoff = (before && before.backoff) || 1_000

    %{
      state: :offline,
      reason: reason,
      until: DateTime.add(now, wait || backoff, :millisecond),
      backoff: min(backoff * 2, @max_backoff)
    }
  end

  defp pause({:blocked, reason}, _before, now) do
    %{
      state: :blocked,
      reason: reason,
      until: DateTime.add(now, @blocked_retry, :millisecond),
      backoff: 1_000
    }
  end

  defp pause(_other, _before, _now), do: nil

  # How things stand: the worst pause there is; without one, connected as
  # soon as something was taken.
  defp say(s, sent) do
    worst =
      s.pauses
      |> Map.values()
      |> Enum.max_by(&{&1.state == :blocked, -DateTime.to_unix(&1.until, :millisecond)}, fn ->
        nil
      end)

    {state, reason, next} =
      cond do
        worst -> {worst.state, worst.reason, worst.until}
        sent > 0 -> {:connected, nil, nil}
        s.state == :connected -> {:connected, nil, nil}
        true -> {:idle, nil, nil}
      end

    if state != s.state do
      case state do
        :offline -> log(s, :warn, "offline", %{reason: inspect(reason)})
        :blocked -> log(s, :error, "blocked", %{reason: inspect(reason)})
        :connected -> if s.state != :idle, do: log(s, :info, "online", %{})
        :idle -> :ok
      end
    end

    said = %{s | state: state, last_error: reason, next_try_at: next}
    if said == s, do: s, else: broadcast(said)
  end

  # One timer for whatever comes first: the end of a pause, or a move that
  # the broadcast delay lets go.
  defp wake(s, delay, now) do
    waits =
      for({_id, %{until: until}} <- s.pauses, do: DateTime.diff(until, now, :millisecond)) ++
        List.wrap(delay)

    timer =
      if waits != [], do: Process.send_after(self(), :retry, max(Enum.min(waits), 0) + 1)

    cancel(s.timer)
    %{s | timer: timer}
  end

  # The results server keeps the log lines it always had; the others say
  # which destination they are about.
  defp log(%{destination: Alnasl.Destination.OpenResults}, level, what, data),
    do: Log.add(level, "outbox." <> what, data)

  defp log(%{destination: destination}, level, what, data),
    do: Log.add(level, "destination." <> what, Map.put(data, :destination, destination.id()))

  defp broadcast(s) do
    Phoenix.PubSub.broadcast(Alnasl.PubSub, @topic, :outbox_changed)
    s
  end
end
