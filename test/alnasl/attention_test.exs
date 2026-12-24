defmodule Alnasl.AttentionTest do
  @moduledoc "What about a board needs a person, worst first, and since when."

  use ExUnit.Case, async: true

  alias Alnasl.Attention

  defp facts(more) do
    Attention.facts(
      Map.merge(%{status: :live, plies: [], problems: [], result: nil}, Map.new(more))
    )
  end

  test "a game that runs by itself needs nobody" do
    assert Attention.of(facts([])) == []
    assert Attention.of(facts(status: :finished, result: "1-0", suggestion: "1-0")) == []
  end

  test "what stops the moves comes before what only waits for a yes" do
    needs =
      Attention.of(facts(status: :out_of_sync, warning: :move_missing, suggestion: "1-0"))

    assert needs == [:out_of_sync, :move_missing, :result]
    assert Enum.sort_by(needs, &Attention.rank/1) == needs
    assert Enum.map(needs, &Attention.level/1) == [:bad, :warn, :ok]
  end

  test "a finished game asks for no missing move and no result" do
    done = facts(status: :finished, warning: :move_missing, unseen: [:a_piece], result: "1-0")
    assert Attention.of(done) == []
  end

  test "a ghost piece wants somebody at the board while the game goes on" do
    ghost = [{46, {:w, :p}}]
    assert Attention.of(facts(phantoms: ghost)) == [:phantom]
    assert Attention.level(:phantom) == :warn
    assert Attention.of(facts(status: :finished, result: "1-0", phantoms: ghost)) == []
  end

  test "a piece gone from the start is a question until it is answered" do
    assert Attention.of(facts(status: :finished, missing: [%{ack: false}])) == [:missing]
    assert Attention.of(facts(missing: [%{ack: true}])) == []
  end

  test "a wrong starting position counts before the first move, and when a game was begun on it" do
    assert Attention.of(facts(status: :waiting_start, problems: [:turned])) == [:wrong_start]
    assert Attention.of(facts(wrong_start: [:turned])) == [:wrong_start]
    assert Attention.of(facts(status: :waiting_start)) == []
  end

  test "what held before keeps its time, what is over is forgotten" do
    before = Attention.since(%{}, [:no_signal], 10)
    assert before == %{no_signal: 10}

    assert Attention.since(before, [:no_signal, :result], 25) == %{no_signal: 10, result: 25}
    assert Attention.since(before, [], 30) == %{}
  end
end
