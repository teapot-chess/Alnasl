defmodule Alnasl.Bridges.Waiting do
  @moduledoc """
  Events a bridge sent for a board whose process could not take them: it was
  starting, restarting, or fell over. A bridge deletes what is acknowledged,
  so they are saved here first (`keep/3`), and the board's driver takes them
  in, in order, before anything newer, as soon as it runs
  (`Alnasl.Driver.Remote`). One board that is down holds up no other.

  ## An event that cannot be taken in

  A board that falls over on an event would do so again at every start. So the
  tries are counted: after a first failure the events go one at a time, and
  the one that has failed `@tries` times is set aside. It stays in the table
  for whoever looks into it (`Alnasl.Housekeeper` clears it with the log), the
  log says so, and the board goes on with the rest.

  ## Not for ever

  A board that stays down says a clock reading and a poll a second. Above
  `@most` rows a board the oldest of those go first - the next one restates
  them - and positions only when there is nothing else left.
  """

  use Ecto.Schema

  import Ecto.Query, only: [from: 2]

  require Logger

  alias Alnasl.Repo

  @tries 3
  @batch 200
  @most 20_000

  schema "bridge_events" do
    field :bridge_id, :integer
    field :board, :string
    field :seq, :integer
    field :kind, :string
    field :event, :string
    field :tries, :integer, default: 0
    field :set_aside_at, :utc_datetime
  end

  @doc """
  Saves `events` (`Arkab.Protocol`'s maps, as they came) for the bridge's
  board `name`. An event that is here already is not taken twice.
  """
  def keep(bridge_id, name, events) do
    rows =
      for event <- events do
        %{
          bridge_id: bridge_id,
          board: name,
          seq: event["s"],
          kind: event["e"]["k"],
          event: Jason.encode!(event)
        }
      end

    # SQLite takes a limited number of values in one statement.
    for some <- Enum.chunk_every(rows, @batch) do
      Repo.insert_all(__MODULE__, some,
        on_conflict: :nothing,
        conflict_target: [:bridge_id, :seq]
      )
    end

    trim(bridge_id, name)
  end

  @doc "How many events wait for the bridge's board `name`."
  def count(bridge_id, name), do: bridge_id |> waiting(name) |> Repo.aggregate(:count)

  @doc """
  The next events for the board, oldest first, counted as tried: up to a
  batch, or one alone when the board has fallen over on them before. `[]` when
  nothing waits.
  """
  def next(bridge_id, name) do
    rows = Repo.all(from e in waiting(bridge_id, name), order_by: e.seq, limit: @batch)

    case rows do
      [] ->
        []

      [%{tries: tries} = first | _] when tries >= @tries ->
        set_aside(first)
        next(bridge_id, name)

      [%{tries: tries} = first | _] when tries > 0 ->
        tried([first])

      rows ->
        rows |> Enum.take_while(&(&1.tries == 0)) |> tried()
    end
  end

  defp tried(rows) do
    ids = Enum.map(rows, & &1.id)
    Repo.update_all(from(e in __MODULE__, where: e.id in ^ids), inc: [tries: 1])
    rows
  end

  defp set_aside(%__MODULE__{} = row) do
    Logger.error("bridge #{row.bridge_id}: event #{row.seq} of board #{row.board} set aside")

    Repo.update_all(from(e in __MODULE__, where: e.id == ^row.id),
      set: [set_aside_at: DateTime.utc_now(:second)]
    )

    Alnasl.Bridges.set_aside(row.bridge_id, row.board)
  end

  @doc "The board has taken `rows` in: saved, so gone from here."
  def taken(rows) do
    ids = Enum.map(rows, & &1.id)
    Repo.delete_all(from e in __MODULE__, where: e.id in ^ids)
    :ok
  end

  @doc "Everything kept for a bridge, or for one of its boards, dropped: it is gone or switched off."
  def drop(bridge_id), do: Repo.delete_all(from e in __MODULE__, where: e.bridge_id == ^bridge_id)

  def drop(bridge_id, name),
    do:
      Repo.delete_all(from e in __MODULE__, where: e.bridge_id == ^bridge_id and e.board == ^name)

  @doc "Clears what was set aside more than `days` ago; how many."
  def prune_days(days) do
    before = DateTime.add(DateTime.utc_now(:second), -days, :day)
    {n, _} = Repo.delete_all(from e in __MODULE__, where: e.set_aside_at < ^before)
    n
  end

  defp waiting(bridge_id, name) do
    from e in __MODULE__,
      where: e.bridge_id == ^bridge_id and e.board == ^name and is_nil(e.set_aside_at)
  end

  # Some room is made at once, not a row at every event.
  defp trim(bridge_id, name) do
    over = count(bridge_id, name) - most()

    if over > 0 do
      want = over + div(most(), 10)
      restated = from e in waiting(bridge_id, name), where: e.kind in ["clk", "poll"]
      left = want - drop_oldest(restated, want)
      lost = if left > 0, do: drop_oldest(waiting(bridge_id, name), left), else: 0

      Logger.warning(
        "bridge #{bridge_id}: board #{name} is down for long; #{want - left} clock readings and #{lost} other events dropped"
      )
    end

    :ok
  end

  defp drop_oldest(query, n) do
    ids = from e in query, order_by: e.seq, limit: ^n, select: e.id
    {gone, _} = Repo.delete_all(from e in __MODULE__, where: e.id in subquery(ids))
    gone
  end

  defp most, do: Application.get_env(:alnasl, :bridge_waiting_most, @most)
end
