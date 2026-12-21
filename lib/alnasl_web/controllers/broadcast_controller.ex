defmodule AlnaslWeb.BroadcastController do
  @moduledoc """
  Standard HTTP-pollable delayed PGN broadcast feed (`live.pgn`).

  - `GET /broadcast/round/:round/live.pgn` — default tournament
  - `GET /broadcast/:tournament_id/round/:round/live.pgn` — specific tournament

  Always strictly filtered by the tournament's `broadcast_delay_seconds`,
  returning `application/x-chess-pgn` with `Cache-Control: public, max-age=5`.
  """

  use AlnaslWeb, :controller

  alias Alnasl.{BroadcastDelay, Tournaments}
  alias Alnasl.Tournaments.Tournament

  def round(conn, %{"tournament_id" => tid, "round" => round}) do
    with {tid, ""} <- Integer.parse(tid),
         {round, ""} when round > 0 <- Integer.parse(round),
         %Tournament{} = tournament <- Tournaments.get(tid) do
      serve_pgn(conn, tournament, round)
    else
      _missing -> send_resp(conn, 404, "not found")
    end
  end

  def round(conn, %{"round" => round}) do
    with {round, ""} when round > 0 <- Integer.parse(round),
         %Tournament{} = tournament <- Tournaments.default() do
      serve_pgn(conn, tournament, round)
    else
      _missing -> send_resp(conn, 404, "not found")
    end
  end

  # sobelow_skip ["XSS.ContentType", "XSS.SendResp"]
  defp serve_pgn(conn, %Tournament{} = tournament, round) do
    pgn = BroadcastDelay.round_pgn(tournament, round)

    conn
    |> put_resp_content_type("application/x-chess-pgn")
    |> put_resp_header("cache-control", "public, max-age=5")
    |> send_resp(200, pgn)
  end
end
