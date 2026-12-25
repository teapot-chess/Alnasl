defmodule AlnaslWeb.DebugTest do
  @moduledoc """
  The Debug page: in the menu for arbiters only, with Full debug on or off,
  live on a board with a game and on one without, quiet about bytes until
  asked, and over an old recording a line at a time.
  """

  use AlnaslWeb.SiteCase, async: false

  @moduletag :capture_log

  import AlnaslWeb.AccountHelpers

  alias Alnasl.{BoardFeed, BoardLog, Halls, Recorder}

  setup do
    BoardLog.clear_all()
    Settings.put("board_debug_log", true)

    on_exit(fn ->
      BoardLog.clear_all()
      Settings.put("board_debug_log", false)
    end)

    :ok
  end

  defp ready(attrs \\ %{round: 1, board_no: 2}) do
    board = fake_dgt("FAKE1", attrs)
    status = if attrs[:round], do: :waiting_start, else: :unlinked

    eventually(fn ->
      s = Boards.snapshot(board.id)
      s.status == status and s.connected? and s.raw != nil
    end)

    board
  end

  defp rows(view), do: view |> element("#feed-rows") |> render()

  # Whoever has the page open sees a board that says something.
  defp hears(view, text),
    do: eventually_html(view, fn _ -> has_element?(view, "#feed-rows", text) end)

  describe "Full debug on" do
    test "a move is on the page as the board said it, with what Alnasl made of it", %{conn: conn} do
      board = ready()
      {:ok, view, _html} = live(conn, ~p"/debug/#{board.id}")
      assert has_element?(view, "#nav a[href='/debug']")
      assert has_element?(view, "#debug-connected.ok")

      play_on("FAKE1", board.id, ~w(e4))
      hears(view, "e2 is empty.")
      hears(view, "e4 has a white pawn.")
      hears(view, "1.e4")

      # No bytes until somebody wants them.
      refute has_element?(view, "#feed-table th.raw")
      refute rows(view) =~ "8E 00 05"
      view |> element("#feed-raw") |> render_click()
      assert has_element?(view, "#feed-table th.raw")
      assert rows(view) =~ "8E 00 05 24 01"
      view |> element("#feed-raw") |> render_click()
      refute has_element?(view, "#feed-table th.raw")
    end

    test "a line picked is taken apart, and shows both boards as they were then", %{conn: conn} do
      board = ready()
      {:ok, view, _html} = live(conn, ~p"/debug/#{board.id}")
      play_on("FAKE1", board.id, ~w(e4))
      hears(view, "1.e4")
      view |> element("#feed-raw") |> render_click()

      # The emulated board says the new square first.
      view |> element("#feed-rows tr", "e4 has a white pawn.") |> render_click()
      bytes = view |> element("#feed-bytes") |> render()
      assert bytes =~ "a square changed"
      assert bytes =~ "5 bytes long"
      assert bytes =~ "e4"
      assert bytes =~ "white pawn"
      # Two pawns for a moment, and Alnasl has the one on e2.
      assert has_element?(view, "#debug-differ", "Different on e4.")

      # The next line with the arrow keys; the same line again lets go of it.
      view |> element("#feed-scroll") |> render_hook("step", %{"dir" => "on"})
      assert has_element?(view, "#feed-rows tr.on", "e2 is empty.")
      assert has_element?(view, "#debug-differ", "The same.")
      view |> element("#feed-rows tr.on") |> render_click()
      refute has_element?(view, "#feed-rows tr.on")
    end

    test "questions are kept apart until asked for", %{conn: conn} do
      board = ready()
      {:ok, view, _html} = live(conn, ~p"/debug/#{board.id}")
      # The driver asks for the whole board every few seconds.
      BoardFeed.heard(Boards.get(board.id), {:raw, :tx, <<0x42>>})
      BoardFeed.heard(Boards.get(board.id), {:note, "marker"})
      hears(view, "marker")
      refute rows(view) =~ "Alnasl asks"
      view |> element("#feed-cat-questions") |> render_click()
      assert rows(view) =~ "Alnasl asks: the whole board"

      view |> element("#feed-cat-questions") |> render_click()
      refute rows(view) =~ "Alnasl asks"
      assert rows(view) =~ "marker"
    end

    test "paused, the list stands still and counts; a note lands in both", %{conn: conn} do
      board = ready()
      {:ok, view, _html} = live(conn, ~p"/debug/#{board.id}")
      play_on("FAKE1", board.id, ~w(e4))
      hears(view, "1.e4")
      view |> element("#debug-pause") |> render_click()

      view |> form("#debug-note", note: %{text: "lifted it on purpose"}) |> render_submit()
      eventually_html(view, fn _ -> has_element?(view, "#debug-pause", "Go on (1 new)") end)
      refute rows(view) =~ "lifted it on purpose"
      view |> element("#debug-pause") |> render_click()
      assert rows(view) =~ "Note: lifted it on purpose"

      assert [%{path: _} | _] = files = Recorder.current(board.id)
      assert Enum.any?(files, &(File.read!(&1.path) =~ "lifted it on purpose"))
    end

    test "a board without a game is as good as any", %{conn: conn} do
      board = ready(%{})
      {:ok, view, _html} = live(conn, ~p"/debug/#{board.id}")
      assert has_element?(view, "#debug-note-board", "no game")
      [after_e4] = boards_after(["e4"])
      set_pieces("FAKE1", after_e4)
      hears(view, "e4 has a white pawn.")
    end

    test "damage has a line of its own and is counted", %{conn: conn} do
      board = ready()
      {:ok, view, _html} = live(conn, ~p"/debug/#{board.id}")
      row = Boards.get(board.id)
      # Before anything was asked or heard whole it could be the end of a
      # message from before the page was opened.
      BoardFeed.heard(row, {:raw, :tx, <<0x42>>})
      BoardFeed.heard(row, {:raw, :rx, <<0x00, 0x05, 0x01>>})
      BoardFeed.heard(row, {:poll, :missed})
      BoardFeed.heard(row, {:poll, :missed})
      hears(view, "No answer, 2 times in a row.")
      assert has_element?(view, "#feed-rows tr.bad", "3 bytes that fit nowhere.")
      assert has_element?(view, "#feed-stats .warn", "bytes skipped")
      assert has_element?(view, "#feed-stats .warn", "not answered")
    end

    test "with one board the page opens on it, with more there is a choice", %{conn: conn} do
      board = ready()
      to = "/debug/#{board.id}"
      assert {:error, {:live_redirect, %{to: ^to}}} = live(conn, ~p"/debug")

      {:ok, other} = Boards.create(%{name: "Spare", driver: "simulator"})
      {:ok, view, _html} = live(conn, ~p"/debug")
      assert has_element?(view, "#debug-none")
      view |> form("#debug-open", debug: %{id: other.id}) |> render_change()
      assert_patch(view, "/debug/#{other.id}")
      # No wire, no bytes to show.
      refute has_element?(view, "#feed-raw")
    end

    test "the recording so far, saved as one file and gone through again", %{conn: conn} do
      board = ready()
      play_on("FAKE1", board.id, ~w(e4 e5))
      # Read once already: the board goes on in a second file.
      Recorder.flush()
      play_on("FAKE1", board.id, ~w(Nf3), ~w(e4 e5))

      saved = conn |> get(~p"/files/capture/#{board.id}/current") |> response(200)
      assert saved =~ ~s("k":"cfg")
      assert saved |> String.split("\n", trim: true) |> Enum.count(&(&1 =~ ~s("k":"pos"))) >= 4

      {:ok, view, _html} = live(conn, ~p"/debug/#{board.id}/recording/current")
      html = render_async(view, 5_000)
      for move <- ["1.e4", "1...e5", "2.Nf3"], do: assert(html =~ move)

      # The first line is picked, and Next goes down the list.
      assert has_element?(view, "#feed-rows tr:first-child.on")
      view |> element("#debug-on") |> render_click()
      assert has_element?(view, "#feed-rows tr:nth-child(2).on")
      view |> element("#debug-back") |> render_click()
      assert has_element?(view, "#feed-rows tr:first-child.on")

      view |> element("#feed-cat-questions") |> render_click()
      assert render_async(view, 5_000) =~ "Alnasl asks"
    end

    test "a recording can be stepped through from the list; one that is not there cannot", %{
      conn: conn
    } do
      board = ready()
      Recorder.flush()
      {:ok, view, _html} = live(conn, ~p"/recordings")
      [%{name: name} | _] = Recorder.list()
      assert has_element?(view, "a[href='/debug/#{board.id}/recording/#{name}']")

      assert {:error, {:live_redirect, %{to: "/recordings"}}} =
               live(conn, ~p"/debug/#{board.id}/recording/20200101-000000.jsonl")
    end
  end

  test "in simple mode too", %{conn: conn} do
    Settings.put("ui_mode", "simple")
    board = ready()
    {:ok, home, _html} = live(conn, ~p"/boards")
    assert has_element?(home, "#nav-full_debug")
    refute has_element?(home, "#nav-recordings")

    {:ok, view, _html} = live(conn, ~p"/debug/#{board.id}")
    refute has_element?(view, "#full-mode-notice")
    assert has_element?(view, "#debug-feed")

    # From the board's own page as well.
    {:ok, game, _html} = live(conn, ~p"/round/1/board/2")
    assert has_element?(game, "#open-debug-page[href='/debug/#{board.id}']")
  end

  test "a board put on another game says so, and goes on from there", %{conn: conn} do
    board = ready()
    {:ok, view, _html} = live(conn, ~p"/debug/#{board.id}")
    play_on("FAKE1", board.id, ~w(e4))
    hears(view, "1.e4")
    Boards.link(Boards.get(board.id), 1, 5)
    hears(view, "From here: round 1, board 5, game 1.")
    eventually_html(view, fn html -> html =~ "round 1, board 5" end)
  end

  test "a bad cable does not send a page a line at a time", %{conn: conn} do
    board = ready()
    {:ok, view, _html} = live(conn, ~p"/debug/#{board.id}")
    row = Boards.get(board.id)

    # Five hundred damaged answers and as many good ones: what is on the page
    # stays a page.
    for i <- 1..500 do
      BoardFeed.heard(row, {:raw, :rx, <<0x8E, 0, 5, rem(i, 64), 0, 0xFF>>})
    end

    BoardFeed.heard(row, {:note, "last"})
    hears(view, "last")

    count =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#feed-rows tr")
      |> Enum.count()

    assert count in 300..401
  end

  describe "Full debug off" do
    test "still in the menu, no bytes on the air, and a way to turn it on", %{conn: conn} do
      board = ready()
      BoardFeed.subscribe(board.id)
      {:ok, home, _html} = live(conn, ~p"/boards")
      assert has_element?(home, "#nav a[href='/debug']")

      {:ok, view, _html} = live(conn, ~p"/debug/#{board.id}")
      view |> element("#debug-turn-off") |> render_click()
      eventually_html(view, fn _ -> has_element?(view, "#debug-off") end)
      eventually_html(home, fn _ -> not has_element?(home, "#boards-debug-toggle.on") end)
      assert has_element?(home, "#nav a[href='/debug']")
      {:ok, fresh, _html} = live(conn, ~p"/")
      assert has_element?(fresh, "#nav a[href='/debug']")
      refute has_element?(view, "#feed-table")

      # Off is off: the board plays on and nothing is sent.
      drain()
      play_on("FAKE1", board.id, ~w(e4))
      refute_received {:board_feed, _, _, _}

      {:ok, recordings, _html} = live(conn, ~p"/recordings")
      refute render(recordings) =~ "Step through"

      view |> element("#debug-turn-on") |> render_click()
      eventually_html(view, fn _ -> has_element?(view, "#debug-feed") end)
      play_on("FAKE1", board.id, ~w(e5), ~w(e4))
      hears(view, "1...e5")
    end
  end

  describe "with accounts" do
    setup do
      first_owner()
      %{hall: Halls.own(), board: ready()}
    end

    test "an arbiter has it, a viewer does not, not even by its address", %{
      conn: conn,
      hall: hall,
      board: board
    } do
      arbiter = member(hall, user_fixture("arbiter@example.org"), "arbiter")
      viewer = member(hall, user_fixture("viewer@example.org"), "viewer")

      {:ok, view, _html} = live(log_in(conn, arbiter), ~p"/debug/#{board.id}")
      assert has_element?(view, "#debug-feed")
      assert has_element?(view, "#nav a[href='/debug']")

      {:ok, seen, _html} =
        conn
        |> log_in(viewer)
        |> live(~p"/debug/#{board.id}")
        |> follow_redirect(log_in(conn, viewer))

      refute has_element?(seen, "#debug-feed")
      refute has_element?(seen, "#nav a[href='/debug']")
      # The button is not there; the event by hand is refused.
      render_hook(seen, "switch", %{})
      assert BoardLog.enabled?()

      assert {:error, {:live_redirect, %{to: "/recordings"}}} =
               conn |> log_in(viewer) |> live(~p"/debug/#{board.id}/recording/current")
    end
  end

  defp drain do
    receive do
      {:board_feed, _, _, _} -> drain()
    after
      100 -> :ok
    end
  end
end
