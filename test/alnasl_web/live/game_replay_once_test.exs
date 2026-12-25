defmodule AlnaslWeb.GameReplayOnceTest do
  @moduledoc """
  A board's page is loaded again every second its clock runs. The game is
  played through again only when its moves are other ones - and then it is.
  """

  use AlnaslWeb.SiteCase

  alias Alnasl.Chess

  setup %{conn: conn} do
    board = fake_dgt("FAKE1", %{round: 1, board_no: 3})
    eventually(fn -> Boards.snapshot(board.id).connected? end)
    play_on("FAKE1", board.id, ~w(d4 d5 Nc3 Nf6))
    {:ok, view, _html} = live(conn, ~p"/round/1/board/3")
    eventually(fn -> length(shown(view).fens) == 5 end)
    {:ok, board: board, view: view}
  end

  defp shown(view), do: :sys.get_state(view.pid).socket.assigns.view

  # What the page has beside its moves is what those moves give.
  defp right?(view, sans) do
    %{line: line, fens: fens, snap: snap} = shown(view)
    {:ok, plies} = Chess.replay(Chess.start_fen(), sans)

    Enum.map(snap.plies, & &1.san) == sans and
      fens == [Chess.start_fen() | Enum.map(plies, & &1.fen)] and
      length(line) == length(sans) + 1
  end

  # How often the page plays a game through while `fun` runs.
  defp replays(view, fun) do
    :erlang.trace_pattern({Chess, :replay, 2}, true, [:call_time])
    :erlang.trace(view.pid, true, [:call])
    fun.()
    render(view)
    :erlang.trace(view.pid, false, [:call])
    {:call_time, counted} = :erlang.trace_info({Chess, :replay, 2}, :call_time)
    :erlang.trace_pattern({Chess, :replay, 2}, false, [:call_time])
    counted |> Enum.filter(&(elem(&1, 0) == view.pid)) |> Enum.map(&elem(&1, 1)) |> Enum.sum()
  end

  test "a refresh without a move does not play the game through", %{view: view} do
    assert right?(view, ~w(d4 d5 Nc3 Nf6))
    assert replays(view, fn -> for _ <- 1..5, do: send(view.pid, :refresh) end) == 0
    assert right?(view, ~w(d4 d5 Nc3 Nf6))
  end

  test "a move does, and so does another game of the same length", %{view: view, board: board} do
    first = ~w(d4 d5 Nc3 Nf6)

    assert replays(view, fn ->
             play_on("FAKE1", board.id, ~w(Nf3), first)
             eventually(fn -> right?(view, first ++ ~w(Nf3)) end)
           end) > 0

    # Taken back on the board, and another move played.
    set_pieces("FAKE1", first |> boards_after() |> List.last())
    eventually(fn -> right?(view, first) end)
    play_on("FAKE1", board.id, ~w(Bg5), first)
    eventually(fn -> right?(view, first ++ ~w(Bg5)) end)
  end
end
