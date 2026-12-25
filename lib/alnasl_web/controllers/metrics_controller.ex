defmodule AlnaslWeb.MetricsController do
  @moduledoc """
  `GET /metrics`: Prometheus text-format NOC metrics queried from live runtime state.

  Access is restricted to direct loopback connections (without proxy forwarding
  headers) or authenticated installation admins / hall owners.
  """

  use AlnaslWeb, :controller

  alias Alnasl.{Boards, BroadcastDelay, Outbox, Tournaments}
  alias Alnasl.Accounts.Scope
  alias AlnaslWeb.SystemAccess

  @forwarding ~w(x-forwarded-for forwarded x-real-ip cf-connecting-ip x-forwarded-host)

  # sobelow_skip ["XSS.ContentType", "XSS.SendResp"]
  def show(conn, _params) do
    if authorized?(conn) do
      body = render_metrics()

      conn
      |> put_resp_content_type("text/plain; version=0.0.4", "utf-8")
      |> put_resp_header("cache-control", "no-store")
      |> send_resp(200, body)
    else
      conn
      |> put_resp_content_type("text/plain", "utf-8")
      |> put_resp_header("cache-control", "no-store")
      |> send_resp(403, "forbidden\n")
    end
  end

  defp authorized?(conn) do
    (loopback?(conn.remote_ip) and not forwarded?(conn)) or
      admin_or_owner?(conn.assigns[:current_scope])
  end

  defp admin_or_owner?(%Scope{open?: false} = scope) do
    SystemAccess.allowed?(scope) or Scope.can?(scope, :owner)
  end

  defp admin_or_owner?(_other), do: false

  defp forwarded?(conn), do: Enum.any?(@forwarding, &(get_req_header(conn, &1) != []))

  defp loopback?({127, _, _, _}), do: true
  defp loopback?({0, 0, 0, 0, 0, 0, 0, 1}), do: true
  defp loopback?(_other), do: false

  defp render_metrics do
    snaps = Boards.page_snapshots()
    boards_total = length(snaps)
    boards_connected = Enum.count(snaps, &(&1[:connected?] == true))
    boards_out_of_sync = Enum.count(snaps, &(&1[:status] == :out_of_sync))

    boards_clock_alarm =
      Enum.count(snaps, &(&1[:status] == :clock_alarm or &1[:clock_alarm] != nil))

    outbox_counts = Outbox.counts()
    outbox_pending = Map.get(outbox_counts, "pending", 0)
    outbox_rejected = Map.get(outbox_counts, "rejected", 0)
    outbox_oldest = Outbox.oldest_pending_seconds()

    beam_memory = :erlang.memory(:total)
    beam_processes = :erlang.system_info(:process_count)

    delay_lines =
      case Tournaments.list() do
        [] ->
          ["alnasl_broadcast_delay_seconds 0"]

        tournaments ->
          Enum.map(tournaments, fn t ->
            delay = BroadcastDelay.delay_seconds(t)
            ~s(alnasl_broadcast_delay_seconds{tournament_id="#{t.id}"} #{delay})
          end)
      end

    lines =
      [
        "# HELP alnasl_boards_total Total configured boards",
        "# TYPE alnasl_boards_total gauge",
        "alnasl_boards_total #{boards_total}",
        "# HELP alnasl_boards_connected Currently connected boards",
        "# TYPE alnasl_boards_connected gauge",
        "alnasl_boards_connected #{boards_connected}",
        "# HELP alnasl_boards_out_of_sync Boards currently out of sync",
        "# TYPE alnasl_boards_out_of_sync gauge",
        "alnasl_boards_out_of_sync #{boards_out_of_sync}",
        "# HELP alnasl_boards_clock_alarm Boards with an active clock alarm",
        "# TYPE alnasl_boards_clock_alarm gauge",
        "alnasl_boards_clock_alarm #{boards_clock_alarm}",
        "# HELP alnasl_outbox_pending Pending rows in the OpenResults outbox",
        "# TYPE alnasl_outbox_pending gauge",
        "alnasl_outbox_pending #{outbox_pending}",
        "# HELP alnasl_outbox_rejected Rejected rows in the OpenResults outbox",
        "# TYPE alnasl_outbox_rejected gauge",
        "alnasl_outbox_rejected #{outbox_rejected}",
        "# HELP alnasl_outbox_oldest_pending_seconds Age in seconds of the oldest pending outbox row",
        "# TYPE alnasl_outbox_oldest_pending_seconds gauge",
        "alnasl_outbox_oldest_pending_seconds #{outbox_oldest}",
        "# HELP alnasl_beam_memory_bytes Total BEAM memory allocated in bytes",
        "# TYPE alnasl_beam_memory_bytes gauge",
        "alnasl_beam_memory_bytes #{beam_memory}",
        "# HELP alnasl_beam_processes Current number of live BEAM processes",
        "# TYPE alnasl_beam_processes gauge",
        "alnasl_beam_processes #{beam_processes}",
        "# HELP alnasl_broadcast_delay_seconds Configured FIDE anti-cheating broadcast delay in seconds",
        "# TYPE alnasl_broadcast_delay_seconds gauge"
      ] ++ delay_lines

    Enum.join(lines, "\n") <> "\n"
  end
end
