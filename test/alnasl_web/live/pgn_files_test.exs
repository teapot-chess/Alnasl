defmodule AlnaslWeb.PgnFilesTest do
  @moduledoc "PGN files as other programs write them, and positions no game can have."
  use AlnaslWeb.SiteCase
  @moduletag :capture_log

  alias Alnasl.{Chess, Tournaments, Tracker}

  defp pair_up do
    t = Tournaments.default()

    {:ok, _} =
      Tournaments.update(t, %{
        round: 1,
        document:
          Jason.encode!(%{
            "players" => [
              %{"id" => 1, "name" => "Müller, Jürgen"},
              %{"id" => 2, "name" => "Van Dael, Jonas"}
            ],
            "rounds" => [
              %{"number" => 1, "boards" => [%{"board" => 1, "white" => 1, "black" => 2}]}
            ]
          })
      })

    Tournaments.get!(t.id)
  end

  @utf8 """
  [Event "Test"]
  [White "Müller, Jürgen"]
  [Black "Van Dael, Jonas"]
  [Result "1-0"]

  1. e4 e5 2. Nf3 Nc6 1-0
  """

  defp upload(conn, bytes) do
    {:ok, view, _html} = live(conn, ~p"/pgn")

    [_, form] =
      Regex.run(~r/<form[^>]*id="([^"]*upload[^"]*)"/, render(view)) || [nil, "upload-form"]

    input =
      file_input(view, "##{form}", :pgn, [
        %{name: "games.pgn", content: bytes, type: "application/x-chess-pgn"}
      ])

    render_upload(input, "games.pgn")
    view |> form("##{form}") |> render_submit()
    view
  end

  test "control: a UTF-8 file with an umlaut is read and matched", %{conn: conn} do
    pair_up()
    view = upload(conn, @utf8)
    assert render(view) =~ "Müller, Jürgen"
    assert has_element?(view, "#match-1", "Round 1, board 1")
  end

  test "a Latin-1 file (ChessBase, older programs) with pairings loaded", %{conn: conn} do
    pair_up()
    view = upload(conn, :unicode.characters_to_binary(@utf8, :utf8, :latin1))
    assert render(view) =~ "Van Dael, Jonas"
  end

  test "a Latin-1 file without pairings loaded", %{conn: conn} do
    {:ok, _} =
      Tournaments.update(Tournaments.default(), %{document: Jason.encode!(%{"rounds" => []})})

    view = upload(conn, :unicode.characters_to_binary(@utf8, :utf8, :latin1))
    assert render(view) =~ "Van Dael, Jonas"
  end

  test "a start position in which the side to move can take the king is refused" do
    fen = "4k3/8/8/8/8/8/4Q3/4K3 w - - 0 1"
    assert {:error, _} = Chess.parse_start(fen)
    # With Black to move it is a check like any other.
    assert {:ok, _} = Chess.parse_start(String.replace(fen, " w ", " b "))
    assert {:error, _} = Tracker.set_position(Tracker.new(), 0, fen)
  end

  test "a king is never taken" do
    {:ok, pos} = Chess.parse_fen("4k3/8/8/8/8/8/4Q3/4K3 w - - 0 1")
    refute Enum.any?(Chess.legal_moves(pos), &(&1.capture == :k))
  end

  test "replaying such a position does not raise" do
    assert {:error, _} = Chess.replay("4k3/8/8/8/8/8/4Q3/4K3 w - - 0 1", ["Qxe8"])
  end

  test "a pasted PGN with such a FEN does not bring the page down", %{conn: conn} do
    pair_up()
    {:ok, view, _html} = live(conn, ~p"/pgn")

    pgn = """
    [White "Müller, Jürgen"]
    [Black "Van Dael, Jonas"]
    [SetUp "1"]
    [FEN "4k3/8/8/8/8/8/4Q3/4K3 w - - 0 1"]

    1. Qxe8 1-0
    """

    view |> form("#paste-form", paste: %{text: pgn}) |> render_submit()
    assert Process.alive?(view.pid)
    assert render(view) =~ "Van Dael"
    assert render(view) =~ "the side to move could take the other king"
  end
end
