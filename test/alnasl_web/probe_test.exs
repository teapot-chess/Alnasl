defmodule AlnaslWeb.ProbeTest do
  @moduledoc """
  `AlnaslWeb.Plugs.Probe`: the kiosk watchdog's `curl` of `/` is answered
  in a line; a browser still gets the hall.
  """
  use AlnaslWeb.ConnCase, async: false

  setup %{conn: conn},
    do: %{conn: put_req_header(conn, "user-agent", "curl/7.88.1")}

  test "a program on this machine asking for / is told ok, in a line", %{conn: conn} do
    conn = conn |> put_req_header("accept", "*/*") |> get("/")
    assert conn.status == 200
    assert conn.resp_body == "ok\n"
    assert [type] = get_resp_header(conn, "content-type")
    assert type =~ "text/plain"
  end

  test "a browser, or anything with a cookie, or another machine, is not", %{conn: conn} do
    html = conn |> put_req_header("accept", "text/html,*/*;q=0.8") |> get("/")
    refute html.resp_body == "ok\n"

    cookie = conn |> put_req_header("cookie", "a=b") |> get("/")
    refute cookie.resp_body == "ok\n"

    far =
      conn
      |> Plug.Test.put_peer_data(%{address: {192, 168, 1, 23}, port: 50_000, ssl_cert: nil})
      |> get("/")

    refute far.resp_body == "ok\n"
  end

  test "only / is probed", %{conn: conn} do
    conn = get(conn, "/help")
    refute conn.resp_body == "ok\n"
  end
end
