defmodule AlnaslWeb.TwoArbitersTest do
  @moduledoc "Two arbiters at once, and what the game page says and does."
  use AlnaslWeb.SiteCase
  @moduletag :capture_log

  import Alnasl.LinkHelpers

  alias Alnasl.{Chess, FakeOpenPairings, Tournaments}

  # The messages only, so that a failure prints one line and not the page.
  defp said(html),
    do:
      Regex.scan(~r/<[^>]*id="flash[^>]*>.*?<\/div>/s, html)
      |> Enum.join(" ")
      |> String.replace(~r/<[^>]+>/, " ")
      |> String.replace(~r/\s+/, " ")

  test "two arbiters both answer 'move the boards to round 2': the boards are at round 2", %{
    conn: conn
  } do
    board = fake_dgt("FAKE1", %{round: 1, board_no: 1})
    eventually(fn -> Boards.snapshot(board.id).connected? end)
    game = Games.ensure(1, 1)
    Games.finish(game, "1-0")
    own_put(round: 1)

    {:ok, a, _} = live(conn, ~p"/")
    {:ok, b, _} = live(conn, ~p"/")
    # The question on both screens says round 2.
    for v <- [a, b], do: assert(render(v) =~ "to round 2?")

    # What a click sends once the question is answered: the round it asked about.
    assert has_element?(a, "[phx-click=next_round][phx-value-n='2'][phx-value-at='1']")
    params = %{"t" => to_string(own().id), "n" => "2", "at" => "1"}
    render_click(a, "next_round", params)
    assert Tournaments.get!(own().id).round == 2
    # A second later B, whose question was open all the time, says yes to "round 2".
    Process.sleep(600)
    _ = render(b)
    render_click(b, "next_round", params)

    assert Tournaments.get!(own().id).round == 2,
           "the boards are at round #{Tournaments.get!(own().id).round}"
  end

  test "two arbiters both take back the last move: one move is gone", %{conn: conn} do
    board = fake_dgt("FAKE1", %{round: 1, board_no: 2})
    eventually(fn -> Boards.snapshot(board.id).connected? end)
    play_on("FAKE1", board.id, ~w(e4 e5 Nf3 Nc6))
    {:ok, a, _} = live(conn, ~p"/round/1/board/2")
    {:ok, b, _} = live(conn, ~p"/round/1/board/2")
    assert has_element?(b, "#tool-undo[phx-value-plies='4']")
    render_click(a, "undo", %{"plies" => "4"})
    assert render_click(b, "undo", %{"plies" => "4"}) =~ "Nothing was taken back"
    assert sans(board.id) == ~w(e4 e5 Nf3)
  end

  test "'Take them back' takes back the guessed moves, also when a move came after them", %{
    conn: conn
  } do
    game = Games.ensure(1, 3, %{})

    plies =
      for {san, i} <- Enum.with_index(~w(e4 e5 Nf3 Nc6)),
          do: %{san: san, flags: if(i >= 2, do: [:guessed, :alone], else: []), clock: nil}

    Games.apply_event(game, {:moves, plies}, System.os_time(:millisecond))
    board = fake_dgt("FAKE1")
    eventually(fn -> Boards.snapshot(board.id).connected? end)
    set_pieces("FAKE1", List.last(boards_after(~w(e4 e5 Nf3 Nc6))))

    eventually(fn ->
      Boards.snapshot(board.id).raw ==
        Position.to_text(List.last(boards_after(~w(e4 e5 Nf3 Nc6))))
    end)

    {:ok, _} = Boards.link(board, 1, 3)
    eventually(fn -> Boards.snapshot(board.id).status in [:live, :recovered] end)

    {:ok, view, _} = live(conn, ~p"/round/1/board/3")
    view |> element("#review-guess") |> render_click()
    assert has_element?(view, "#choice-undo")

    # The confirm box is open; White plays on.
    set_pieces("FAKE1", List.last(boards_after(~w(e4 e5 Nf3 Nc6 Bc4))))
    eventually(fn -> length(sans(board.id)) == 5 end)
    render_click(view, "choice_undo", %{})
    # Announced: moves 3 and 4 are taken back. So either they are, or nothing is.
    left = sans(board.id)
    assert left in [~w(e4 e5), ~w(e4 e5 Nf3 Nc6 Bc4)], "left: #{inspect(left)}"
  end

  describe "a board switched off on the Boards page" do
    setup %{conn: conn} do
      board = fake_dgt("FAKE1", %{round: 1, board_no: 2})
      eventually(fn -> Boards.snapshot(board.id).connected? end)
      play_on("FAKE1", board.id, ~w(e4 e5 Nf3 Nc6))
      Boards.disconnect(Boards.get!(board.id))
      eventually(fn -> not Boards.running?(board.id) end)
      {:ok, view, _} = live(conn, ~p"/round/1/board/2")
      {:ok, view: view}
    end

    test "'Undo last move' does not say a move was taken back", %{view: view} do
      html = render_click(view, "undo", %{})
      assert Games.sans(Games.current(own().id, 1, 2)) == ~w(e4 e5 Nf3 Nc6)
      assert said(html) =~ "not connected"
    end

    test "changing move 3 to a legal move does not say it is illegal", %{view: view} do
      assert has_element?(view, "#edit-move-form"), "the tool is not offered"
      html = view |> form("#edit-move-form", edit: %{ply: "3", san: "Nc3"}) |> render_submit()
      assert said(html) =~ "not connected"
    end

    test "a good position does not say it is a bad one", %{view: view} do
      assert has_element?(view, "#set-fen-form"), "the tool is not offered"
      html = view |> form("#set-fen-form", position: %{fen: Chess.start_fen()}) |> render_submit()
      assert said(html) =~ "not connected"
    end
  end

  test "moving a board to a number another board is playing asks first, or at least says so", %{
    conn: conn
  } do
    one = fake_dgt("FAKE1", %{round: 1, board_no: 1})
    two = fake_dgt("FAKE2", %{round: 1, board_no: 2})
    for b <- [one, two], do: eventually(fn -> Boards.snapshot(b.id).connected? end)
    play_on("FAKE2", two.id, ~w(d4 d5 c4))

    {:ok, view, _} = live(conn, ~p"/round/1/board/1")
    result = view |> form("#board-link-form", board_link: %{board_no: "2"}) |> render_submit()
    after_two = Boards.get!(two.id)

    assert after_two.board_no == 2 or inspect(result) =~ two.name,
           "board 2's own board was unlinked in the middle of its game (#{inspect({after_two.round, after_two.board_no})}); " <>
             "the page said only: Board linked to board 2"

    # Named, and nothing done yet; Cancel leaves it so.
    assert has_element?(view, "#relink-request", two.name)
    assert after_two.board_no == 2
    view |> element("#relink-cancel") |> render_click()
    refute has_element?(view, "#relink-request")
    assert Boards.get!(two.id).board_no == 2

    # And with a yes it is moved.
    view |> form("#board-link-form", board_link: %{board_no: "2"}) |> render_submit()
    view |> element("#relink-confirm") |> render_click()
    assert Boards.get!(one.id).board_no == 2
    assert Boards.get!(two.id).board_no == nil
  end

  test "a board moved to a free number is moved without a question", %{conn: conn} do
    one = fake_dgt("FAKE1", %{round: 1, board_no: 1})
    {:ok, view, _} = live(conn, ~p"/round/1/board/1")
    view |> form("#board-link-form", board_link: %{board_no: "7"}) |> render_submit()
    assert Boards.get!(one.id).board_no == 7
  end

  test "the PGN page says that the official result stays when the PGN has another", %{conn: conn} do
    own_put(document: ~s({"rounds": []}))
    game = Games.ensure(1, 3)
    Games.close_official(game, "1-0")

    {:ok, view, _} = live(conn, ~p"/pgn")
    pgn = ~s([White "A"]\n[Black "B"]\n[Round "1.3"]\n[Result "0-1"]\n\n1. e4 e5 0-1)
    view |> form("#paste-form", paste: %{text: pgn}) |> render_submit()
    view |> element("#attach-all") |> render_click()
    html = view |> element("#attach-all-yes") |> render_click()

    assert said(html) =~ "another result for board 3"
    assert %{result: "1-0", official: "1-0"} = Games.current(own().id, 1, 3)
  end

  test "attaching a PGN to a game with an official result keeps the official result" do
    pairing_program()
    open = linked(17, name: "Open", boards: 2)
    game = Games.ensure(open.id, 1, 1, Games.pairing_attrs(Tournaments.board(open.id, 1, 1)))
    {_g, _} = Games.apply_event(game, {:moves, [%{san: "e4", flags: [], clock: nil}]}, 1_000)

    FakeOpenPairings.boards(17, 1, fn boards ->
      Enum.map(boards, &if(&1["board"] == 1, do: Map.put(&1, "result", "1-0"), else: &1))
    end)

    poll()
    assert %{official: "1-0", result: "1-0"} = Games.current(open.id, 1, 1)

    # The scoresheet, typed in without a result.
    {:ok, _} =
      Boards.attach_pgn(open.id, 1, 1, %{moves: ~w(e4 e5 Nf3), result: "*", headers: %{}})

    poll()
    now = Games.current(open.id, 1, 1)

    assert now.result == "1-0",
           "the box says #{inspect(now.result)}, OpenPairings said #{inspect(now.official)}"
  end
end
