defmodule Alnasl.Destination.Delivery do
  @moduledoc """
  One round of sending, tournament by tournament.

  A destination sends for several tournaments, and each has its own key,
  its own page, its own code. What one of them is told must not decide what
  happens to the others, so a round comes back as **an answer per
  tournament** (`each/3`) and `Alnasl.Destination.Sender` keeps the pauses
  apart. `worst/2` makes one answer of them for whoever wants only that.
  """

  alias Alnasl.Tournaments
  alias Alnasl.Tournaments.Tournament

  @typedoc """
  Whose answer it is (a tournament's id, or `:all` when it is about the
  destination as a whole), where the sending stopped, how much went out.
  """
  @type answer :: {integer() | :all, Alnasl.Destination.result(), non_neg_integer()}

  @doc """
  Runs `fun` for each tournament and gives the answers. With `named?` a
  refusal says whose it is. A crash is that tournament's answer and nobody
  else's.
  """
  @spec each([%Tournament{}], boolean(), (%Tournament{} -> {term(), non_neg_integer()})) ::
          [answer()]
  def each(tournaments, named?, fun) do
    Enum.map(tournaments, fn tournament ->
      {result, sent} =
        try do
          fun.(tournament)
        rescue
          error -> {{:retry, {:crash, Exception.message(error)}, nil}, 0}
        end

      {tournament.id, if(named?, do: named(result, tournament), else: result), sent}
    end)
  end

  defp named({:blocked, reason}, tournament),
    do: {:blocked, {:tournament, Tournaments.title(tournament), reason}}

  defp named({:retry, reason, wait}, tournament),
    do: {:retry, {:tournament, Tournaments.title(tournament), reason}, wait}

  defp named(result, _tournament), do: result

  @doc """
  The answers as one: the worst result (of several waits, the shortest) and
  everything that went out. `none` is the result when nobody answered.
  """
  @spec worst([answer()], Alnasl.Destination.result()) ::
          {Alnasl.Destination.result(), non_neg_integer()}
  def worst(answers, none) do
    sent = answers |> Enum.map(&elem(&1, 2)) |> Enum.sum()

    result =
      answers
      |> Enum.map(&elem(&1, 1))
      |> Enum.max_by(&rank/1, fn -> none end)

    {with({:delay, _wait} <- result, do: {:delay, shortest(answers)}), sent}
  end

  @doc "The shortest `{:delay, wait}` among the answers, or `nil`."
  @spec shortest([answer()]) :: pos_integer() | nil
  def shortest(answers) do
    Enum.min(for({_id, {:delay, wait}, _sent} <- answers, do: wait), fn -> nil end)
  end

  @doc "How bad a result is: 5 a refusal, 0 nothing to send to."
  def rank({:blocked, _reason}), do: 5
  def rank({:retry, _reason, _wait}), do: 4
  def rank({:delay, _wait}), do: 2
  def rank(:empty), do: 1
  def rank(:unconfigured), do: 0
  # There is more waiting.
  def rank(_more), do: 3
end
