defmodule AlnaslWeb.HallPlayLiveTest do
  @moduledoc """
  Setup's side of one hall, one tournament or one group: a second code
  asks before anything changes, Replace moves the boards and keeps the old
  one listed as set aside with the way back, a game under way asks what its
  moves are, and an account's tournaments are ticked, not picked.
  """

  use AlnaslWeb.SiteCase

  import Alnasl.LinkHelpers

  alias Alnasl.{FakeOpenPairings, HallPlay, Tables, Tournaments}

  setup do
    pairing_program()
  end

  defp add(view, code),
    do: view |> form("#code-form", link: %{code: code}) |> render_submit()

  defp board(name, table, tournament) do
    {:ok, board} =
      Boards.create(%{name: name, driver: "simulator", port: "sim-#{name}", enabled: false})

    {:ok, board} = Tables.set_table(board, table)
    {:ok, board} = Tables.assign(Boards.get!(board.id), Tournaments.get!(tournament.id))
    board
  end

  test "a second code asks first; Replace moves the boards; Setup switches back", %{conn: conn} do
    open = linked(17, name: "Open")
    a = board("A", 1, open)

    FakeOpenPairings.add_tournament(18, name: "Blitz")
    {:ok, view, _html} = live(conn, ~p"/setup/connections")
    html = add(view, FakeOpenPairings.code(18))
    assert html =~ "This hall is playing Open"

    blitz = by_remote(18)
    link = blitz.link_id
    # Nothing changed yet.
    assert Boards.get!(a.id).tournament_id == open.id

    {:ok, view, _html} = live(conn, ~p"/setup/tournaments")
    assert has_element?(view, "#hall-waiting-#{link}")
    view |> element("#hall-replace-#{link}") |> render_click()

    assert Boards.get!(a.id).tournament_id == blitz.id
    assert has_element?(view, "#aside-#{open.id}")
    assert has_element?(view, "#aside-pgn-#{open.id}")
    refute has_element?(view, "#tournament-#{open.id}")
    refute has_element?(view, "#hall-waiting-#{link}")

    view |> element("#aside-play-#{open.id}") |> render_click()
    assert Boards.get!(a.id).tournament_id == open.id
    assert has_element?(view, "#aside-#{blitz.id}")
  end

  test "a game under way: the moves are asked about, never relabelled", %{conn: conn} do
    open = linked(17, name: "Open")
    a = board("A", 1, open)
    game = Games.ensure(open.id, 1, 1, %{})
    moves = for san <- ~w(e4 e5), do: %{san: san, flags: [], clock: nil}
    {game, _} = Games.apply_event(game, {:moves, moves}, 1_000)

    add_code_quietly(18)
    blitz = by_remote(18)

    {:ok, view, _html} = live(conn, ~p"/setup/tournaments")
    view |> element("#hall-replace-#{blitz.link_id}") |> render_click()
    assert has_element?(view, "#hall-busy-#{a.id}")
    assert Boards.get!(a.id).tournament_id == open.id

    view |> element("#hall-carry-fresh") |> render_click()
    refute has_element?(view, "#hall-pending")
    assert Boards.get!(a.id).tournament_id == blitz.id
    kept = Repo.get(Alnasl.Games.Game, game.id)
    assert kept.tournament_id == open.id and kept.result == "*"
  end

  test "an account's tournaments: the arbiter ticks what the hall plays", %{conn: conn} do
    FakeOpenPairings.add_tournament(17, name: "Open")
    FakeOpenPairings.add_tournament(18, name: "Rapid")
    {:ok, view, _html} = live(conn, ~p"/setup/connections")
    html = add(view, FakeOpenPairings.account_code([17, 18]))
    assert html =~ "which one this hall plays"

    rapid = by_remote(18)
    {:ok, view, _html} = live(conn, ~p"/setup/tournaments")

    view
    |> form("#hall-choose-#{rapid.link_id}",
      choose: %{from: "#{by_remote(17).id},#{rapid.id}", ids: [to_string(rapid.id)]}
    )
    |> render_submit()

    assert [%{id: id}] = HallPlay.playing(Alnasl.Halls.own_id())
    assert id == rapid.id
    # The other one is set aside, and no longer asked about.
    assert HallPlay.waiting(Alnasl.Halls.own_id()) == []
    assert has_element?(view, "#aside-#{by_remote(17).id}")
  end

  test "the frame says something waits, on every page but Setup", %{conn: conn} do
    linked(17, name: "Open")
    add_code_quietly(18)

    {:ok, view, _html} = live(conn, ~p"/")
    assert has_element?(view, "#waiting-notice")
  end

  test "stopping a linked tournament sets it aside and unlinks its boards", %{conn: conn} do
    open = linked(17, name: "Open")
    a = board("A", 1, open)
    Boards.link(Boards.get!(a.id), 1, 1)

    {:ok, view, _html} = live(conn, ~p"/setup/tournaments")
    view |> element("#tournament-toggle-#{open.id}") |> render_click()
    assert has_element?(view, "#stop-tournament-#{open.id}")
    view |> element("#stop-tournament-#{open.id}") |> render_click()

    assert HallPlay.playing(Alnasl.Halls.own_id()) == []
    assert has_element?(view, "#aside-#{open.id}")
    updated = Boards.get!(a.id)
    assert updated.tournament_id == Tournaments.default_id()
    assert updated.board_no == nil
  end

  defp add_code_quietly(id) do
    FakeOpenPairings.add_tournament(id, name: "Blitz")
    {:ok, _link, _} = Alnasl.OpenPairings.add_code(FakeOpenPairings.code(id))
  end
end
