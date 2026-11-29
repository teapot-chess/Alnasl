defmodule Alnasl.CaptureFlagTest do
  @moduledoc """
  Moves read back from the box's own recording are said as that, not as a
  PGN nobody attached. Games kept before 0.26.3 carry `imported` for both;
  the game's source tells them apart.
  """
  use ExUnit.Case, async: true

  alias Alnasl.Games
  alias Alnasl.Games.Game
  alias AlnaslWeb.Words

  defp game(source, flag),
    do: %Game{source: source, plies: Jason.encode!([%{"san" => "e4", "flags" => [flag]}])}

  test "a recovered line is the box's recording; a PGN attached by hand stays a PGN" do
    assert [%{flags: [:capture]}] = Games.plies(game(nil, "capture"))
    assert [%{flags: [:capture]}] = Games.plies(game("board", "imported"))
    assert [%{flags: [:imported]}] = Games.plies(game("pgn", "imported"))
  end

  test "the words say where the move came from" do
    refute Words.flag(:capture) == Words.flag(:imported)
  end
end
