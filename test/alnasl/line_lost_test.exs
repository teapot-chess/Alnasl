defmodule Alnasl.LineLostTest do
  @moduledoc """
  The line to a board lost (Arkab's `{:line_lost, %{why, detail}}`, sent
  after `:disconnected`): the arbiter reads one loss once, the debug log
  says why in the reader's language, with Arkab's own words underneath.
  """

  use Alnasl.HallCase

  alias Alnasl.BoardLog
  alias AlnaslWeb.BoardLogWords

  setup do
    BoardLog.clear_all()
    on_exit(&BoardLog.clear_all/0)
    :ok
  end

  defp driver(board, event),
    do: send(Alnasl.BoardServer.whereis(board.id), {:driver, board.id, event})

  defp lines(board, kind), do: board.id |> BoardLog.list() |> Enum.filter(&(&1.kind == kind))

  defp disconnects, do: Enum.count(log_kinds(), &(&1 == "board.disconnected"))

  test "the cable out: one disconnect for the arbiter, the reason in the debug log" do
    board = fake_dgt("FAKE1", %{round: 1, board_no: 1})
    eventually(fn -> Boards.snapshot(board.id).status == :waiting_start end)

    driver(board, :disconnected)
    driver(board, {:line_lost, %{why: :gone, detail: "enxio on COM7"}})

    eventually(fn -> lines(board, "line.lost") != [] end)

    assert [%{level: :warn, cat: :connection, tech: "enxio on COM7"} = line] =
             lines(board, "line.lost")

    assert BoardLogWords.text(line) =~ "the cable or the USB adapter is out"
    assert disconnects() == 1
    refute "line.lost" in log_kinds()
  end

  test "the real driver, cable pulled: the reason arrives, the disconnect is said once" do
    board = fake_dgt("FAKE1", %{round: 1, board_no: 1})
    eventually(fn -> Boards.snapshot(board.id).status == :waiting_start end)
    Arkab.Transport.Fake.unplug("FAKE1")

    eventually(fn -> lines(board, "line.lost") != [] end, 8_000)
    eventually(fn -> disconnects() == 1 end)
    assert [%{data: %{why: why}} | _] = lines(board, "line.lost")
    assert why in [:gone, :not_answering, :stopped]
    refute "line.lost" in log_kinds()
  end

  test "every reason has its own sentence, and Dutch ones" do
    for why <- [:gone, :not_answering, :stopped, :something_new] do
      line = %{kind: "line.lost", data: %{why: why}}
      en = BoardLogWords.text(line)
      nl = Gettext.with_locale(AlnaslWeb.Gettext, "nl", fn -> BoardLogWords.text(line) end)
      assert en =~ "line to the board went"
      assert nl != en
    end
  end

  test "an odd message is not a crash" do
    board = fake_dgt("FAKE1", %{round: 1, board_no: 1})
    eventually(fn -> Boards.snapshot(board.id).status == :waiting_start end)
    driver(board, {:line_lost, %{why: "tea", detail: nil}})
    eventually(fn -> lines(board, "line.lost") != [] end)
    assert Boards.snapshot(board.id).status == :waiting_start
  end
end
