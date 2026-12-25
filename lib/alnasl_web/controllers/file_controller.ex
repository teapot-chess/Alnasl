defmodule AlnaslWeb.FileController do
  @moduledoc "Files to take away: the PGN of a game or of a round, and a raw capture."

  use AlnaslWeb, :controller

  alias Alnasl.{BroadcastDelay, Games, Halls, Recorder}
  alias AlnaslWeb.Scope

  def game(conn, %{"round" => round, "board" => board} = params) do
    with {round, ""} <- Integer.parse(round),
         {board, ""} <- Integer.parse(board),
         %{} = tournament <- Scope.tournament(params, conn.assigns.current_scope),
         %{} = game <- one(tournament.id, round, board, params["game"]) do
      text =
        if delayed?(conn, params, tournament),
          do: BroadcastDelay.game_pgn(game, BroadcastDelay.delay_seconds(tournament)),
          else: Games.pgn(game)

      download(
        conn,
        text,
        "round-#{round}-" <> Games.pgn_name(game),
        "application/x-chess-pgn"
      )
    else
      _missing -> send_resp(conn, 404, "no such game")
    end
  end

  def round(conn, %{"round" => round} = params) do
    case {Integer.parse(round), Scope.tournament(params, conn.assigns.current_scope)} do
      {_bad, nil} ->
        send_resp(conn, 404, "no such round")

      {{round, ""}, tournament} ->
        text =
          if delayed?(conn, params, tournament),
            do: BroadcastDelay.round_pgn(tournament, round),
            else: Games.round_pgn(tournament.id, round)

        download(
          conn,
          text,
          "round-#{round}.pgn",
          "application/x-chess-pgn"
        )

      _bad ->
        send_resp(conn, 404, "no such round")
    end
  end

  # Every game of the tournament, rounds in order. `Scope.tournament/2` is the
  # same door the round and game downloads use, so a person who cannot see a
  # tournament cannot download it either.
  def tournament(conn, params) do
    case Scope.tournament(params, conn.assigns.current_scope) do
      nil ->
        send_resp(conn, 404, "no such tournament")

      tournament ->
        text =
          if delayed?(conn, params, tournament),
            do: BroadcastDelay.tournament_pgn(tournament),
            else: Games.tournament_pgn(tournament.id)

        download(
          conn,
          text,
          "tournament-#{tournament.id}.pgn",
          "application/x-chess-pgn"
        )
    end
  end

  # Arbiters get real-time PGNs unless `?delayed=1` is passed.
  # Viewers and unauthenticated requests are always subject to broadcast delay.
  defp delayed?(conn, params, tournament) do
    delay = BroadcastDelay.delay_seconds(tournament)

    if delay <= 0 do
      false
    else
      params["delayed"] in ["1", "true"] or
        not Alnasl.Accounts.Scope.can?(
          conn.assigns[:current_scope],
          :arbiter,
          Halls.of(tournament)
        )
    end
  end

  # What the board has said since it was connected, more or less, as one file
  # ("Save recording" on the Debug page): `Alnasl.Recorder.current/1`.
  # sobelow_skip ["Traversal.FileModule"]
  def capture(conn, %{"board" => board, "name" => "current"}) do
    with {board, ""} <- Integer.parse(board),
         true <- capture_visible?(conn.assigns.current_scope, board),
         [%{name: name} | _] = files <- Recorder.current(board) do
      conn
      |> put_resp_content_type("application/x-ndjson")
      |> put_resp_header("content-disposition", ~s(attachment; filename="board-#{board}-#{name}"))
      |> send_resp(200, Enum.map(files, &File.read!(&1.path)))
    else
      _missing -> send_resp(conn, 404, "no such capture")
    end
  end

  # sobelow_skip ["Traversal.SendFile"]
  def capture(conn, %{"board" => board, "name" => name}) do
    account = conn.assigns.current_scope

    with {board, ""} <- Integer.parse(board),
         true <- capture_visible?(account, board),
         %{path: path} <- Recorder.find(board, name) do
      Recorder.flush()

      conn
      |> put_resp_content_type("application/x-ndjson")
      |> put_resp_header("content-disposition", ~s(attachment; filename="board-#{board}-#{name}"))
      |> send_file(200, path)
    else
      _missing -> send_resp(conn, 404, "no such capture")
    end
  end

  defp capture_visible?(account, board) do
    case Alnasl.Boards.get(board) do
      nil -> Recorder.removed_visible?(account, board)
      row -> Alnasl.Accounts.Scope.everything?(account) or Alnasl.Halls.sees?(account, row)
    end
  end

  # `?game=2`: an earlier (or later) game on that board; without it, the
  # one being played.
  defp one(tournament, round, board, nil), do: Games.current(tournament, round, board)

  defp one(tournament, round, board, number) do
    case Integer.parse(number) do
      {game_no, ""} -> Games.fetch(tournament, round, board, game_no)
      _bad -> nil
    end
  end

  # sobelow_skip ["XSS.ContentType", "XSS.SendResp"]
  defp download(conn, text, filename, type) do
    conn
    |> put_resp_content_type(type)
    |> put_resp_header("content-disposition", ~s(attachment; filename="#{filename}"))
    |> send_resp(200, text)
  end
end
