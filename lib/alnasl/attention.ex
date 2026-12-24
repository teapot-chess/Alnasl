defmodule Alnasl.Attention do
  @moduledoc """
  What about a board needs a person, worst first.

  One answer for the three places that ask: the queue at the top of Live,
  the "next board needing you" button on a board's page, and the board's own
  process, which notes since when each of these has held. A board with an
  empty answer is left alone by all three.

  Pure: it reads a map of facts (`facts/1` makes one from a board's
  snapshot, the Live page makes one from a tile) and knows nothing of words
  or pages (`AlnaslWeb.AttentionComponents` has those).
  """

  # Worst first: what stops the moves, then what may have lost one, then
  # what is only waiting for a yes.
  @kinds [
    :out_of_sync,
    :no_signal,
    :wrong_start,
    :clock_alarm,
    :clock_lost,
    :pairing,
    :move_missing,
    :missing,
    :dead,
    :phantom,
    :unseen,
    :draft,
    :result
  ]

  @bad [:out_of_sync, :no_signal, :wrong_start, :clock_alarm, :clock_lost, :pairing]

  @doc "Every kind there is, worst first."
  def kinds, do: @kinds

  @doc "Where a kind stands in the queue: 0 is the worst."
  def rank(kind), do: Enum.find_index(@kinds, &(&1 == kind)) || length(@kinds)

  @doc "How loud a kind is: `:bad`, `:warn`, or `:ok` for a result to confirm."
  def level(kind) when kind in @bad, do: :bad
  def level(:result), do: :ok
  def level(_kind), do: :warn

  @doc "The kinds that hold for a board's facts, worst first."
  def of(facts), do: Enum.filter(@kinds, &holds?(&1, facts))

  @doc "The facts of a board, from its snapshot (`Alnasl.Boards.snapshot/1`)."
  def facts(snap) do
    %{
      state: snap[:status],
      wrong_start: wrong_start(snap),
      warning: snap[:warning],
      pairing_flag: snap[:pairing_flag],
      missing: snap[:missing],
      dead: snap[:dead],
      phantoms: snap[:phantoms],
      unseen: snap[:unseen],
      draft?: snap[:draft] != nil,
      suggestion: snap[:suggestion],
      result: snap[:result]
    }
  end

  @doc """
  What stands wrong in the starting position: the mistakes the board named
  because a game was started over them, and before that any difference from
  the start while it waits for the first move.
  """
  def wrong_start(%{wrong_start: [_ | _] = findings}), do: findings
  def wrong_start(%{status: :waiting_start, plies: [], problems: [_ | _] = found}), do: found
  def wrong_start(_snap), do: []

  @doc """
  Since when each kind has held: what held before keeps its time, what is
  new gets `now`, what is over is forgotten.
  """
  def since(before, kinds, now), do: Map.new(kinds, &{&1, Map.get(before, &1, now)})

  defp holds?(:out_of_sync, facts), do: facts.state == :out_of_sync
  # A game with no board at all is `:unlinked`, not silent.
  defp holds?(:no_signal, facts), do: facts.state == :no_signal
  defp holds?(:wrong_start, facts), do: facts.wrong_start not in [nil, []]
  defp holds?(:clock_alarm, facts), do: facts.state == :clock_alarm
  defp holds?(:clock_lost, facts), do: facts.state == :clock_lost
  defp holds?(:pairing, facts), do: facts.pairing_flag not in [nil, false]
  defp holds?(:move_missing, facts), do: playing?(facts) and facts.warning == :move_missing
  # A piece gone from the start stays a question after the game, until answered.
  defp holds?(:missing, facts), do: Enum.any?(facts.missing || [], &(!&1.ack))
  defp holds?(:dead, facts), do: facts.dead not in [nil, []]
  defp holds?(:phantom, facts), do: playing?(facts) and facts.phantoms not in [nil, []]
  defp holds?(:unseen, facts), do: playing?(facts) and facts.unseen not in [nil, []]
  defp holds?(:draft, facts), do: facts.draft? == true

  defp holds?(:result, facts),
    do: playing?(facts) and facts.suggestion != nil and facts.result in [nil, ""]

  defp playing?(facts), do: facts.state != :finished
end
