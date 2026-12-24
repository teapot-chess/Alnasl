defmodule AlnaslWeb.LoginSceneTest do
  @moduledoc """
  The picture beside the sign-in form (`AlnaslWeb.LoginScene`): its games can
  be played, its rounds are rounds, and only the web edition shows it.
  """

  use AlnaslWeb.SiteCase, async: false

  import AlnaslWeb.AccountHelpers

  alias Alnasl.{Chess, PgnReader, Position}
  alias AlnaslWeb.LoginScene
  alias AlnaslWeb.LoginScene.Games

  defp placement(squares) do
    {:ok, board} = Position.from_text(squares)
    Position.placement(board)
  end

  defp bare(san), do: String.replace(san, ~r/[+#]/, "")

  describe "the games" do
    test "are the ones in priv/games, square for square, up to where they stop" do
      stored =
        for file <- ~w(classics opera-game-1858),
            game <- PgnReader.parse(File.read!("priv/games/#{file}.pgn")),
            do: game

      for round <- Games.rounds(), game <- round do
        count = length(game.moves)
        assert count == length(game.sans)

        source =
          Enum.find(stored, fn g ->
            g.moves |> Enum.slice(game.from, count) |> Enum.map(&bare/1) ==
              Enum.map(game.sans, &bare/1)
          end)

        assert source, "no stored game has #{inspect(game.sans)}"

        {:ok, plies} =
          Chess.replay(Chess.start_fen(), Enum.take(source.moves, game.from + count))

        boards = for ply <- [%{fen: Chess.start_fen()} | plies], do: hd(String.split(ply.fen))

        # `play/2` moves pieces by the text the browser gets, knowing no rules.
        seen = Enum.scan([game.start | game.moves], &Games.play(&2, &1))
        assert Enum.map(seen, &placement/1) == Enum.drop(boards, game.from)
      end
    end

    test "board 1 is played from the start to mate, the others join later" do
      for [first | others] <- Games.rounds() do
        assert first.from == 0
        assert placement(first.start) == "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR"
        assert String.ends_with?(List.last(first.sans), "#")
        assert length(others) == 3
        assert Enum.all?(others, &(&1.from > 0 and &1.moves != []))
      end
    end

    test "a castling, an en passant and a promotion say everything that moves" do
      start =
        "r...k..r" <>
          "P......." <>
          String.duplicate(".", 8) <>
          "...pP..." <>
          String.duplicate(".", 24) <> "R...K..R"

      assert "r...k..r" <> _ = after_short = Games.play(start, "e1g1+h1f1")
      assert String.ends_with?(after_short, "R....RK.")
      assert start |> Games.play("e1c1+a1d1") |> String.ends_with?("..KR...R")
      assert start |> Games.play("a7a8=Q") |> String.starts_with?("Q...k..r........")
      assert start |> Games.play("e5d6xd5") |> String.slice(16, 16) == "...P............"
    end
  end

  describe "the rounds" do
    test "everybody plays once a round, and nobody meets the same player twice" do
      rounds = for round <- 1..9, do: LoginScene.pairs(round)

      for pairs <- rounds do
        assert length(pairs) == 8
        assert pairs |> Enum.flat_map(&Tuple.to_list/1) |> Enum.sort() == Enum.to_list(1..16)
      end

      met = for pairs <- rounds, {white, black} <- pairs, do: Enum.sort([white, black])
      assert met == Enum.uniq(met)
      assert length(Enum.uniq(LoginScene.names())) == 16
    end

    test "every board ends before the first one does, and asks for a look while it plays" do
      for round <- 1..9 do
        %{games: [first | _others] = games, elsewhere: elsewhere, look: {board, from, till}} =
          LoginScene.play(round)

        assert length(games) == 4
        assert elsewhere |> Enum.map(&elem(&1, 0)) |> Enum.sort() == [5, 6, 7, 8]

        last = length(first.moves) - 1
        assert Enum.all?(elsewhere, fn {_board, _result, ply} -> ply < last end)

        {_board, _result, over} = List.keyfind(elsewhere, board, 0)
        assert from < till and till < over

        for result <- Enum.map(games, & &1.result) ++ Enum.map(elsewhere, &elem(&1, 1)),
            do: assert(result in ["1-0", "0-1", "1/2-1/2"])
      end
    end
  end

  describe "the sign-in page" do
    test "of the web edition has the hall beside the form", %{conn: conn} do
      server_mode()
      html = conn |> get(~p"/log-in") |> html_response(200)
      doc = LazyHTML.from_document(html)

      assert doc |> LazyHTML.query("h1") |> LazyHTML.text() =~ "from the hall to the web"
      assert Enum.count(LazyHTML.query(doc, "main.door-wide #log-in-form")) == 1
      assert Enum.count(LazyHTML.query(doc, ".lh-stage[aria-hidden='true']")) == 1

      # The hall's own board, the phone's and the big screen's first are one game.
      shown = fn where ->
        for use <- LazyHTML.query(doc, "#{where} [data-pieces] use"),
            [at] = LazyHTML.attribute(use, "data-at"),
            [piece] = LazyHTML.attribute(use, "data-piece"),
            into: %{},
            do: {String.to_integer(at), piece}
      end

      [first | _others] = LoginScene.opening()

      expected =
        for {<<c>>, i} <- Enum.with_index(for(<<c <- first.squares>>, do: <<c>>)),
            c != ?.,
            into: %{},
            do: {i, <<c>>}

      assert shown.("[data-hall]") == expected
      assert shown.(".lh-watch .is-on") == expected
      assert shown.(".lh-tv .is-on > li:first-child") == expected

      # What is announced: nothing inside the picture, and no id twice.
      ids = doc |> LazyHTML.query("[id]") |> LazyHTML.attribute("id")
      assert ids == Enum.uniq(ids)
    end

    test "keeps the hall when a password is wrong", %{conn: conn} do
      server_mode()
      user = %{"email" => "nobody@example.org", "password" => "not this one"}
      html = conn |> post(~p"/log-in", %{"user" => user}) |> html_response(401)
      assert html =~ "log-in-error" and html =~ "login-hall"
    end

    test "of a box in a hall stays the plain door", %{conn: conn} do
      post(conn, ~p"/accounts/first", %{
        "user" => %{"email" => "owner@example.org", "password" => password()}
      })

      html = build_conn() |> get(~p"/log-in") |> html_response(200)
      assert html =~ "log-in-form"
      refute html =~ "login-hall"
      refute html =~ "door-wide"
    end
  end
end
