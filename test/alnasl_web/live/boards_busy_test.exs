defmodule AlnaslWeb.BoardsBusyTest do
  @moduledoc """
  A page does not wait for a board that is busy: playing a long memory
  through, or stuck on its port. It shows what that board last said, and
  all busy boards cost one short wait between them.
  """

  use AlnaslWeb.SiteCase

  alias Alnasl.BoardServer

  # A process that reads its mail and answers nobody, until the test ends.
  defp busy(board) do
    pid = BoardServer.whereis(board.id)
    :ok = :sys.suspend(pid)
    on_exit(fn -> if Process.alive?(pid), do: :sys.resume(pid) end)
    pid
  end

  defp still(name) do
    {:ok, board} =
      Boards.create(%{
        name: name,
        driver: "simulator",
        port: "sim-" <> name,
        options: %{"moves" => ~w(e4 e5), "speed" => 1, "start_delay_ms" => 600_000}
      })

    board
  end

  defp took_ms(fun) do
    {microseconds, result} = :timer.tc(fun)
    {div(microseconds, 1_000), result}
  end

  test "a busy board is shown as it last said it was" do
    board = fake_dgt("FAKE1", %{round: 1, board_no: 1})
    eventually(fn -> Boards.snapshot(board.id).connected? end)
    play_on("FAKE1", board.id, ~w(e4 e5))
    eventually(fn -> length(BoardServer.last_told(board.id).plies) == 2 end)

    pid = busy(board)
    {took, [snapshot]} = took_ms(&Boards.page_snapshots/0)

    assert took < 3_000
    assert snapshot.running?
    assert snapshot.connected?
    assert Enum.map(snapshot.plies, & &1.san) == ~w(e4 e5)
    assert snapshot.hall_id == board.hall_id

    # The answer that comes too late does not land in the page's mailbox.
    :ok = :sys.resume(pid)
    id = board.id
    _ = Boards.snapshot(id)
    refute_receive {_request, %{id: ^id}}, 100
  end

  test "busy boards share one wait" do
    boards = Enum.map(~w(one two three), &still/1)
    Enum.each(boards, &busy/1)

    {took, snapshots} = took_ms(&Boards.page_snapshots/0)

    # One after another they would take a second and a half at the least.
    assert took < 1_400
    assert Enum.map(snapshots, & &1.id) == Enum.map(boards, & &1.id)
    assert Enum.all?(snapshots, & &1.running?)
  end

  test "a board that answers is shown as it is" do
    board = still("idle")

    assert Boards.page_snapshot(board.id).name == "idle"
    assert Boards.page_snapshot(board.id).running?
    assert Boards.page_snapshot(-1) == nil

    {:ok, off} = Boards.disconnect(board)
    refute Boards.page_snapshot(off).running?
  end

  test "the Boards page opens while a board is busy", %{conn: conn} do
    board = still("slow")
    busy(board)

    {took, {:ok, view, _html}} = took_ms(fn -> live(conn, ~p"/boards") end)

    # Waited for, it would be fifteen seconds a time.
    assert took < 10_000
    assert render(view) =~ "slow"
  end
end
