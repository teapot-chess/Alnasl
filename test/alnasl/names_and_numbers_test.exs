defmodule Alnasl.NamesAndNumbersTest do
  @moduledoc "Small ones: PGN there and back, undoing a numbering step."
  use Alnasl.HallCase, async: false
  @moduletag :capture_log

  alias Alnasl.{Boards, Finder, Pgn, PgnReader}

  test "a name with a quote in it survives writing and reading" do
    text =
      Pgn.write(%{
        headers: [{"White", ~s(O"Neil, Pat)}, {"Black", "B"}],
        moves: ["e4"],
        result: "*"
      })

    {games, _problems} = parsed(text)
    assert [%{headers: %{"White" => ~s(O"Neil, Pat)}}] = games
  end

  test "a line break in a name does not break the file" do
    text =
      Pgn.write(%{headers: [{"White", "A\n\n1. d4"}, {"Black", "B"}], moves: ["e4"], result: "*"})

    {games, _problems} = parsed(text)
    assert [%{moves: ["e4"]}] = games
  end

  test "undoing a numbering step gives the other board its number back" do
    Finder.reset()
    on_exit(fn -> Finder.reset() end)

    {:ok, old} =
      Boards.create(%{name: "old", driver: "dgt_serial", port: "x1", enabled: false, table_no: 1})

    {:ok, new} = Boards.create(%{name: "new", driver: "dgt_serial", port: "x2", enabled: false})
    Finder.start_wizard(1)
    Finder.touch(new.id)
    _ = Finder.state()
    assert Boards.get!(new.id).table_no == 1
    Finder.undo()
    assert Boards.get!(new.id).table_no == nil
    assert Boards.get!(old.id).table_no == 1, "table 1 has no board now"
  end

  defp parsed(text) do
    case PgnReader.parse(text) do
      {:ok, games} -> {games, []}
      {:ok, games, problems} -> {games, problems}
      {games, problems} -> {games, problems}
      games when is_list(games) -> {games, []}
    end
  end
end
