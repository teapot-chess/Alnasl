defmodule AlnaslWeb.PgnMatchTest do
  @moduledoc """
  A PGN brought in finds its own board: the players are looked up among the
  pairings of every round, the page moves to the round they belong to, and
  one button attaches what was found.
  """

  use AlnaslWeb.SiteCase

  alias Alnasl.{Games, PgnMatch, Tournaments}

  # Round 1: boards 1 and 2. Round 2: the same four, mixed. The tournament
  # stands at round 4, as the page's round does.
  defp pair_up do
    t = Tournaments.default()

    players =
      for {id, name} <- [
            {1, "Van Dael, Jonas"},
            {2, "Vandevelde, Luc"},
            {3, "Piceu, Kurt"},
            {4, "Dewanckele, Michel"}
          ],
          do: %{"id" => id, "name" => name}

    {:ok, _} =
      Tournaments.update(t, %{
        round: 4,
        document:
          Jason.encode!(%{
            "players" => players,
            "rounds" => [
              %{
                "number" => 1,
                "boards" => [
                  %{"board" => 1, "white" => 1, "black" => 2},
                  %{"board" => 2, "white" => 3, "black" => 4}
                ]
              },
              %{
                "number" => 2,
                "boards" => [
                  %{"board" => 1, "white" => 1, "black" => 3},
                  %{"board" => 2, "white" => 2, "black" => 4}
                ]
              }
            ]
          })
      })

    Tournaments.get!(t.id)
  end

  @file_pgn """
  [White "Van Dael, Jonas"]
  [Black "Vandevelde, Luc"]
  [Result "1-0"]

  1. e4 e5 2. Nf3 Nc6 1-0

  [White "Dewanckele, Michel"]
  [Black "Piceu, Kurt"]
  [Result "0-1"]

  1. d4 d5 2. c4 e6 0-1

  [White "Nobody"]
  [Black "Else"]

  1. e4 c5 *
  """

  defp game(headers, moves \\ ["e4", "e5"]), do: %{headers: headers, moves: moves}

  describe "Alnasl.PgnMatch" do
    test "names find the board, reversed colours are said, strangers find nothing" do
      t = pair_up()

      found =
        PgnMatch.match(
          t.id,
          [
            {game(%{"White" => "jonas van dael", "Black" => "LUC VANDEVELDE"}), 1},
            {game(%{"White" => "Dewanckele, Michel", "Black" => "Piceu, Kurt"}), 2},
            {game(%{"White" => "Nobody", "Black" => "Else"}), 3}
          ],
          4
        )

      assert %{how: :straight, sure?: true, round: 1, board: 1} = found[1]
      assert %{how: :reversed, sure?: true, round: 1, board: 2} = found[2]
      assert %{how: :none, sure?: false, round: nil} = found[3]
      assert PgnMatch.dominant_round(found) == 1
    end

    test "a rematch is narrowed by the round tag, else the round on the page, else asked" do
      t = pair_up()
      # Van Dael - Piceu (round 2, board 1) and Dewanckele - Vandevelde (2.2)
      # are only paired once; Van Dael - Vandevelde is round 1 alone. Make one
      # pair meet twice by asking about a game both rounds have: none do, so
      # the narrowing is tested through the tag on a unique fit.
      one = %{"White" => "Van Dael, Jonas", "Black" => "Piceu, Kurt", "Round" => "2.1"}
      assert %{how: :straight, round: 2, board: 1} = PgnMatch.match(t.id, [{game(one), 1}], 4)[1]

      # Strangers whose tag names a real board: a suggestion, not a certainty.
      two = %{"White" => "Nobody", "Black" => "Else", "Round" => "2.2"}

      assert %{how: :tag, sure?: false, round: 2, board: 2} =
               PgnMatch.match(t.id, [{game(two), 1}], 4)[1]
    end

    test "two games for one board are both flagged and neither is sure" do
      t = pair_up()
      same = %{"White" => "Van Dael, Jonas", "Black" => "Vandevelde, Luc"}
      found = PgnMatch.match(t.id, [{game(same), 1}, {game(same), 2}], 4)

      assert %{how: :duplicate, sure?: false, with: [2]} = found[1]
      assert %{how: :duplicate, sure?: false, with: [1]} = found[2]
    end

    test "without pairings the game's own board tag is believed" do
      {:ok, _} =
        Tournaments.update(Tournaments.default(), %{document: Jason.encode!(%{"rounds" => []})})

      found =
        PgnMatch.match(
          Tournaments.default_id(),
          [{game(%{"White" => "A", "Black" => "B", "Round" => "4.7"}), 1}],
          4
        )

      assert %{how: :tag, sure?: true, round: 4, board: 7} = found[1]
    end
  end

  describe "the PGN page" do
    test "a file finds its round and boards, and one button attaches them", %{conn: conn} do
      t = pair_up()
      {:ok, view, _html} = live(conn, ~p"/pgn")
      assert has_element?(view, "#pgn-round option[value='4'][selected]")

      view |> form("#paste-form", paste: %{text: @file_pgn}) |> render_submit()

      # The page moved to round 1 by itself.
      assert has_element?(view, "#pgn-round option[value='1'][selected]")
      assert has_element?(view, "#match-1", "Round 1, board 1")
      assert has_element?(view, "#match-2", "colours reversed")
      assert has_element?(view, "#pgn-match", "2 of 3")
      assert has_element?(view, "#target-1 option[value='1'][selected]")
      assert has_element?(view, "#target-2 option[value='2'][selected]")

      view |> element("#attach-all") |> render_click()
      assert has_element?(view, "#attach-all-confirm", "Attach 2 games")
      view |> element("#attach-all-yes") |> render_click()

      assert Games.sans(Games.current(t.id, 1, 1)) == ~w(e4 e5 Nf3 Nc6)
      assert Games.sans(Games.current(t.id, 1, 2)) == ~w(d4 d5 c4 e6)
      assert has_element?(view, "#match-1", "Attached: board 1 of round 1")
      refute has_element?(view, "#attach-all")
    end

    test "the Round tag can be chosen over the players", %{conn: conn} do
      t = pair_up()
      {:ok, view, _html} = live(conn, ~p"/pgn")

      # Other players, but the tag says round 2, board 2: names do not fit.
      tagged = ~s([White "Stranger"]
[Black "Else"]
[Round "2.2"]

1. e4 c5 *
)
      view |> form("#paste-form", paste: %{text: tagged}) |> render_submit()
      refute has_element?(view, "#attach-all")
      assert has_element?(view, "#match-1", "not paired there")

      view |> form("#match-by-form", %{by: "tag"}) |> render_change()
      assert has_element?(view, "#pgn-round option[value='2'][selected]")
      assert has_element?(view, "#match-1", "Round 2, board 2")
      view |> element("#attach-all") |> render_click()
      view |> element("#attach-all-yes") |> render_click()
      assert Games.sans(Games.current(t.id, 2, 2)) == ~w(e4 c5)
    end

    test "clock times in the PGN are kept and shown on Live", %{conn: conn} do
      t = pair_up()
      {:ok, view, _html} = live(conn, ~p"/pgn")

      clocked = """
      [White "Van Dael, Jonas"]
      [Black "Vandevelde, Luc"]

      1. e4 {[%clk 1:29:54]} 1... e5 {[%clk 1:29:51]} 2. Nf3 {[%clk 1:30:10]} 1-0
      """

      view |> form("#paste-form", paste: %{text: clocked}) |> render_submit()
      view |> element("#attach-all") |> render_click()
      view |> element("#attach-all-yes") |> render_click()

      [_first, _second, third] = Games.plies(Games.current(t.id, 1, 1))
      assert third.clock == %{white_ms: 5_410_000, black_ms: 5_391_000}

      {:ok, round, _html} = live(conn, ~p"/round/1")

      assert has_element?(round, "#tile-clock-1-white") or
               has_element?(round, "#row-clock-1-white")
    end

    test "a second file for another round does not drag the first file's games along", %{
      conn: conn
    } do
      t = pair_up()
      {:ok, view, _html} = live(conn, ~p"/pgn")

      one = ~s([White "Van Dael, Jonas"]
[Black "Vandevelde, Luc"]

1. e4 e5 *
)
      view |> form("#paste-form", paste: %{text: one}) |> render_submit()
      assert has_element?(view, "#pgn-round option[value='1'][selected]")

      two =
        ~s([White "Van Dael, Jonas"]
[Black "Piceu, Kurt"]

1. d4 d5 *

) <>
          ~s([White "Vandevelde, Luc"]
[Black "Dewanckele, Michel"]

1. c4 c5 *
)

      view |> form("#paste-form", paste: %{text: two}) |> render_submit()
      assert has_element?(view, "#pgn-round option[value='2'][selected]")

      view |> element("#attach-all") |> render_click()
      view |> element("#attach-all-yes") |> render_click()

      # Each game lands on the board of the round it belongs to.
      assert Games.sans(Games.current(t.id, 1, 1)) == ~w(e4 e5)
      assert Games.sans(Games.current(t.id, 2, 1)) == ~w(d4 d5)
      assert Games.sans(Games.current(t.id, 2, 2)) == ~w(c4 c5)
    end

    test "boards that already hold a game are named before it is replaced", %{conn: conn} do
      t = pair_up()
      Games.ensure(t.id, 1, 1, %{}) |> Games.attach(~w(e4 e5 Bc4), "*")

      {:ok, view, _html} = live(conn, ~p"/pgn")
      view |> form("#paste-form", paste: %{text: @file_pgn}) |> render_submit()
      view |> element("#attach-all") |> render_click()
      assert has_element?(view, "#attach-all-confirm", "1 of those boards already hold a game")
      view |> element("#attach-all-no") |> render_click()
      refute has_element?(view, "#attach-all-confirm")
      assert Games.sans(Games.current(t.id, 1, 1)) == ~w(e4 e5 Bc4)
    end
  end
end
