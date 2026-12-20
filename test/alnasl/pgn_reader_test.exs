defmodule Alnasl.PgnReaderTest do
  use ExUnit.Case, async: true

  alias Alnasl.PgnReader

  test "reads h:mm:ss, fractional seconds and mm:ss clocks" do
    text = """
    [Event "Rapid"]
    [White "A"]
    [Black "B"]

    1. e4 {[%clk 1:30:00]} e5 {[%clk 0:05:12.3]}
    2. Nf3 {[%clk 0:00:09.85]} Nc6 {[%clk 0:00:01.1259]}
    3. Bb5 {[%clk 5:30]} a6 {[%clk 04:15.5 ]}
    4. Ba4 {[%clk 90:00]} Nf6 {[%clk 1:2:3:4]}
    5. O-O {[%clk -0:01:00]} Be7 {comment [%clk 0:10:00.0] more} *
    """

    assert [game] = PgnReader.parse(text)
    assert game.moves == ~w(e4 e5 Nf3 Nc6 Bb5 a6 Ba4 Nf6 O-O Be7)

    assert game.clocks == [
             5_400_000,
             312_300,
             9_850,
             1_125,
             330_000,
             255_500,
             5_400_000,
             nil,
             nil,
             600_000
           ]
  end

  test "ignores absurdly large clock digit strings without failing" do
    huge = String.duplicate("9", 50)
    text = ~s([Event "x"]\n\n1. e4 {[%clk #{huge}:00:00]} *\n)
    assert [%{moves: ["e4"], clocks: [nil]}] = PgnReader.parse(text)
  end

  test "bundled_count matches all_bundled without replaying every move" do
    assert Alnasl.Pgn.bundled_count() == length(Alnasl.Pgn.all_bundled())
  end
end
