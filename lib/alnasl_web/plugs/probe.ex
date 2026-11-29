defmodule AlnaslWeb.Plugs.Probe do
  @moduledoc """
  A short answer at `/` for a program asking whether the box is up.

  The kiosk's watchdog on the Pi image asks for `/` every ten seconds with
  `curl` (no cookie, no `text/html` in `accept`). Each of those was a full
  hall page drawn for nobody, up to a second of a Pi 3's time, all day, on
  the same machine that keeps the clocks. It now gets what `/healthz` would
  say, in plain text: `ok` (200) or `degraded` (503).

  Only from this machine, only `GET`/`HEAD` of `/`, only `curl` (its
  `user-agent`), only without a cookie and without `text/html` in
  `accept`: no browser, here or in the hall, is answered by this.
  """
  @behaviour Plug

  import Plug.Conn

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%Plug.Conn{method: method, path_info: []} = conn, _opts)
      when method in ["GET", "HEAD"] do
    if probe?(conn), do: answer(conn), else: conn
  end

  def call(conn, _opts), do: conn

  @doc "Is this request a program's probe rather than a browser's page?"
  def probe?(conn) do
    loopback?(conn) and curl?(conn) and get_req_header(conn, "cookie") == [] and
      not Enum.any?(get_req_header(conn, "accept"), &String.contains?(&1, "text/html"))
  end

  defp answer(conn) do
    status = Alnasl.Ops.Health.report().status

    conn
    |> put_resp_content_type("text/plain")
    |> put_resp_header("cache-control", "no-store")
    |> send_resp(if(status == "ok", do: 200, else: 503), status <> "\n")
    |> halt()
  end

  defp curl?(conn),
    do: Enum.any?(get_req_header(conn, "user-agent"), &String.starts_with?(&1, "curl/"))

  defp loopback?(conn) do
    case get_peer_data(conn) do
      %{address: {127, _, _, _}} -> true
      %{address: {0, 0, 0, 0, 0, 0, 0, 1}} -> true
      %{address: {0, 0, 0, 0, 0, 0xFFFF, a, _}} -> div(a, 256) == 127
      _other -> false
    end
  end
end
