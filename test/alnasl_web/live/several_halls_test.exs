defmodule AlnaslWeb.SeveralHallsTest do
  @moduledoc "Several halls or tournaments on one Alnasl, and small forms."
  use AlnaslWeb.SiteCase, async: false
  @moduletag :capture_log

  import AlnaslWeb.AccountHelpers

  alias Alnasl.{Finder, Halls, Repo, Support, Tables, Tournaments}
  alias Alnasl.Destination.Cursor

  defp said(html),
    do:
      Regex.scan(~r/<[^>]*id="flash[^>]*>.*?<\/div>/s, html)
      |> Enum.join(" ")
      |> String.replace(~r/<[^>]+>/, " ")
      |> String.replace(~r/\s+/, " ")

  defp remote_board(hall, name) do
    {:ok, board} =
      Boards.create(%{name: name, driver: "remote", port: "bridge-0:#{name}", hall_id: hall.id})

    board
  end

  describe "two halls on the server" do
    setup do
      _admin = first_owner()
      server_mode()
      a = hall_fixture("Hall A")
      b = hall_fixture("Hall B")
      anna = member(a, user_fixture("a@example.org"), "arbiter")
      bob = member(b, user_fixture("b@example.org"), "arbiter")
      Finder.reset()
      on_exit(fn -> Finder.reset() end)
      %{a: a, b: b, anna: anna, bob: bob, a1: remote_board(a, "A-1"), b1: remote_board(b, "B-1")}
    end

    test "the arbiter of a hall can number that hall's boards by touching them", ctx do
      {:ok, view, _} = live(log_in(ctx.conn, ctx.anna, ctx.a), ~p"/boards/number")

      html =
        if has_element?(view, "#walk-start-form"),
          do: view |> form("#walk-start-form", walk: %{first: "1"}) |> render_submit(),
          else: "NO FORM"

      assert Finder.state().wizard != nil,
             "said: #{said(html)} (form offered: #{html != "NO FORM"})"
    end

    test "two halls number their boards at the same time, each its own", ctx do
      {:ok, view, _} = live(log_in(ctx.conn, ctx.anna, ctx.a), ~p"/boards/number")
      a2 = remote_board(ctx.a, "A-2")
      b2 = remote_board(ctx.b, "B-2")
      view |> form("#walk-start-form", walk: %{first: "1"}) |> render_submit()
      Finder.start_wizard(5, ctx.b.id)

      for board <- [ctx.a1, ctx.b1], do: Finder.touch(board.id)
      assert Finder.state(ctx.a.id).wizard.next == 2
      assert Finder.state(ctx.b.id).wizard.next == 6
      assert {Boards.get!(ctx.a1.id).table_no, Boards.get!(ctx.b1.id).table_no} == {1, 5}

      # Stopping hall B's leaves hall A's, and hall A's page never sees B's.
      Finder.stop(ctx.b.id)
      assert Finder.state(ctx.b.id).wizard == nil
      assert has_element?(view, "#walk-next", "2")
      Finder.touch(b2.id)
      Finder.touch(a2.id)
      assert Finder.state(ctx.a.id).wizard == nil
      assert {Boards.get!(a2.id).table_no, Boards.get!(b2.id).table_no} == {2, nil}
    end

    test "an arbiter of hall A does not start a run in hall B", ctx do
      viewer = member(ctx.b, ctx.anna, "viewer")
      {:ok, view, _} = live(log_in(ctx.conn, viewer, ctx.b), ~p"/boards/number")
      html = render_click(view, "start", %{"walk" => %{"first" => "1"}})
      assert said(html) =~ "not change them"
      assert Finder.state().wizard == nil
    end

    test "Delivery shows a hall the refused games of its own tournaments only", ctx do
      ta = Halls.local_tournament(ctx.a)

      game =
        Repo.insert!(%Alnasl.Games.Game{
          tournament_id: ta.id,
          round: 1,
          board_no: 7,
          white: "Secret, Player"
        })

      Repo.insert!(%Cursor{destination: "openpairings", game_id: game.id, error: "stale"})
      {:ok, view, _} = live(log_in(ctx.conn, ctx.bob, ctx.b), ~p"/outbox")

      refute has_element?(view, "#pairing-refused-#{game.id}"),
             "Hall B sees Hall A's refused game"
    end

    test "a bridge's refusal in hall A is not shown on hall B's Boards page", ctx do
      {:ok, view, _} = live(log_in(ctx.conn, ctx.bob, ctx.b), ~p"/boards")

      Phoenix.PubSub.broadcast(
        Alnasl.PubSub,
        "bridges",
        {:bridges, {:reply, 999, 1, false, "port busy in hall A"}}
      )

      Process.sleep(100)
      refute render(view) =~ "port busy in hall A"
    end
  end

  test "an arbiter who is not an admin cannot switch Lichess off for every hall (on Delivery that is refused)",
       %{conn: conn} do
    _admin = first_owner()
    a = Halls.own()
    anna = member(a, user_fixture("a2@example.org"), "arbiter")
    lichess = Alnasl.Destination.LichessBroadcast
    Alnasl.Destination.set_enabled(lichess, true)
    on_exit(fn -> Alnasl.Destination.set_enabled(lichess, false) end)
    conn = log_in(conn, anna, a)

    # On Delivery the switch is refused.
    {:ok, delivery, _} = live(conn, ~p"/outbox")
    render_click(delivery, "dest_toggle", %{"id" => "lichess"})
    assert Alnasl.Destination.enabled?(lichess)

    {:ok, setup, _} = live(conn, ~p"/setup/results")

    html =
      render_submit(setup, "save_lichess", %{
        "lichess" => %{
          "round" => "AbCdEf12",
          "token" => "lip_x",
          "round_no" => "1",
          "enabled" => "false"
        }
      })

    assert Alnasl.Destination.enabled?(lichess), "off for all halls; the page said: #{said(html)}"
  end

  test "'Number in order' keeps every board on the round its own tournament plays" do
    one = own()
    own_put(round: 4)
    other = Repo.insert!(%Tournaments.Tournament{kind: "local", name: "B-group", round: 2})
    a = fake_dgt("FAKE1", %{round: 4, board_no: 1, table_no: 1, tournament_id: one.id})
    b = fake_dgt("FAKE2", %{round: 2, board_no: 2, table_no: 2, tournament_id: other.id})

    # The Boards page passes the round of the tournament it shows.
    Tables.number_in_order(4, 1, nil)
    assert Boards.get!(a.id).round == 4
    row = Boards.get!(b.id)

    assert row.round == 2,
           "the B-group plays round 2; its board now records round #{row.round}, board #{row.board_no}"
  end

  test "an emptied Round field on Setup, This box does not move the boards to round 1", %{
    conn: conn
  } do
    own_put(round: 5)
    {:ok, view, _} = live(conn, ~p"/setup/this-box")
    view |> form("#box-form", box: %{round: ""}) |> render_submit()

    assert Tournaments.get!(own().id).round == 5,
           "round is now #{Tournaments.get!(own().id).round}"
  end

  test "switching Lichess off for one tournament leaves the other's on", %{conn: conn} do
    own_put(lichess_round_id: "AbCdEf12", lichess_token: "lip_one")

    two =
      Repo.insert!(%Tournaments.Tournament{
        kind: "local",
        name: "Two",
        round: 1,
        lichess_round_id: "XyXyXy12",
        lichess_token: "lip_two"
      })

    Alnasl.Destination.set_enabled(Alnasl.Destination.LichessBroadcast, true)
    on_exit(fn -> Alnasl.Destination.set_enabled(Alnasl.Destination.LichessBroadcast, false) end)
    {:ok, view, _} = live(conn, ~p"/setup/results")

    render_submit(view, "save_lichess", %{
      "lichess" => %{
        "round" => "AbCdEf12",
        "token" => "",
        "round_no" => "1",
        "enabled" => "false"
      }
    })

    assert Alnasl.Destination.enabled?(Alnasl.Destination.LichessBroadcast),
           "tournament #{two.name} stops going to Lichess too"
  end

  describe "the broadcast delay" do
    test "what is being typed stays when something else changes, and is what Save stores", %{
      conn: conn
    } do
      {view, id} = open_own(conn)
      view |> form("#broadcast-delay-form-#{id}", delay: %{minutes: "7.5"}) |> render_change()
      own_put(slug: "another")
      send(view.pid, {:tournaments, :changed})
      _ = render(view)
      assert has_element?(view, "#broadcast-delay-minutes-#{id}[value='7.5']")
      view |> form("#broadcast-delay-form-#{id}") |> render_submit()
      assert Tournaments.get!(id).broadcast_delay_seconds == 450
    end

    test "is set in one place, for the tournament it stands under, and says which", %{conn: conn} do
      linked = Repo.insert!(%Tournaments.Tournament{kind: "linked", name: "Club Open", round: 3})

      {:ok, results, _} = live(conn, ~p"/setup/results")
      refute has_element?(results, "[id^='delay-preset-'], [id^='broadcast-delay-']")
      assert has_element?(results, "#setup-delay-moved a[href='/setup/tournaments']")

      {:ok, view, _} = live(conn, ~p"/setup/tournaments")

      unless has_element?(view, "#tournament-toggle-#{linked.id}"),
        do: view |> element("#toggle-rest") |> render_click()

      view |> element("#tournament-toggle-#{linked.id}") |> render_click()

      assert view
             |> element("#broadcast-delay-feed-#{linked.id}")
             |> render() =~ "/broadcast/#{linked.id}/round/3/live.pgn"

      said = view |> element("#delay-preset-#{linked.id}-15") |> render_click() |> said()
      assert said =~ "Club Open is published 15 minutes behind"
      assert said =~ "online already stay there"
      assert has_element?(view, "#delay-preset-#{linked.id}-15[aria-pressed='true']")
      assert Tournaments.get!(linked.id).broadcast_delay_seconds == 900
      assert Tournaments.get!(own().id).broadcast_delay_seconds == 0
    end

    test "takes minutes: 15 is a quarter of an hour, not fifteen seconds", %{conn: conn} do
      {view, id} = open_own(conn)
      view |> form("#broadcast-delay-form-#{id}", delay: %{minutes: "15"}) |> render_submit()
      assert Tournaments.get!(id).broadcast_delay_seconds == 900

      for bad <- ["-1", "1441", "soon", ""] do
        html =
          view |> element("#broadcast-delay-form-#{id}") |> render_submit(delay: %{minutes: bad})

        assert said(html) =~ "between 0 and 1440"
      end

      assert Tournaments.get!(id).broadcast_delay_seconds == 900
    end

    test "a shorter delay is asked about, a longer one is not", %{conn: conn} do
      own_put(broadcast_delay_seconds: 900)
      {view, id} = open_own(conn)
      assert has_element?(view, "#delay-preset-#{id}-0[data-confirm*='cannot be taken back']")
      assert has_element?(view, "#delay-preset-#{id}-5[data-confirm*='to 5 minutes']")
      refute has_element?(view, "#delay-preset-#{id}-30[data-confirm]")
      refute has_element?(view, "#broadcast-delay-save-#{id}[data-confirm]")
      view |> form("#broadcast-delay-form-#{id}", delay: %{minutes: "0"}) |> render_change()
      assert has_element?(view, "#broadcast-delay-save-#{id}[data-confirm]")
    end

    # The hall's own tournament, open on the Tournaments page.
    defp open_own(conn) do
      id = own().id
      {:ok, view, _} = live(conn, ~p"/setup/tournaments")
      view |> element("#tournament-toggle-#{id}") |> render_click()
      {view, id}
    end
  end

  describe "support uploads" do
    test "one sender with many IPv6 addresses cannot shut the inbox for everybody" do
      support_admins(["help@example.org"])

      refused =
        Enum.find(1..600, fn n ->
          ip = "2001:db8::#{Integer.to_string(n, 16)}"
          match?({:error, _}, Support.receive_upload("x", %{}, ip))
        end)

      assert {:ok, _} = Support.receive_upload("a real log", %{}, "198.51.100.7"),
             "closed after #{refused} one-letter uploads from one /64 network, for up to #{Support.keep_days()} days"

      assert refused == Support.per_hour() + 1
      # An IPv4 address written the IPv6 way is that address.
      for _ <- 2..Support.per_hour(),
          do: {:ok, _} = Support.receive_upload("x", %{}, "::ffff:198.51.100.7")

      assert Support.receive_upload("x", %{}, "198.51.100.7") == {:error, :rate_limited}
      assert {:ok, _} = Support.receive_upload("x", %{}, "2001:db9::1")
    end
  end

  describe "the PGN page" do
    @pgn """
    [White "A"]
    [Black "B"]
    [Round "ROUND"]
    [Result "1-0"]

    1. e4 e5 2. Nf3 Nc6 1-0
    """

    defp paste(view, text) do
      view
      |> element("#paste-form")
      |> render_submit(%{"paste" => %{"text" => text}, "text" => text, "pgn" => text})
    end

    test "'Attach all' attaches to the board that is shown when Yes is pressed", %{conn: conn} do
      own_put(document: ~s({"rounds": []}))
      {:ok, view, _} = live(conn, ~p"/pgn")
      paste(view, String.replace(@pgn, "ROUND", "1.3"))
      assert has_element?(view, "#attach-all")
      view |> element("#attach-all") |> render_click()
      assert has_element?(view, "#attach-all-confirm")
      # The arbiter sees the wrong board and corrects it, with the question still open.
      render_change(view, "target", %{"index" => "0", "board_no" => "5"})

      if has_element?(view, "#attach-all-yes") do
        view |> element("#attach-all-yes") |> render_click()
        assert Games.current(own().id, 1, 5), "went to board 3, although the page showed board 5"
      end
    end

    test "a Round tag past 64 bits does not crash the page", %{conn: conn} do
      own_put(document: ~s({"rounds": []}))
      {:ok, view, _} = live(conn, ~p"/pgn")
      paste(view, String.replace(@pgn, "ROUND", "99999999999999999999.1"))
      if has_element?(view, "#attach-all"), do: view |> element("#attach-all") |> render_click()
      assert render(view)
    end
  end
end
