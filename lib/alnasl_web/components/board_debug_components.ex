defmodule AlnaslWeb.BoardDebugComponents do
  @moduledoc """
  The board debug workbench: real-time hardware telemetry, BEAM process
  inspection, tracker state and timing profile, 8x8 raw-vs-certain sensor
  matrix, copyable FEN/64-char wire vectors, live delivery trace for the game,
  JSON diagnostics export, and the 500-event ring stream (`Alnasl.BoardLog`).

  Every metric comes from live runtime state (`BoardServer`, `Process.info/2`,
  `BoardLog`, `Outbox`, `Tracker`, `Position`). Unavailable or stopped data is
  shown as such.
  """

  use AlnaslWeb, :html

  alias Alnasl.{BoardLog, Chess}
  alias AlnaslWeb.{BoardLogWords, Words}

  @debug_cats ~w(all move clock result connection sent)a
  @debug_levels ~w(all warn error)a

  def cats, do: @debug_cats
  def levels, do: @debug_levels

  attr :board, :map, required: true
  attr :game, :map, default: nil
  attr :view, :map, required: true
  attr :at, :any, default: nil
  attr :proc, :map, default: nil
  attr :tracker, :map, required: true
  attr :outbox, :list, default: []
  attr :log_count, :integer, default: 0
  attr :debug_cat, :atom, default: :all
  attr :debug_level, :atom, default: :all
  attr :debug_search, :string, default: ""
  attr :debug_expand_tech, :boolean, default: false
  attr :debug_json, :string, required: true
  attr :debug_timeline_mode, :atom, default: :auto
  attr :debug_event_id, :integer, default: nil
  attr :debug_event_ids, :list, default: []
  attr :debug_selected_event, :map, default: nil
  attr :streams, :map, required: true

  def workbench(assigns) do
    live_snap = assigns.view.snap
    frame = resolve_frame(assigns)
    snap = frame.snap
    stats = snap[:stats] || live_snap[:stats] || %{}
    polls_ok = stats[:polls_ok] || 0
    polls_missed = stats[:polls_missed] || 0
    polls_total = polls_ok + polls_missed

    poll_pct =
      if polls_total > 0,
        do: Float.round(polls_ok * 100.0 / polls_total, 1),
        else: nil

    dead_set = MapSet.new(frame.dead)
    phantom_set = MapSet.new(frame.phantoms, &elem(&1, 0))
    confused_map = Map.new(frame.confused, fn {sq, piece, read} -> {sq, {piece, read}} end)

    unseen_set =
      frame.unseen
      |> List.wrap()
      |> Enum.map(&elem(&1, 0))
      |> MapSet.new()

    missing_set =
      frame.missing
      |> List.wrap()
      |> Enum.map(& &1.square)
      |> MapSet.new()

    diff_set = MapSet.new(frame.diff)

    last_set =
      case frame.last_move do
        {from, to} -> MapSet.new([from, to])
        _none -> MapSet.new()
      end

    outbox_counts = Enum.frequencies_by(assigns.outbox, & &1.state)

    event_count = length(assigns.debug_event_ids)
    ply_count = length(live_snap.plies)
    timeline_mode = resolve_timeline_mode(assigns.debug_timeline_mode, event_count)

    {scrub_min, scrub_max, scrub_pos} =
      case timeline_mode do
        :events ->
          pos =
            case assigns.debug_event_id do
              nil ->
                max(1, event_count)

              id ->
                (Enum.find_index(assigns.debug_event_ids, &(&1 == id)) || max(0, event_count - 1)) +
                  1
            end

          {1, max(1, event_count), pos}

        :plies ->
          {0, ply_count, assigns.at || ply_count}
      end

    matrix =
      build_matrix(
        frame.raw,
        frame.certain,
        diff_set,
        dead_set,
        phantom_set,
        confused_map,
        unseen_set,
        missing_set,
        last_set
      )

    matrix_ranks =
      matrix
      |> Enum.chunk_every(8)
      |> Enum.with_index()
      |> Enum.map(fn {cells, idx} -> {8 - idx, cells} end)

    assigns =
      assign(assigns,
        live_snap: live_snap,
        snap: snap,
        frame: frame,
        polls_ok: polls_ok,
        polls_missed: polls_missed,
        polls_total: polls_total,
        poll_pct: poll_pct,
        positions: stats[:positions] || 0,
        dead_set: dead_set,
        confused_map: confused_map,
        unseen_set: unseen_set,
        missing_set: missing_set,
        diff_set: diff_set,
        last_set: last_set,
        outbox_counts: outbox_counts,
        event_count: event_count,
        ply_count: ply_count,
        timeline_mode: timeline_mode,
        scrub_min: scrub_min,
        scrub_max: scrub_max,
        scrub_pos: scrub_pos,
        can_scrub?: scrub_max > scrub_min,
        matrix_ranks: matrix_ranks
      )

    ~H"""
    <div id="debug-workbench" class="debug-workbench stack">
      <%!-- Top toolbar: identity + live ring stats + export --%>
      <div class="debug-toolbar panel">
        <div class="debug-toolbar-id">
          <span class="debug-badge-live" aria-hidden="true"></span>
          <b>{@board.name}</b>
          <span class="mono note">
            {Words.driver(@board.driver)} · {@board.port || "—"}
            <%= if @snap[:address] do %>
              · 0x{Integer.to_string(@snap.address, 16) |> String.pad_leading(4, "0")}
            <% end %>
            <%= if @snap[:serial] do %>
              · #{to_string(@snap.serial)}
            <% end %>
          </span>
        </div>

        <div class="row debug-toolbar-actions">
          <span class="mono note" id="debug-ring-count">
            {gettext("Ring: %{n}/%{max}", n: @log_count, max: BoardLog.keep())}
          </span>
          <.button
            id="debug-copy-json"
            small
            type="button"
            phx-hook=".CopyText"
            data-copy-target="debug-json-payload"
            data-copied={gettext("Copied")}
          >
            {gettext("Copy JSON")}
          </.button>
          <.button
            id="debug-download-json"
            small
            type="button"
            phx-hook=".DownloadJson"
            data-copy-target="debug-json-payload"
            data-filename={"alnasl-board-#{@board.id}-diagnostics.json"}
          >
            {gettext("Export JSON")}
          </.button>
        </div>
        <textarea
          id="debug-json-payload"
          class="sr-only"
          readonly
          aria-label={gettext("Diagnostics JSON")}
        >{@debug_json}</textarea>
      </div>

      <%!-- 6 Live Telemetry KPI Cards --%>
      <div id="debug-kpis" class="debug-kpi-grid">
        <%!-- 1. Link & Polling --%>
        <div class="debug-card">
          <div class="debug-card-head">
            <span class="debug-card-label">{gettext("Link & polling")}</span>
            <span class={["debug-pill", if(@snap.connected?, do: "ok", else: "bad")]}>
              {if @snap.connected?, do: gettext("Connected"), else: gettext("Offline")}
            </span>
          </div>
          <div class="debug-card-big mono">
            {if @poll_pct != nil, do: "#{@poll_pct}%", else: "—"}
          </div>
          <dl class="debug-kv">
            <div>
              <dt>{gettext("Polls ok / missed")}</dt>
              <dd class="mono">{@polls_ok} / {@polls_missed}</dd>
            </div>
            <div>
              <dt>{gettext("Positions read")}</dt>
              <dd class="mono">{@positions}</dd>
            </div>
            <div>
              <dt>{gettext("Last seen")}</dt>
              <dd class="mono">{fmt_time(@snap[:last_seen])}</dd>
            </div>
          </dl>
        </div>

        <%!-- 2. Hardware & Bus --%>
        <div class="debug-card">
          <div class="debug-card-head">
            <span class="debug-card-label">{gettext("Hardware & bus")}</span>
            <span class="debug-pill plain mono">ID #{@board.id}</span>
          </div>
          <div class="debug-card-big mono">{Words.driver(@board.driver)}</div>
          <dl class="debug-kv">
            <div>
              <dt>{gettext("Port / address")}</dt>
              <dd class="mono">
                {@board.port || "—"}{if @snap[:address],
                  do: " · 0x#{Integer.to_string(@snap.address, 16) |> String.pad_leading(4, "0")}",
                  else: ""}
              </dd>
            </div>
            <div>
              <dt>{gettext("Serial / firmware")}</dt>
              <dd class="mono">{@snap[:serial] || "—"} / {@snap[:firmware] || "—"}</dd>
            </div>
            <div>
              <dt>{gettext("Orientation")}</dt>
              <dd class="mono">
                {if @snap[:flipped], do: gettext("Flipped (180°)"), else: gettext("Standard")}
              </dd>
            </div>
          </dl>
        </div>

        <%!-- 3. BEAM Process --%>
        <div class="debug-card">
          <div class="debug-card-head">
            <span class="debug-card-label">{gettext("Board process")}</span>
            <span class={["debug-pill", if(@proc, do: "ok", else: "bad")]}>
              {if @proc, do: to_string(@proc.status), else: gettext("Stopped")}
            </span>
          </div>
          <div class="debug-card-big mono">
            {if @proc, do: "#{@proc.memory_kb} KB", else: "—"}
          </div>
          <dl class="debug-kv">
            <div>
              <dt>PID</dt>
              <dd class="mono">{if @proc, do: @proc.pid, else: "—"}</dd>
            </div>
            <div>
              <dt>{gettext("Mailbox queue")}</dt>
              <dd class={["mono", @proc && @proc.queue_len > 10 && "text-warn"]}>
                {if @proc, do: @proc.queue_len, else: "—"}
              </dd>
            </div>
            <div>
              <dt>{gettext("Reductions / heap")}</dt>
              <dd class="mono">
                {if @proc,
                  do: "#{fmt_int(@proc.reductions)} / #{fmt_int(@proc.heap_words)}w",
                  else: "—"}
              </dd>
            </div>
          </dl>
        </div>

        <%!-- 4. Tracker Engine --%>
        <div class="debug-card">
          <div class="debug-card-head">
            <span class="debug-card-label">{gettext("Tracker engine")}</span>
            <span class="debug-pill plain mono">{inspect(@frame.status)}</span>
          </div>
          <div class="debug-card-big mono">
            {gettext("%{n} plies", n: @frame.plies_count)}
          </div>
          <dl class="debug-kv">
            <div>
              <dt>{gettext("Detail")}</dt>
              <dd class="mono">{if @frame.detail, do: inspect(@frame.detail), else: "—"}</dd>
            </div>
            <div>
              <dt>{gettext("Settle / deep")}</dt>
              <dd class="mono">{@tracker.settle_ms}ms / {@tracker.deep_settle_ms}ms</dd>
            </div>
            <div>
              <dt>{gettext("Search / blind / nodes")}</dt>
              <dd class="mono">
                {@tracker.search_depth} / {@tracker.blind_depth} / {@tracker.max_nodes}
              </dd>
            </div>
          </dl>
        </div>

        <%!-- 5. Sensor Health --%>
        <div class="debug-card">
          <div class="debug-card-head">
            <span class="debug-card-label">{gettext("Sensor health")}</span>
            <span class={[
              "debug-pill",
              if(anomaly_count(@frame) == 0, do: "ok", else: "warn")
            ]}>
              {if anomaly_count(@frame) == 0,
                do: gettext("Clean"),
                else: gettext("%{n} flags", n: anomaly_count(@frame))}
            </span>
          </div>
          <div class="debug-card-big mono">
            {gettext("%{n} diff sq", n: length(@frame.diff))}
          </div>
          <dl class="debug-kv">
            <div>
              <dt>{gettext("Dead / ghost / confused")}</dt>
              <dd class="mono">
                {fmt_squares(@frame.dead)} / {fmt_squares(Enum.map(@frame.phantoms, &elem(&1, 0)))} / {length(
                  @frame.confused
                )}
              </dd>
            </div>
            <div>
              <dt>{gettext("Unseen / missing")}</dt>
              <dd class="mono">
                {length(@frame.unseen)} / {length(@frame.missing)}
              </dd>
            </div>
            <div>
              <dt>{gettext("Warning / start")}</dt>
              <dd class="mono">
                {if @frame.warning, do: inspect(@frame.warning), else: "—"} · {if @live_snap[
                                                                                    :standard_start?
                                                                                  ] == false,
                                                                                  do:
                                                                                    gettext("Custom"),
                                                                                  else:
                                                                                    gettext(
                                                                                      "Standard"
                                                                                    )}
              </dd>
            </div>
          </dl>
        </div>

        <%!-- 6. Clocks & Delivery --%>
        <div class="debug-card">
          <div class="debug-card-head">
            <span class="debug-card-label">{gettext("Clocks & delivery")}</span>
            <span class={[
              "debug-pill",
              cond do
                Map.get(@outbox_counts, "rejected", 0) > 0 -> "bad"
                Map.get(@outbox_counts, "pending", 0) > 0 -> "warn"
                true -> "ok"
              end
            ]}>
              {gettext("%{p} pending", p: Map.get(@outbox_counts, "pending", 0))}
            </span>
          </div>
          <div class="debug-card-big mono">
            {fmt_clock_ms(@frame.clock || @frame.board_clock)}
          </div>
          <dl class="debug-kv">
            <div>
              <dt>{gettext("Raw board clock")}</dt>
              <dd class="mono">{fmt_clock_ms(@frame.board_clock)}</dd>
            </div>
            <div>
              <dt>{gettext("Clock check / alarm")}</dt>
              <dd class="mono">
                {if @snap[:clock_check], do: inspect(@snap.clock_check), else: "—"} / {if @snap[
                                                                                            :clock_alarm
                                                                                          ],
                                                                                          do:
                                                                                            inspect(
                                                                                              @snap.clock_alarm
                                                                                            ),
                                                                                          else: "—"}
              </dd>
            </div>
            <div>
              <dt>{gettext("Delivery (sent / rej)")}</dt>
              <dd class="mono">
                {Map.get(@outbox_counts, "sent", 0)} / {Map.get(@outbox_counts, "rejected", 0)}
                <%= if @live_snap[:paused] do %>
                  · {gettext("PAUSED")}
                <% end %>
              </dd>
            </div>
          </dl>
        </div>
      </div>

      <%!-- State Scrubber + Compact 8x8 Matrix + Wire Vectors Inspector --%>
      <.panel id="debug-sensor-matrix" title={gettext("State inspector & 8×8 sensor matrix")}>
        <:actions>
          <span :if={@frame.live?} class="debug-pill ok" id="debug-state-badge">
            {gettext("LIVE")}
          </span>
          <span :if={not @frame.live?} class="debug-pill warn" id="debug-state-badge">
            {gettext("HISTORY")}
          </span>
          <div
            :if={@event_count > 0 and @ply_count > 0}
            class="seg debug-mode-seg"
            role="group"
            aria-label={gettext("Timeline source")}
          >
            <button
              id="debug-mode-events"
              type="button"
              phx-click="debug_timeline_mode"
              phx-value-mode="events"
              aria-pressed={to_string(@timeline_mode == :events)}
            >
              {gettext("Events (%{n})", n: @event_count)}
            </button>
            <button
              id="debug-mode-plies"
              type="button"
              phx-click="debug_timeline_mode"
              phx-value-mode="plies"
              aria-pressed={to_string(@timeline_mode == :plies)}
            >
              {gettext("Plies (%{n})", n: @ply_count)}
            </button>
          </div>
        </:actions>

        <%!-- Time-Travel Scrubber Bar --%>
        <div id="debug-scrubber" class={["debug-scrubber", not @frame.live? && "is-history"]}>
          <div class="debug-scrub-controls">
            <.button
              id="debug-step-first"
              small
              type="button"
              phx-click="debug_step"
              phx-value-dir="first"
              disabled={not @can_scrub? or @scrub_pos <= @scrub_min}
              title={gettext("First state")}
              aria-label={gettext("First state")}
            >
              |◀
            </.button>
            <.button
              id="debug-step-prev"
              small
              type="button"
              phx-click="debug_step"
              phx-value-dir="prev"
              disabled={not @can_scrub? or @scrub_pos <= @scrub_min}
              title={gettext("Previous state")}
              aria-label={gettext("Previous state")}
            >
              ◀
            </.button>

            <form id="debug-scrub-form" phx-change="debug_scrub" class="debug-scrub-form">
              <input
                id="debug-scrub-range"
                type="range"
                name="pos"
                min={@scrub_min}
                max={@scrub_max}
                value={@scrub_pos}
                disabled={not @can_scrub?}
                aria-label={gettext("Scroll through board states")}
              />
            </form>

            <.button
              id="debug-step-next"
              small
              type="button"
              phx-click="debug_step"
              phx-value-dir="next"
              disabled={not @can_scrub? or @frame.live?}
              title={gettext("Next state")}
              aria-label={gettext("Next state")}
            >
              ▶
            </.button>
            <.button
              id="debug-step-live"
              small
              type="button"
              variant={if not @frame.live?, do: "primary", else: "ghost"}
              phx-click="debug_step"
              phx-value-dir="live"
              disabled={@frame.live?}
            >
              {gettext("Live")} ▶|
            </.button>
          </div>

          <div class="debug-scrub-meta">
            <span class="mono debug-scrub-pos" id="debug-scrub-counter">
              <%= if @timeline_mode == :events do %>
                {gettext("Event %{pos}/%{max}", pos: @scrub_pos, max: @event_count)}
              <% else %>
                {gettext("Ply %{pos}/%{max}", pos: @scrub_pos, max: @ply_count)}
              <% end %>
            </span>
            <span class="debug-scrub-summary" id="debug-scrub-summary">{@frame.summary}</span>
            <span :if={@frame.diff != []} class="flag">
              {gettext("%{n} diff: %{sq}",
                n: length(@frame.diff),
                sq: Enum.map_join(@frame.diff, ", ", &Chess.name/1)
              )}
            </span>
          </div>
        </div>

        <%!-- Side-by-side: Compact 8x8 Matrix (left) + Selected Frame & Vectors (right) --%>
        <div class="debug-state-split">
          <div class="sensor-matrix-col">
            <div
              class="sensor-matrix-grid"
              role="grid"
              aria-label={gettext("64-square sensor comparison matrix")}
            >
              <%= for {rank, cells} <- @matrix_ranks do %>
                <span class="sm-axis sm-rank" aria-hidden="true">{rank}</span>
                <div
                  :for={cell <- cells}
                  class={[
                    "sm-sq",
                    cell.dark? && "sm-dark",
                    cell.diff? && "sm-diff",
                    cell.dead? && "sm-dead",
                    cell.phantom? && "sm-dead",
                    cell.confused != nil && "sm-confused",
                    cell.unseen? && "sm-unseen",
                    cell.missing? && "sm-missing",
                    cell.last? && "sm-last",
                    cell.empty? && "sm-empty"
                  ]}
                  title={cell.tooltip}
                >
                  <span class="sm-val mono">
                    <%= if cell.diff? do %>
                      <span class="sm-raw">{cell.raw}</span><span class="sm-sep">/</span><span class="sm-cert">{cell.certain}</span>
                    <% else %>
                      {cell.raw || cell.certain}
                    <% end %>
                  </span>
                </div>
              <% end %>
              <span class="sm-axis" aria-hidden="true"></span>
              <span :for={file <- ~w(a b c d e f g h)} class="sm-axis sm-file" aria-hidden="true">
                {file}
              </span>
            </div>

            <div class="sensor-legend">
              <span class="sm-leg"><i class="sm-sw sm-sw-diff"></i>{gettext("Raw≠cert")}</span>
              <span class="sm-leg"><i class="sm-sw sm-sw-dead"></i>{gettext("Dead / ghost")}</span>
              <span class="sm-leg"><i class="sm-sw sm-sw-confused"></i>{gettext("Confused")}</span>
              <span class="sm-leg"><i class="sm-sw sm-sw-unseen"></i>{gettext("Unseen")}</span>
              <span class="sm-leg"><i class="sm-sw sm-sw-last"></i>{gettext("Last")}</span>
            </div>
          </div>

          <div id="debug-wire-state" class="debug-state-right">
            <div class="debug-frame-facts">
              <span class="debug-pill plain mono">
                {if @frame.status != nil, do: inspect(@frame.status), else: "—"}
              </span>
              <span :if={@frame.detail} class="mono note">
                {inspect(@frame.detail)}
              </span>
              <span :if={@frame.clock} class="mono note">
                {fmt_clock_ms(@frame.clock)}
              </span>
              <span :if={@frame.raw_note} class="note">
                {@frame.raw_note}
              </span>
            </div>

            <div :if={@frame.tech} class="debug-frame-tech">
              <pre class="mono">{@frame.tech}</pre>
            </div>

            <div class="debug-vectors">
              <.vector_row
                id="debug-vec-fen"
                label={gettext("Certain FEN")}
                value={@frame.fen || "—"}
              />
              <.vector_row
                id="debug-vec-start"
                label={gettext("Start FEN")}
                value={@frame.start_fen || "—"}
              />
              <.vector_row id="debug-vec-raw" label={gettext("Raw 64-sq")} value={@frame.raw || "—"} />
              <.vector_row
                id="debug-vec-certain"
                label={gettext("Certain 64-sq")}
                value={@frame.certain || "—"}
              />
            </div>

            <details class="debug-profile-details">
              <summary>{gettext("Tracker timing & search profile")}</summary>
              <div class="debug-profile-grid mono">
                <span>settle_ms: <b>{@tracker.settle_ms}</b></span>
                <span>deep_settle_ms: <b>{@tracker.deep_settle_ms}</b></span>
                <span>castle_hold_ms: <b>{@tracker.castle_hold_ms}</b></span>
                <span>promotion_hold_ms: <b>{@tracker.promotion_hold_ms}</b></span>
                <span>takeback: <b>{to_string(@tracker.takeback)}</b>
                ({@tracker.takeback_plies}p / {@tracker.takeback_settle_ms}ms)</span>
                <span>search_depth: <b>{@tracker.search_depth}</b></span>
                <span>blind_depth: <b>{@tracker.blind_depth}</b></span>
                <span>max_nodes: <b>{@tracker.max_nodes}</b></span>
                <span>max_ms: <b>{@tracker.max_ms}</b></span>
                <span>transient_ms: <b>{@tracker.transient_ms}</b></span>
                <span>lifted_ms: <b>{@tracker.lifted_ms}</b></span>
                <span>unseen_hold_ms: <b>{@tracker.unseen_hold_ms}</b></span>
                <span>press_count: <b>{to_string(@tracker.press_count)}</b></span>
                <span>misread: <b>{to_string(@tracker.misread)}</b></span>
                <span>dead_squares: <b>{to_string(@tracker.dead_squares)}</b></span>
              </div>
            </details>
          </div>
        </div>
      </.panel>

      <%!-- Live Delivery Trace for this game --%>
      <.panel id="debug-delivery-trace" title={gettext("Live delivery trace (this game)")} flush>
        <:actions>
          <span class="note mono">
            {if @game,
              do: gettext("Game #%{id} · seq %{seq}", id: @game.id, seq: @game.seq),
              else: gettext("No game record")}
          </span>
        </:actions>

        <div :if={@outbox == []} class="empty">
          <span>{gettext("No delivery entries recorded for this game yet.")}</span>
        </div>

        <div :if={@outbox != []} class="table-wrap">
          <table class="debug-trace-table">
            <thead>
              <tr>
                <th scope="col">{gettext("Seq")}</th>
                <th scope="col">{gettext("State")}</th>
                <th scope="col">{gettext("Plies")}</th>
                <th scope="col">{gettext("Mode")}</th>
                <th scope="col">{gettext("Tries")}</th>
                <th scope="col">{gettext("Time")}</th>
                <th scope="col">{gettext("Detail")}</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={row <- @outbox} id={"debug-outbox-#{row.id}"}>
                <td class="mono">#{row.seq}</td>
                <td>
                  <span class={[
                    "debug-pill",
                    case row.state do
                      "sent" -> "ok"
                      "pending" -> "warn"
                      "rejected" -> "bad"
                      _other -> "plain"
                    end
                  ]}>
                    {row.state}
                  </span>
                </td>
                <td class="mono">{row.plies}</td>
                <td class="mono">{if row.replace, do: "replace", else: "append"}</td>
                <td class="mono">{row.attempts}</td>
                <td class="mono">{fmt_time(row.sent_at || row.inserted_at)}</td>
                <td class="mono debug-trace-err">
                  {row.error || row.detail || "—"}
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </.panel>

      <%!-- 500-event Board Debug Log (keeps all BoardDebugLogTest contracts & hooks!) --%>
      <.panel id="debug-log" title={gettext("Board debug log")} flush>
        <:actions>
          <AlnaslWeb.Components.ManualLink.manual_link topic={:board_debug_log} />
          <.button
            id="debug-expand-tech"
            small
            type="button"
            phx-click="debug_expand_tech"
            aria-pressed={to_string(@debug_expand_tech)}
          >
            {if @debug_expand_tech, do: gettext("Collapse tech"), else: gettext("Expand tech")}
          </.button>
          <.button
            id="debug-log-copy"
            small
            type="button"
            phx-hook=".CopyLog"
            data-list="debug-log-lines"
            data-copied={gettext("Copied")}
          >
            {gettext("Copy")}
          </.button>
          <.button
            id="debug-clear"
            small
            type="button"
            phx-click="debug_clear"
            data-confirm={gettext("Clear the in-memory debug log buffer for this board?")}
          >
            {gettext("Clear")}
          </.button>
        </:actions>

        <div class="debug-cats">
          <div class="seg" role="group" aria-label={gettext("Show")}>
            <button
              :for={cat <- cats()}
              id={"debug-cat-#{cat}"}
              type="button"
              phx-click="debug_filter"
              phx-value-cat={cat}
              aria-pressed={to_string(cat == @debug_cat)}
            >
              {BoardLogWords.cat(cat)}
            </button>
          </div>

          <div class="seg" role="group" aria-label={gettext("Severity")}>
            <button
              :for={
                {lvl, label} <- [
                  {:all, gettext("All levels")},
                  {:warn, gettext("Warn+")},
                  {:error, gettext("Errors")}
                ]
              }
              id={"debug-lvl-#{lvl}"}
              type="button"
              phx-click="debug_level"
              phx-value-level={lvl}
              aria-pressed={to_string(lvl == @debug_level)}
            >
              {label}
            </button>
          </div>

          <form
            id="debug-search-form"
            phx-change="debug_search"
            phx-submit="debug_search"
            class="debug-search-form"
          >
            <input
              id="debug-search"
              type="search"
              name="q"
              value={@debug_search}
              placeholder={gettext("Filter events or raw bytes...")}
              aria-label={gettext("Filter debug log events")}
              phx-debounce="150"
            />
          </form>
        </div>

        <ol
          id="debug-log-lines"
          class="log debug-log"
          phx-update="stream"
          phx-hook=".DebugFocus"
          data-ply={debug_ply(@view, @at)}
          data-looking={to_string(@at != nil)}
          data-search={@debug_search}
          data-filter={"#{@debug_cat} #{@debug_level}"}
        >
          <li id="debug-log-empty" class="only-empty empty">
            <span>{gettext("Nothing yet. Lift a piece.")}</span>
          </li>

          <li
            :for={{dom_id, entry} <- @streams.debug_log}
            id={dom_id}
            class={[
              "debug-line",
              to_string(entry.level),
              debug_touch?(entry) && "touch",
              @debug_event_id == entry.id && "picked"
            ]}
            data-entry-id={entry.id}
            data-cat={to_string(entry.cat)}
            data-from={debug_plies(entry) && elem(debug_plies(entry), 0)}
            data-to={debug_plies(entry) && elem(debug_plies(entry), 1)}
          >
            <time datetime={DateTime.to_iso8601(entry.at)}>{Words.time(entry.at)}</time>
            <span class="where">{BoardLogWords.cat(entry.cat)}</span>
            <span class="move">{BoardLogWords.move(entry)}</span>
            <span class="what">{BoardLogWords.text(entry)}</span>
            <details :if={entry.tech} class="debug-tech" open={@debug_expand_tech}>
              <summary>{gettext("Technical detail")}</summary>
              <pre>{entry.tech}</pre>
            </details>
          </li>
        </ol>

        <script :type={Phoenix.LiveView.ColocatedHook} name=".DebugFocus">
          const typing = (el) =>
            el && (el.isContentEditable || /^(INPUT|SELECT|TEXTAREA)$/.test(el.tagName || ""))

          // Where the list stands is held through every change of it: a line
          // that comes in on top, and the search or a filter that takes lines
          // away or gives them back. `held` is a line in sight and how far
          // under the top it stands, noted at each scroll and after each
          // change, since by the time a change is heard of the lines moved.
          const FILTERS = ["data-search", "data-filter"]

          export default {
            mounted() {
              this.shown = null
              this.picked = null
              this.held = null
              this.mark()
              this.watch = new MutationObserver((changes) => {
                this.keep(changes.map(c => c.attributeName).filter(name => FILTERS.includes(name)))
                this.mark()
                this.hold()
              })
              this.watch.observe(this.el, {
                childList: true, attributes: true, attributeFilter: ["data-ply", ...FILTERS]
              })
              this.onScroll = () => this.hold()
              this.el.addEventListener("scroll", this.onScroll, {passive: true})
              this.hold()
              this.onKey = (event) => {
                if (event.defaultPrevented || event.altKey || event.ctrlKey || event.metaKey) return
                if (typing(event.target) || this.el.offsetParent === null) return
                const step = {ArrowUp: -1, ArrowDown: 1}[event.key]
                if (event.key === "Escape" && this.picked) { this.pick(null); return }
                if (!step) return
                event.preventDefault()
                const lines = this.lines()
                if (lines.length === 0) return
                const now = lines.findIndex(li => li.id === this.picked)
                const next = now < 0 ? (step > 0 ? 0 : lines.length - 1)
                  : Math.min(Math.max(now + step, 0), lines.length - 1)
                this.pick(lines[next])
              }
              this.onClick = (event) => {
                if (event.target.closest("summary, a, button, pre")) return
                const li = event.target.closest("li.debug-line")
                if (li) this.pick(li)
              }
              window.addEventListener("keydown", this.onKey)
              this.el.addEventListener("click", this.onClick)
            },
            updated() { this.mark() },
            destroyed() {
              this.watch && this.watch.disconnect()
              window.removeEventListener("keydown", this.onKey)
            },
            // The picked line when it is in sight, else the first that is.
            hold() {
              const box = this.el.getBoundingClientRect()
              if (box.height === 0) return
              const inSight = (li) => {
                const at = li.getBoundingClientRect()
                return at.bottom > box.top + 1 && at.top < box.bottom - 1
              }
              const picked = this.picked && document.getElementById(this.picked)
              const li = picked && inSight(picked) ? picked : this.lines().find(inSight)
              if (!li) { this.held = null; return }
              const id = parseInt(li.dataset.entryId, 10)
              let top = li.getBoundingClientRect().top - box.top
              // The browser scrolls in whole pixels: what that is off by is
              // not to add up, line after line.
              if (this.held && this.held.id === id && Math.abs(this.held.top - top) < 1.5) top = this.held.top
              this.held = {id, top, newest: this.el.scrollTop < 4}
            },
            // At the newest line it stays there, so a list nobody scrolled
            // goes on following the board. Only a search let go of keeps the
            // line it found there too.
            keep(changed) {
              const held = this.held
              if (!held || this.el.offsetParent === null) return
              const found = changed.includes("data-search")
              if (held.newest && !found && !this.picked) { this.el.scrollTop = 0; return }
              const lines = this.lines()
              // Newest first: the line itself, or the next older one.
              const li = lines.find(li => parseInt(li.dataset.entryId, 10) <= held.id) || lines[lines.length - 1]
              if (!li) return
              const at = li.getBoundingClientRect().top - this.el.getBoundingClientRect().top
              this.el.scrollTop += at - held.top
            },
            lines() {
              return Array.from(this.el.querySelectorAll("li.debug-line"))
                .filter(li => li.offsetParent !== null)
            },
            pick(li) {
              this.picked = li ? li.id : null
              this.mark()
              if (!li) {
                this.pushEvent("debug_step", {dir: "live"})
                return
              }
              this.reveal(li)
              this.hold()
              if (li.dataset.entryId) this.pushEvent("debug_pick_event", {id: li.dataset.entryId})
              if (li.dataset.to) this.pushEvent("goto", {ply: li.dataset.to, review: "false"})
            },
            mark() {
              for (const li of this.el.querySelectorAll("li.debug-line")) {
                const want = li.id === this.picked
                if (want !== li.classList.contains("picked")) li.classList.toggle("picked", want)
                if (want) li.setAttribute("aria-selected", "true")
                else if (li.hasAttribute("aria-selected")) li.removeAttribute("aria-selected")
              }
              const ply = parseInt(this.el.dataset.ply || "0", 10)
              const lines = Array.from(this.el.querySelectorAll("li.debug-line"))
              let current = null
              for (const li of lines) {
                const wasCurrent = li.classList.contains("current")
                const from = parseInt(li.dataset.from || "0", 10)
                const to = parseInt(li.dataset.to || "0", 10)
                const hit = !current && ply > 0 && from > 0 && from <= ply && ply <= to
                if (hit) current = li
                if (hit !== wasCurrent) li.classList.toggle("current", hit)
                if (hit) li.setAttribute("aria-current", "true")
                else if (li.hasAttribute("aria-current")) li.removeAttribute("aria-current")
              }
              let source = false
              for (const li of lines) {
                if (li === current) { source = true; continue }
                if (source && li.dataset.from) source = false
                const want = source && li.dataset.cat === "position"
                if (want !== li.classList.contains("source")) li.classList.toggle("source", want)
              }
              const looking = this.el.dataset.looking === "true"
              if (current && looking && this.shown !== ply) this.reveal(current)
              this.shown = looking ? ply : null
            },
            reveal(li) {
              const box = this.el.getBoundingClientRect()
              const at = li.getBoundingClientRect()
              if (at.top < box.top) this.el.scrollTop -= box.top - at.top + 8
              else if (at.bottom > box.bottom) this.el.scrollTop += at.bottom - box.bottom + 8
            }
          }
        </script>

        <script :type={Phoenix.LiveView.ColocatedHook} name=".CopyLog">
          export default {
            mounted() {
              this.el.addEventListener("click", () => {
                const list = document.getElementById(this.el.dataset.list)
                if (!list) return
                const text = Array.from(list.querySelectorAll("li.debug-line"))
                  .map(li => {
                    const part = sel => (li.querySelector(sel) || {}).textContent || ""
                    const tech = part(".debug-tech pre")
                    const mark = li.classList.contains("current") ? "> " : ""
                    return mark + [part("time"), part(".where"), part(".move"), part(".what")].map(s => s.trim()).join("  ") +
                      (tech ? "\n    " + tech.trim().replace(/\n/g, "\n    ") : "")
                  })
                  .join("\n")
                const done = () => {
                  const label = this.el.lastChild
                  const before = label.textContent
                  label.textContent = this.el.dataset.copied
                  setTimeout(() => (label.textContent = before), 1500)
                }
                if (navigator.clipboard && window.isSecureContext) {
                  navigator.clipboard.writeText(text).then(done, () => {})
                } else {
                  const area = document.createElement("textarea")
                  area.value = text
                  document.body.appendChild(area)
                  area.select()
                  try { document.execCommand("copy"); done() } catch (_e) {}
                  area.remove()
                }
              })
            }
          }
        </script>
      </.panel>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".CopyText">
        export default {
          mounted() {
            this.el.addEventListener("click", () => {
              const target = this.el.dataset.copyTarget && document.getElementById(this.el.dataset.copyTarget)
              const text = target ? (target.value ?? target.textContent ?? "") : (this.el.dataset.copyValue || "")
              if (!text || text === "—") return
              const done = () => {
                const before = this.el.textContent
                this.el.textContent = this.el.dataset.copied || "Copied"
                setTimeout(() => (this.el.textContent = before), 1400)
              }
              if (navigator.clipboard && window.isSecureContext) {
                navigator.clipboard.writeText(text).then(done, () => {})
              } else {
                const area = document.createElement("textarea")
                area.value = text
                document.body.appendChild(area)
                area.select()
                try { document.execCommand("copy"); done() } catch (_e) {}
                area.remove()
              }
            })
          }
        }
      </script>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".DownloadJson">
        export default {
          mounted() {
            this.el.addEventListener("click", () => {
              const target = document.getElementById(this.el.dataset.copyTarget)
              if (!target) return
              const blob = new Blob([target.value || target.textContent || "{}"], {type: "application/json"})
              const url = URL.createObjectURL(blob)
              const a = document.createElement("a")
              a.href = url
              a.download = this.el.dataset.filename || "diagnostics.json"
              document.body.appendChild(a)
              a.click()
              a.remove()
              URL.revokeObjectURL(url)
            })
          }
        }
      </script>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :value, :string, required: true

  defp vector_row(assigns) do
    ~H"""
    <div class="debug-vec-row">
      <span class="debug-vec-label">{@label}</span>
      <code id={@id} class="debug-vec-val mono">{@value}</code>
      <.button
        id={"#{@id}-copy"}
        small
        type="button"
        phx-hook=".CopyText"
        data-copy-target={@id}
        data-copied={gettext("Copied")}
        disabled={@value == "—"}
      >
        {gettext("Copy")}
      </.button>
    </div>
    """
  end

  @doc "Builds a clean, serialisable live diagnostics map for JSON export."
  def diagnostics_json(board, game, view, proc, tracker, outbox) do
    snap = view.snap

    payload = %{
      exported_at: DateTime.utc_now() |> DateTime.to_iso8601(),
      board: %{
        id: board.id,
        name: board.name,
        driver: board.driver,
        port: board.port,
        address: snap[:address],
        serial: snap[:serial],
        firmware: snap[:firmware],
        table_no: board.table_no,
        tournament_id: board.tournament_id,
        round: board.round,
        board_no: board.board_no,
        flipped: snap[:flipped],
        enabled: board.enabled,
        connected: snap[:connected?],
        running: snap[:running?],
        last_seen: snap[:last_seen] && DateTime.to_iso8601(snap[:last_seen])
      },
      stats: snap[:stats] || %{},
      process: proc,
      tracker_profile: tracker,
      state: %{
        status: snap[:status],
        detail: snap[:detail] && inspect(snap[:detail]),
        warning: snap[:warning],
        plies: length(snap[:plies] || []),
        standard_start: snap[:standard_start?],
        fen: snap[:fen],
        start_fen: snap[:start_fen],
        raw: view.raw,
        certain: view.certain,
        diff_squares: Enum.map(view.diff || [], &Chess.name/1),
        dead: Enum.map(snap[:dead] || [], &Chess.name/1),
        phantoms:
          Enum.map(snap[:phantoms] || [], fn {sq, piece} ->
            %{square: Chess.name(sq), piece: inspect(piece)}
          end),
        confused:
          Enum.map(snap[:confused] || [], fn {sq, piece, read} ->
            %{square: Chess.name(sq), expected: inspect(piece), read: inspect(read)}
          end),
        unseen:
          Enum.map(snap[:unseen] || [], fn entry ->
            %{square: Chess.name(elem(entry, 0)), piece: inspect(elem(entry, 1))}
          end),
        missing:
          Enum.map(snap[:missing] || [], fn m ->
            %{square: Chess.name(m.square), piece: inspect(m.piece), ack: m.ack}
          end)
      },
      clocks: %{
        board_clock: snap[:board_clock],
        game_clock: snap[:clock],
        clock_check: snap[:clock_check] && inspect(snap[:clock_check]),
        clock_alarm: snap[:clock_alarm] && inspect(snap[:clock_alarm])
      },
      game:
        if(game,
          do: %{
            id: game.id,
            seq: game.seq,
            status: game.status,
            result: game.result,
            paused: game.paused,
            local: game.local
          }
        ),
      delivery:
        Enum.map(outbox, fn e ->
          %{
            seq: e.seq,
            state: e.state,
            plies: e.plies,
            replace: e.replace,
            attempts: e.attempts,
            error: e.error,
            detail: e.detail,
            sent_at: e.sent_at && DateTime.to_iso8601(e.sent_at)
          }
        end),
      recent_events:
        board.id
        |> BoardLog.list(60)
        |> Enum.map(fn e ->
          %{
            at: DateTime.to_iso8601(e.at),
            cat: e.cat,
            level: e.level,
            kind: e.kind,
            move: BoardLogWords.move(e),
            tech: e.tech
          }
        end)
    }

    Jason.encode!(payload, pretty: true)
  end

  defp build_matrix(
         raw,
         certain,
         diff_set,
         dead_set,
         phantom_set,
         confused_map,
         unseen_set,
         missing_set,
         last_set
       ) do
    raw_chars = if is_binary(raw) and byte_size(raw) == 64, do: String.graphemes(raw), else: nil

    cert_chars =
      if is_binary(certain) and byte_size(certain) == 64,
        do: String.graphemes(certain),
        else: List.duplicate(".", 64)

    for sq <- 0..63 do
      name = Chess.name(sq)
      r = if raw_chars, do: Enum.at(raw_chars, sq), else: nil
      c = Enum.at(cert_chars, sq)
      diff? = MapSet.member?(diff_set, sq)
      dead? = MapSet.member?(dead_set, sq)
      phantom? = MapSet.member?(phantom_set, sq)
      confused = Map.get(confused_map, sq)
      unseen? = MapSet.member?(unseen_set, sq)
      missing? = MapSet.member?(missing_set, sq)
      last? = MapSet.member?(last_set, sq)

      tag =
        cond do
          dead? -> "DEAD"
          phantom? -> "GHST"
          confused != nil -> "CONF"
          unseen? -> "UNSN"
          missing? -> "MISS"
          diff? -> "DIFF"
          true -> nil
        end

      notes =
        [
          "#{name}: raw=#{r || "none"}, certain=#{c}",
          if(dead?, do: "dead sensor"),
          if(phantom?, do: "ghost piece, ignored"),
          if(confused, do: "confused (#{inspect(confused)})"),
          if(unseen?, do: "unseen piece"),
          if(missing?, do: "missing from start"),
          if(last?, do: "last move square")
        ]
        |> Enum.reject(&is_nil/1)
        |> Enum.join(" · ")

      %{
        sq: sq,
        name: name,
        dark?: rem(div(sq, 8) + rem(sq, 8), 2) == 1,
        raw: r,
        certain: c,
        empty?: (r || c) == "." and not diff?,
        diff?: diff?,
        dead?: dead?,
        phantom?: phantom?,
        confused: confused,
        unseen?: unseen?,
        missing?: missing?,
        last?: last?,
        tag: tag,
        tooltip: notes
      }
    end
  end

  defp resolve_timeline_mode(:plies, _event_count), do: :plies
  defp resolve_timeline_mode(:events, count) when count > 0, do: :events
  defp resolve_timeline_mode(:auto, count) when count > 0, do: :events
  defp resolve_timeline_mode(_mode, _count), do: :plies

  defp resolve_frame(%{debug_selected_event: %{} = entry, view: view}) do
    live_snap = view.snap
    es = entry[:snap]

    if is_map(es) do
      raw = es[:raw]
      certain = es[:certain] || fen_to_64(es[:fen])
      diff = compute_diff(raw, certain)

      %{
        live?: false,
        snap: Map.merge(live_snap, es),
        raw: raw,
        certain: certain,
        fen: es[:fen],
        start_fen: es[:start_fen] || live_snap[:start_fen],
        diff: diff,
        last_move: es[:last_move],
        dead: es[:dead] || [],
        phantoms: es[:phantoms] || [],
        confused: es[:confused] || [],
        unseen: es[:unseen] || [],
        missing: es[:missing] || [],
        status: es[:status],
        detail: es[:detail],
        warning: es[:warning],
        plies_count: es[:plies_count] || 0,
        clock: es[:clock] || es[:board_clock],
        board_clock: es[:board_clock],
        summary:
          "#{Words.time(entry.at)} · #{BoardLogWords.cat(entry.cat)} · #{BoardLogWords.text(entry)}",
        tech: entry.tech,
        raw_note:
          if(raw == nil,
            do: gettext("No raw sensor frame captured at this event."),
            else: nil
          )
      }
    else
      %{
        live?: false,
        snap: live_snap,
        raw: nil,
        certain: nil,
        fen: nil,
        start_fen: live_snap[:start_fen],
        diff: [],
        last_move: nil,
        dead: [],
        phantoms: [],
        confused: [],
        unseen: [],
        missing: [],
        status: live_snap[:status],
        detail: nil,
        warning: nil,
        plies_count: length(live_snap.plies),
        clock: nil,
        board_clock: nil,
        summary:
          "#{Words.time(entry.at)} · #{BoardLogWords.cat(entry.cat)} · #{BoardLogWords.text(entry)}",
        tech: entry.tech,
        raw_note: gettext("No board snapshot recorded on this log entry.")
      }
    end
  end

  defp resolve_frame(%{at: at, view: view}) when is_integer(at) do
    live_snap = view.snap
    total = length(live_snap.plies)

    if at >= 0 and at < total do
      {certain, last_move} = Enum.at(view.line, at) || {nil, nil}
      fen = Enum.at(view.fens, at)
      ply = if at > 0, do: Enum.at(live_snap.plies, at - 1), else: nil

      summary =
        if ply do
          flags =
            case ply[:flags] || [] do
              [] -> ""
              list -> " [" <> Enum.map_join(list, ", ", &to_string/1) <> "]"
            end

          "#{ply_move_text(at, ply.san)}#{flags}"
        else
          gettext("Start position (ply 0)")
        end

      %{
        live?: false,
        snap: live_snap,
        raw: nil,
        certain: certain,
        fen: fen,
        start_fen: live_snap[:start_fen],
        diff: [],
        last_move: last_move,
        dead: [],
        phantoms: [],
        confused: [],
        unseen: [],
        missing: [],
        status: live_snap[:status],
        detail: nil,
        warning: nil,
        plies_count: at,
        clock: nil,
        board_clock: nil,
        summary: summary,
        tech: nil,
        raw_note: gettext("Historical ply (switch to Events to inspect raw sensor frames).")
      }
    else
      live_frame(view)
    end
  end

  defp resolve_frame(%{view: view}), do: live_frame(view)

  defp live_frame(view) do
    snap = view.snap

    %{
      live?: true,
      snap: snap,
      raw: view.raw,
      certain: view.certain,
      fen: snap[:fen],
      start_fen: snap[:start_fen],
      diff: view.diff || [],
      last_move: snap[:last_move],
      dead: snap[:dead] || [],
      phantoms: snap[:phantoms] || [],
      confused: snap[:confused] || [],
      unseen: snap[:unseen] || [],
      missing: snap[:missing] || [],
      status: snap[:status],
      detail: snap[:detail],
      warning: snap[:warning],
      plies_count: length(snap.plies),
      clock: snap[:clock] || snap[:board_clock],
      board_clock: snap[:board_clock],
      summary:
        cond do
          view.diff != [] ->
            gettext("Live · %{n} square(s) differ", n: length(view.diff))

          view.raw != nil ->
            gettext("Live · Raw sensors match tracker on all 64 squares")

          true ->
            gettext("Live · No raw sensor frame yet")
        end,
      tech: nil,
      raw_note: nil
    }
  end

  defp compute_diff(raw, certain)
       when is_binary(raw) and byte_size(raw) == 64 and is_binary(certain) and
              byte_size(certain) == 64 do
    for sq <- 0..63, :binary.at(raw, sq) != :binary.at(certain, sq), do: sq
  end

  defp compute_diff(_raw, _certain), do: []

  defp fen_to_64(fen) when is_binary(fen) do
    case Alnasl.Position.from_fen(fen) do
      nil -> nil
      board -> Alnasl.Position.to_text(board)
    end
  end

  defp fen_to_64(_other), do: nil

  defp ply_move_text(ply, san) do
    move_no = div(ply + 1, 2)
    if rem(ply, 2) == 1, do: "#{move_no}. #{san}", else: "#{move_no}… #{san}"
  end

  defp anomaly_count(frame) do
    length(frame.diff || []) +
      length(frame.dead || []) +
      length(frame.phantoms || []) +
      length(frame.confused || []) +
      length(frame.unseen || []) +
      length(frame.missing || []) +
      if(frame.warning, do: 1, else: 0)
  end

  defp fmt_squares(nil), do: "0"
  defp fmt_squares([]), do: "0"
  defp fmt_squares(squares), do: Enum.map_join(squares, ", ", &Chess.name/1)

  defp fmt_time(nil), do: "—"
  defp fmt_time(%DateTime{} = dt), do: Words.time(dt)

  defp fmt_int(n) when is_integer(n) and n >= 1_000_000,
    do: "#{Float.round(n / 1_000_000, 1)}M"

  defp fmt_int(n) when is_integer(n) and n >= 1_000,
    do: "#{Float.round(n / 1_000, 1)}k"

  defp fmt_int(n), do: to_string(n)

  defp fmt_clock_ms(nil), do: "—"

  defp fmt_clock_ms(%{white_ms: w, black_ms: b, running: r}) do
    run =
      case r do
        :white -> "W▶"
        :black -> "B▶"
        _ -> "■"
      end

    "#{fmt_ms(w)} / #{fmt_ms(b)} #{run}"
  end

  defp fmt_clock_ms(_other), do: "—"

  defp fmt_ms(ms) when is_integer(ms), do: "#{div(ms, 1000)}s (#{ms}ms)"
  defp fmt_ms(_), do: "—"

  defp debug_touch?(%{data: %{event: %{kind: "touch." <> _}}}), do: true
  defp debug_touch?(_entry), do: false

  defp debug_ply(nil, _at), do: 0
  defp debug_ply(_view, at) when is_integer(at), do: at
  defp debug_ply(view, nil), do: length(view.snap.plies)

  defp debug_plies(%{kind: "move", data: %{ply: ply}}) when is_integer(ply), do: {ply, ply}

  defp debug_plies(%{kind: "correction", data: %{keep: keep, moves: [_ | _] = moves}})
       when is_integer(keep),
       do: {keep + 1, keep + length(moves)}

  defp debug_plies(_entry), do: nil
end
