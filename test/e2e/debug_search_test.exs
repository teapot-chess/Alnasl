defmodule AlnaslWeb.E2E.DebugSearchTest do
  @moduledoc """
  The board debug log keeps its place (2026-12-24, a hall's arbiter: search
  for "e3", find the line, clear the search to see what happened around it,
  and be thrown back to the newest line). The place is the `.DebugFocus`
  hook's to keep, and only a browser scrolls.
  """
  use AlnaslWeb.E2ECase

  alias Alnasl.{BoardLog, Boards, Settings}

  setup do
    Settings.put("ui_mode", "full")
    Settings.put("board_debug_log", true)
    BoardLog.clear_all()
    on_exit(&BoardLog.clear_all/0)

    {:ok, board} =
      Boards.create(%{
        name: "Table A",
        driver: "simulator",
        options: %{"game" => 1},
        enabled: false
      })

    Boards.link(board, 1, 1)
    BoardLog.clear(board.id)
    # 200 readings, one square each; e3 in the middle, and once much later.
    for n <- 1..200, do: reading(board.id, if(n in [100, 160], do: "e3", else: "a6"))
    %{board: board}
  end

  defp reading(board_id, square) do
    change = {Alnasl.Position.square_index(square), nil, {:w, :p}}
    BoardLog.add(board_id, :position, "position", %{changes: [change], use: :used})
  end

  # Which lines are in sight, newest first, and where the list stands.
  @sight """
  (() => {
    const list = document.getElementById("debug-log-lines")
    const box = list.getBoundingClientRect()
    const lines = Array.from(list.querySelectorAll("li.debug-line"))
    const inSight = lines.filter(li => {
      const at = li.getBoundingClientRect()
      return at.bottom > box.top + 1 && at.top < box.bottom - 1
    })
    const top = (li) => Math.round(li.getBoundingClientRect().top - box.top) + 0
    return {
      all: lines.length,
      top: list.scrollTop,
      e3: inSight.filter(li => li.querySelector(".what").textContent.includes("e3"))
        .map(li => ({id: li.id, at: top(li)})),
      newest: inSight[0] && inSight[0].id,
      middle: inSight[5] && {id: inSight[5].id, at: top(inSight[5])}
    }
  })()
  """

  defp sight(conn) do
    evaluate(conn, "new Promise(r => setTimeout(r, 400))")
    evaluate(conn, @sight, &Process.put(:sight, &1))
    Process.get(:sight)
  end

  defp top_of(id) do
    """
    (() => {
      const top = (id) => document.getElementById(id).getBoundingClientRect().top
      return Math.round(top(#{Jason.encode!(id)}) - top("debug-log-lines")) + 0
    })()
    """
  end

  defp open(conn) do
    conn
    |> visit("/round/1/board/1?tab=debug")
    |> assert_has("body .phx-connected")
    |> assert_has("#debug-log-lines li.debug-line")
  end

  defp search(conn, text) do
    evaluate(conn, """
    (() => {
      const input = document.getElementById("debug-search")
      input.focus()
      input.value = #{Jason.encode!(text)}
      input.dispatchEvent(new Event("input", {bubbles: true}))
    })()
    """)
  end

  defp scroll(conn, top) do
    evaluate(conn, """
    (() => { document.getElementById("debug-log-lines").scrollTop = #{top} })()
    """)
  end

  test "a cleared search leaves the line it found where it was", %{conn: conn} do
    conn = conn |> open() |> search("e3")
    assert %{"all" => 2, "e3" => [%{"id" => newest, "at" => at}, _older]} = sight(conn)

    conn = search(conn, "")
    assert %{"all" => 200, "e3" => [%{"id" => ^newest, "at" => now}], "top" => top} = sight(conn)
    assert_in_delta now, at, 2
    assert top > 100
  end

  test "a picked line is the one that is kept", %{conn: conn} do
    conn = conn |> open() |> search("e3")
    assert %{"e3" => [_newest, %{"id" => older, "at" => at}]} = sight(conn)

    conn = click(conn, "##{older} .what")
    conn = search(conn, "")
    assert %{"all" => 200, "e3" => [%{"id" => ^older, "at" => now}]} = sight(conn)
    assert_in_delta now, at, 2
    assert_has(conn, "##{older}.picked")
  end

  test "a new line does not move a list that was scrolled; one at the top follows", %{
    conn: conn,
    board: board
  } do
    conn = conn |> open() |> scroll(1500)
    assert %{"middle" => %{"id" => line, "at" => at}, "all" => 200} = sight(conn)

    for n <- 1..20 do
      reading(board.id, "b6")
      evaluate(conn, "new Promise(r => setTimeout(r, 20))")
      n
    end

    assert %{"all" => 220} = sight(conn)
    evaluate(conn, top_of(line), &Process.put(:now, &1))
    assert_in_delta Process.get(:now), at, 2

    conn = scroll(conn, 0)
    sight(conn)
    %{id: id} = reading(board.id, "h6")
    assert %{"top" => top, "newest" => newest} = sight(conn)
    assert top == 0
    assert newest =~ "#{id}"
  end
end
