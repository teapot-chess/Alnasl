defmodule AlnaslWeb.WallComponents do
  @moduledoc """
  "Boards now": a full-screen control-room wall over Live showing every board
  as it stands now, framed by status, with live counters, filters, raw-sensor
  vs game position switching, optional player strips, column density control,
  and an optional arbiter hardware-telemetry overlay.
  """

  use AlnaslWeb, :html

  alias Alnasl.Attention
  alias AlnaslWeb.{AttentionComponents, Scope, Words}

  @doc "The control-room pop-up. Drawn only while it is open."
  attr :sections, :list, required: true, doc: "Live's sections, with their tiles"
  attr :loose, :list, default: [], doc: "connected boards linked to no game"
  attr :filter, :string, default: "all"
  attr :board_from, :integer, default: nil
  attr :board_to, :integer, default: nil
  attr :board_search, :string, default: ""
  attr :mode, :string, default: "raw"
  attr :names?, :boolean, default: true
  attr :cols, :string, default: "auto"
  attr :debug?, :boolean, default: false
  attr :may_arbiter, :boolean, default: false

  def wall(assigns) do
    all_tiles = Enum.flat_map(assigns.sections, & &1.tiles)

    counts = %{
      all: length(all_tiles) + length(assigns.loose),
      problems: Enum.count(all_tiles, &(mark(&1) in [:bad, :warn, :ok])),
      playing: Enum.count(all_tiles, &(mark(&1) in [:live, :rebuilt])),
      finished: Enum.count(all_tiles, &(mark(&1) == :done))
    }

    filtered_sections =
      for section <- assigns.sections do
        %{
          section
          | tiles:
              Enum.filter(
                section.tiles,
                &(matches_filter?(&1, assigns.filter) and
                    matches_sector?(
                      &1,
                      assigns.board_from,
                      assigns.board_to,
                      assigns.board_search
                    ))
              )
        }
      end

    visible_loose =
      if assigns.filter == "all" and is_nil(assigns.board_from) and is_nil(assigns.board_to) do
        Enum.filter(assigns.loose, &loose_match?(&1, assigns.board_search))
      else
        []
      end

    shown_count =
      (filtered_sections |> Enum.map(&length(&1.tiles)) |> Enum.sum()) + length(visible_loose)

    assigns =
      assign(assigns,
        counts: counts,
        filtered_sections: filtered_sections,
        visible_loose: visible_loose,
        count: shown_count
      )

    ~H"""
    <div
      id="live-wall"
      class="wall"
      role="dialog"
      aria-modal="true"
      aria-labelledby="wall-title"
      phx-window-keydown={close()}
      phx-key="Escape"
    >
      <.focus_wrap id="wall-focus" class="wall-page">
        <header class="wall-head">
          <div class="wall-head-top">
            <div class="wall-brand">
              <h2 id="wall-title">{gettext("Boards now")}</h2>
              <span class="wall-pill mono">{gettext("%{n} boards", n: @counts.all)}</span>
              <span :if={@counts.problems > 0} class="wall-pill wall-pill-bad mono">
                {gettext("%{n} attention", n: @counts.problems)}
              </span>
            </div>

            <ul id="wall-legend" class="wall-legend">
              <li :for={{mark, words} <- legend()} class={"wall-#{mark}"}>{words}</li>
            </ul>

            <.button id="wall-close" small phx-click={close()} phx-mounted={JS.focus()}>
              {gettext("Close")}
            </.button>
          </div>

          <div id="wall-controls" class="wall-controls">
            <div class="seg" role="group" aria-label={gettext("Filter boards")}>
              <button
                :for={
                  {key, label, n} <- [
                    {"all", gettext("All"), @counts.all},
                    {"problems", gettext("Attention"), @counts.problems},
                    {"playing", gettext("Playing"), @counts.playing},
                    {"finished", gettext("Finished"), @counts.finished}
                  ]
                }
                id={"wall-filter-#{key}"}
                type="button"
                phx-click="wall_filter"
                phx-value-filter={key}
                aria-pressed={to_string(@filter == key)}
              >
                {label} <span class="wall-btn-count mono">{n}</span>
              </button>
            </div>

            <div class="seg" role="group" aria-label={gettext("Position source")}>
              <button
                id="wall-mode-raw"
                type="button"
                phx-click="wall_mode"
                phx-value-mode="raw"
                aria-pressed={to_string(@mode == "raw")}
              >
                {gettext("Sensors")}
              </button>
              <button
                id="wall-mode-game"
                type="button"
                phx-click="wall_mode"
                phx-value-mode="game"
                aria-pressed={to_string(@mode == "game")}
              >
                {gettext("Game")}
              </button>
            </div>

            <div class="seg" role="group" aria-label={gettext("Grid columns")}>
              <button
                :for={
                  {val, label} <- [
                    {"auto", gettext("Auto")},
                    {"4", "4"},
                    {"6", "6"},
                    {"8", "8"}
                  ]
                }
                id={"wall-cols-#{val}"}
                type="button"
                phx-click="wall_cols"
                phx-value-cols={val}
                aria-pressed={to_string(@cols == val)}
              >
                {label}
              </button>
            </div>

            <form id="wall-sector-form" phx-change="wall_sector_filter" class="row tight">
              <label for="wall-board-from" class="sr-only">{gettext("From board")}</label>
              <input
                id="wall-board-from"
                type="number"
                min="1"
                max="9999"
                name="wall_sector[from]"
                value={@board_from}
                placeholder={gettext("From")}
                class="input num-m"
              />
              <label for="wall-board-to" class="sr-only">{gettext("To board")}</label>
              <input
                id="wall-board-to"
                type="number"
                min="1"
                max="9999"
                name="wall_sector[to]"
                value={@board_to}
                placeholder={gettext("To")}
                class="input num-m"
              />
              <label for="wall-board-search" class="sr-only">
                {gettext("Search player or board")}
              </label>
              <input
                id="wall-board-search"
                type="search"
                name="wall_sector[q]"
                value={@board_search}
                placeholder={gettext("Search")}
                phx-debounce="200"
                class="input"
              />
              <.button
                :if={@board_from != nil or @board_to != nil or @board_search != ""}
                id="wall-sector-clear"
                small
                type="button"
                variant="ghost"
                phx-click="clear_wall_sector_filter"
              >
                {gettext("Clear")}
              </.button>
            </form>

            <div class="wall-toggles">
              <button
                id="wall-toggle-names"
                type="button"
                class={["btn small", @names? && "active"]}
                phx-click="wall_names"
                aria-pressed={to_string(@names?)}
              >
                {gettext("Players")}
              </button>

              <button
                :if={@may_arbiter}
                id="wall-toggle-debug"
                type="button"
                class={["btn small debug-toggle", @debug? && "on"]}
                phx-click="wall_debug"
                aria-pressed={to_string(@debug?)}
              >
                <span class="debug-dot" aria-hidden="true"></span>
                {gettext("Telemetry")}
              </button>
            </div>
          </div>
        </header>

        <div
          id="wall-fit"
          class="wall-fit"
          phx-hook=".WallFit"
          data-count={@count}
          data-cols={@cols}
          phx-mounted={JS.ignore_attributes(["style", "data-fitted"])}
        >
          <div :if={@count == 0} id="wall-empty" class="empty">
            <b>{gettext("No boards match this filter")}</b>
            <.button small type="button" phx-click="wall_filter" phx-value-filter="all">
              {gettext("Show all boards")}
            </.button>
          </div>

          <section
            :for={section <- @filtered_sections}
            :if={section.tiles != []}
            class="wall-section"
          >
            <h3 :if={length(@filtered_sections) > 1}>
              {section.title || gettext("The hall's own tournament")}
              <span class="note">{gettext("Round %{n}", n: section.round)}</span>
            </h3>

            <ul class="wall-boards">
              <.cell
                :for={tile <- section.tiles}
                :key={tile.dom}
                tile={tile}
                section={section}
                mode={@mode}
                names?={@names?}
                debug?={@debug?}
              />
            </ul>
          </section>

          <section :if={@visible_loose != []} id="wall-loose" class="wall-section">
            <h3>{gettext("Not linked to a game yet")}</h3>

            <ul class="wall-boards">
              <li
                :for={board <- @visible_loose}
                id={"wall-" <> board.dom}
                class="wall-board wall-done"
              >
                <.link navigate={~p"/boards"} aria-label={board.name}>
                  <span class="wall-name">
                    <span class="wall-word">{board.name}</span>
                  </span>

                  <.board
                    position={board.raw}
                    label={gettext("%{name} as it stands", name: board.name)}
                  />

                  <.clocks dom={board.dom} clock={board.clock} />

                  <span :if={@debug?} class="wall-debug mono">
                    {fmt_signal(board[:polls_ok], board[:polls_missed])}
                    <%= if board[:serial] || board[:port] do %>
                      · {board[:serial] || board[:port]}
                    <% end %>
                  </span>
                </.link>
              </li>
            </ul>
          </section>
        </div>
      </.focus_wrap>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".WallFit">
        const SMALLEST = 176
        export default {
          mounted() {
            this.refit = () => this.fit()
            window.addEventListener("resize", this.refit)
            this.fit()
          },
          updated() { this.fit() },
          destroyed() { window.removeEventListener("resize", this.refit) },
          fit() {
            const el = this.el
            const card = el.querySelector(".wall-board")
            if (!card) return
            const grids = Array.from(el.querySelectorAll(".wall-boards"))
            const counts = grids.map((grid) => grid.children.length)
            const gap = parseFloat(getComputedStyle(grids[0]).columnGap) || 0
            const width = el.clientWidth
            const forced = parseInt(el.dataset.cols || "", 10)

            let columns = 1
            let size = 0

            if (!Number.isNaN(forced) && forced > 0 && width >= 600) {
              columns = forced
              size = (width - (columns - 1) * gap) / columns
            } else if (width < 600) {
              columns = counts.reduce((a, b) => a + b, 0) <= 4 ? 1 : 2
              size = (width - (columns - 1) * gap) / columns
            } else {
              const extra = Math.max(card.offsetHeight - card.offsetWidth, 0)
              const taken = grids.reduce((sum, grid) => sum + grid.offsetHeight, 0)
              const around = el.offsetHeight - taken
              const wall = el.closest(".wall")
              const height = wall.clientHeight - (el.getBoundingClientRect().top + wall.scrollTop) - 16
              for (let n = 1; n <= Math.max(...counts); n++) {
                const rows = counts.reduce((sum, count) => sum + Math.ceil(count / n), 0)
                const across = (width - (n - 1) * gap) / n
                const down = (height - around - rows * (extra + gap)) / rows
                if (Math.min(across, down) > size) { columns = n; size = Math.min(across, down) }
              }
              if (size < SMALLEST) {
                columns = Math.max(Math.floor((width + gap) / (SMALLEST + gap)), 1)
                size = (width - (columns - 1) * gap) / columns
              }
            }
            el.style.setProperty("--wall-cols", columns)
            el.style.setProperty("--wall-cell", `${Math.floor(size)}px`)
            el.dataset.fitted = ""
          }
        }
      </script>
    </div>
    """
  end

  attr :tile, :map, required: true
  attr :section, :map, required: true
  attr :mode, :string, default: "raw"
  attr :names?, :boolean, default: true
  attr :debug?, :boolean, default: false

  defp cell(assigns) do
    tile = assigns.tile
    mark = mark(tile)

    position =
      if assigns.mode == "game",
        do: tile.position || tile.raw,
        else: tile.raw || tile.position

    assigns =
      assign(assigns,
        mark: mark,
        position: position,
        word: word(mark, tile),
        marks: if(mark != :rebuilt, do: rebuilt(tile)),
        diff: if(mark == :bad or assigns.debug?, do: tile.raw_diff, else: []),
        last: if(assigns.mode == "game" or tile.raw == nil or tile.raw_diff == [], do: tile.last)
      )

    ~H"""
    <li id={"wall-#{@tile.dom}"} class={["wall-board", "wall-#{@mark}"]}>
      <.link
        navigate={Scope.game_path(@section.tid, @section.round, @tile.no)}
        aria-label={gettext("Board %{n}: %{state}", n: @tile.no, state: @word)}
      >
        <span class="wall-name">
          <b>{@tile.no}</b>
          <span class="wall-word">{@word}</span>
          <span :if={@tile.count > 0} class="wall-plies mono">{@tile.count}p</span>
        </span>

        <span :if={@names? and (@tile.black || @tile.white)} class="wall-player wall-player-black">
          <span class="dot black" aria-hidden="true"></span>
          <span class="wall-player-name">{@tile.black || "—"}</span>
        </span>

        <.board
          position={@position}
          diff={@diff}
          last={@last}
          label={gettext("Board %{n} as it stands", n: @tile.no)}
        />

        <span :if={@names? and (@tile.black || @tile.white)} class="wall-player wall-player-white">
          <span class="dot white" aria-hidden="true"></span>
          <span class="wall-player-name">{@tile.white || "—"}</span>
        </span>

        <.clocks dom={@tile.dom} clock={@tile.clock} />

        <span :if={@marks} class="wall-marks">{@marks}</span>

        <span :if={@debug?} class="wall-debug mono">
          {fmt_signal(@tile[:polls_ok], @tile[:polls_missed])} · Δ{length(@tile.raw_diff || [])}
          <%= if @tile[:serial] || @tile[:port] do %>
            · {@tile[:serial] || @tile[:port]}
          <% end %>
        </span>
      </.link>
    </li>
    """
  end

  attr :dom, :string, required: true
  attr :clock, :map, default: nil, doc: "`nil` for a board that has shown none"

  defp clocks(assigns) do
    ~H"""
    <span :if={@clock} id={"wall-clock-" <> @dom} class="wall-clocks">
      <span>
        <span class="dot white" aria-hidden="true"></span>
        <span class="sr-only">{gettext("White")}</span>
        <.clock
          id={"wall-clock-#{@dom}-white"}
          ms={@clock.white_ms}
          running={@clock.running == :white}
        />
      </span>
      <span>
        <span class="dot black" aria-hidden="true"></span>
        <span class="sr-only">{gettext("Black")}</span>
        <.clock
          id={"wall-clock-#{@dom}-black"}
          ms={@clock.black_ms}
          running={@clock.running == :black}
        />
      </span>
    </span>
    """
  end

  defp matches_filter?(_tile, "all"), do: true
  defp matches_filter?(tile, "problems"), do: mark(tile) in [:bad, :warn, :ok]
  defp matches_filter?(tile, "playing"), do: mark(tile) in [:live, :rebuilt]
  defp matches_filter?(tile, "finished"), do: mark(tile) == :done
  defp matches_filter?(_tile, _other), do: true

  defp matches_sector?(tile, from, to, q) do
    from_ok = is_nil(from) or tile.no >= from
    to_ok = is_nil(to) or tile.no <= to
    q_ok = tile_query_match?(tile, q)
    from_ok and to_ok and q_ok
  end

  defp tile_query_match?(_tile, q) when q in [nil, ""], do: true

  defp tile_query_match?(tile, q) do
    needle = String.downcase(q)

    [
      Integer.to_string(tile.no),
      tile[:label],
      tile[:white],
      tile[:black],
      tile[:board_name]
    ]
    |> Enum.any?(fn
      val when is_binary(val) -> String.contains?(String.downcase(val), needle)
      _other -> false
    end)
  end

  defp loose_match?(_board, q) when q in [nil, ""], do: true

  defp loose_match?(board, q) do
    needle = String.downcase(q)

    [board[:name], board[:serial], board[:port]]
    |> Enum.any?(fn
      val when is_binary(val) -> String.contains?(String.downcase(val), needle)
      _other -> false
    end)
  end

  defp fmt_signal(ok, missed) when is_integer(ok) and is_integer(missed) and ok + missed > 0 do
    pct = Float.round(ok * 100.0 / (ok + missed), 0) |> trunc()
    "#{pct}% (#{ok}/#{missed})"
  end

  defp fmt_signal(_ok, _missed), do: "—"

  @doc """
  The frame of a board: `:bad` a problem, `:warn` something to check, `:ok` a
  result to confirm, `:rebuilt` moves reconstructed or guessed, `:done`
  finished or without a board, `:live` nothing the matter. The first that
  holds, in that order.
  """
  def mark(tile) do
    levels = Enum.map(tile.needs, &Attention.level/1)

    cond do
      :bad in levels -> :bad
      :warn in levels -> :warn
      :ok in levels -> :ok
      tile.reconstructed + tile.guessed > 0 -> :rebuilt
      tile.state in [:finished, :unlinked] -> :done
      true -> :live
    end
  end

  # Short: the queue's sentence does not fit above a diagram.
  defp word(:ok, tile), do: gettext("Result? %{r}", r: tile.suggestion)

  defp word(mark, tile) when mark in [:bad, :warn],
    do: AttentionComponents.title(hd(tile.needs), tile)

  defp word(:rebuilt, tile), do: rebuilt(tile)
  defp word(:done, %{result: result}) when result not in [nil, "", "*"], do: result
  defp word(_mark, tile), do: state_word(tile.state)

  # "1 move guessed, 3 moves reconstructed", or nothing.
  defp rebuilt(tile) do
    said =
      for {flag, count} <- [guessed: tile.guessed, recovered: tile.reconstructed],
          count > 0,
          do: Words.marks(flag, count)

    if said != [], do: Enum.join(said, ", ")
  end

  defp legend do
    [
      bad: gettext("Problem"),
      warn: gettext("To check"),
      rebuilt: gettext("Moves reconstructed or guessed"),
      ok: gettext("Result to confirm"),
      done: gettext("Finished")
    ]
  end

  # Closed, the keyboard goes back to the button that opened it.
  defp close, do: JS.focus(to: "#open-live-wall") |> JS.push("close_wall")
end
