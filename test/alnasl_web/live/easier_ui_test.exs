defmodule AlnaslWeb.EasierUiTest do
  @moduledoc """
  The easier screens of 0.34.0: Live says what the round is waiting for and
  leads there, the next round is not the first button while games are still
  on, only those who may enter a result get the menu for it, "Not set up"
  leads to Setup, the tour is offered on Live only, and the phone page puts
  the hall's own address first.
  """

  use AlnaslWeb.SiteCase

  import AlnaslWeb.AccountHelpers

  alias Alnasl.{Halls, Tables}
  alias AlnaslWeb.Access

  defp board_on(number) do
    board = fake_dgt("FAKE1", %{round: 1, board_no: number})
    eventually(fn -> Boards.snapshot(board.id).connected? end)
    board
  end

  describe "readiness on Live" do
    test "boards without a table number: the badge says so and leads to numbering", %{conn: conn} do
      board = board_on(1)
      play_on("FAKE1", board.id, ~w(e4 e5))
      {:ok, view, _html} = live(conn, ~p"/")

      # Board 1 is the only one, so nothing is missing in between: the one
      # thing the round waits for is the table number.
      assert has_element?(view, "#round-ready[href='/boards/number']", "no table number")
      # Something does need somebody: the numbering.
      refute has_element?(view, "#needs-nobody")
    end

    test "numbered, the hall is ready and nothing needs anybody", %{conn: conn} do
      board = board_on(1)
      {:ok, _} = Tables.set_table(board, 1)
      play_on("FAKE1", board.id, ~w(e4 e5))
      {:ok, view, _html} = live(conn, ~p"/")

      refute has_element?(view, "#round-ready[href='/boards/number']")
      assert has_element?(view, "#needs-nobody")
    end
  end

  describe "the next round" do
    test "folded behind 'still playing' while a game is on, the first button once all are over",
         %{conn: conn} do
      board = board_on(3)
      play_on("FAKE1", board.id, ~w(e4 e5))
      {:ok, view, _html} = live(conn, ~p"/round/1")

      assert has_element?(view, "#next-round-menu summary", "Round 1 is still playing")
      assert has_element?(view, "#next-round-menu #next-round")

      Boards.set_result(board.id, "1-0")

      eventually_html(view, fn _ ->
        not has_element?(view, "#next-round-menu") and has_element?(view, "#next-round")
      end)
    end

    test "one round only: no row of round buttons with one button in it", %{conn: conn} do
      board_on(3)
      {:ok, view, _html} = live(conn, ~p"/round/1")
      refute has_element?(view, "[role=group][aria-label=Rounds]")
    end
  end

  describe "the result menu on a tile" do
    test "a viewer has none; an arbiter has it", %{conn: conn} do
      owner = first_owner()
      hall = Halls.own()
      viewer = member(hall, user_fixture("viewer@example.org"), "viewer")
      board = board_on(3)
      play_on("FAKE1", board.id, ~w(e4 e5))

      {:ok, view, _html} = live(log_in(conn, viewer, hall), ~p"/round/1")
      assert has_element?(view, "#tile-3")
      refute has_element?(view, "#tile-menu-3")

      {:ok, view, _html} = live(log_in(build_conn(), owner, hall), ~p"/round/1")
      assert has_element?(view, "#tile-menu-3 summary", "Enter the result")
    end
  end

  describe "the frame" do
    test "'Not set up' leads to Setup", %{conn: conn} do
      own_put(server_url: "", slug: "", relay_key: "")
      {:ok, view, _html} = live(conn, ~p"/boards")
      assert has_element?(view, "a#head-setup[href='/setup']")
    end

    test "a link that is set up leads to the queue, not to Setup", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/boards")
      refute has_element?(view, "#head-setup")
    end

    test "the tour is offered on Live, not on a page one came to work on", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/boards")
      refute has_element?(view, "#tour-offer")

      {:ok, view, _html} = live(conn, ~p"/")
      assert has_element?(view, "#tour-offer")
    end
  end

  describe "the phone's address" do
    test "the hall's network first, other private ranges next, Tailscale last" do
      ips = [{100, 101, 2, 3}, {172, 20, 0, 5}, {8, 8, 8, 8}, {192, 168, 1, 20}, {10, 0, 0, 7}]

      assert Enum.sort_by(ips, &Access.rank/1) == [
               {192, 168, 1, 20},
               {10, 0, 0, 7},
               {172, 20, 0, 5},
               {8, 8, 8, 8},
               {100, 101, 2, 3}
             ]
    end
  end
end
