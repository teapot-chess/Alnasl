defmodule AlnaslWeb.WallComponents do
  @moduledoc """
  "Boards now": a pop-up over Live with nothing but the boards as they stand
  now, each in a frame that says how it is doing - in a colour and in words.

  A board shows what its sensors read; a game without a board shows its own
  position. The squares where board and game differ are outlined on a board
  in trouble only: on the others it is a piece in somebody's hand.
  """

  use AlnaslWeb, :html

  alias Alnasl.Attention
  alias AlnaslWeb.{AttentionComponents, Scope, Words}

  @doc "The pop-up. Drawn only while it is open."
  attr :sections, :list, required: true, doc: "Live's sections, with their tiles"
  attr :loose, :list, default: [], doc: "connected boards linked to no game: `%{dom, name, raw}`"

  def wall(assigns) do
    assigns =
      assign(assigns,
        count:
          (assigns.sections |> Enum.map(&length(&1.tiles)) |> Enum.sum()) + length(assigns.loose)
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
          <h2 id="wall-title">{gettext("Boards now")}</h2>

          <ul id="wall-legend" class="wall-legend">
            <li :for={{mark, words} <- legend()} class={"wall-#{mark}"}>{words}</li>
          </ul>

          <.button id="wall-close" small phx-click={close()} phx-mounted={JS.focus()}>
            {gettext("Close")}
          </.button>
        </header>

        <div
          id="wall-fit"
          class="wall-fit"
          phx-hook=".WallFit"
          data-count={@count}
          phx-mounted={JS.ignore_attributes(["style", "data-fitted"])}
        >
          <section :for={section <- @sections} :if={section.tiles != []} class="wall-section">
            <h3 :if={length(@sections) > 1}>
              {section.title || gettext("The hall's own tournament")}
              <span class="note">{gettext("Round %{n}", n: section.round)}</span>
            </h3>

            <ul class="wall-boards">
              <.cell :for={tile <- section.tiles} :key={tile.dom} tile={tile} section={section} />
            </ul>
          </section>

          <section :if={@loose != []} id="wall-loose" class="wall-section">
            <h3>{gettext("Not linked to a game yet")}</h3>

            <ul class="wall-boards">
              <li :for={board <- @loose} id={"wall-" <> board.dom} class="wall-board wall-done">
                <.link navigate={~p"/boards"} aria-label={board.name}>
                  <span class="wall-name">
                    <span class="wall-word">{board.name}</span>
                  </span>

                  <.board
                    position={board.raw}
                    label={gettext("%{name} as it stands", name: board.name)}
                  />

                  <.clocks dom={board.dom} clock={board.clock} />
                </.link>
              </li>
            </ul>
          </section>
        </div>
      </.focus_wrap>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".WallFit">
        // The boards as large as the window takes: of every number of columns,
        // the one that gives the widest board with all rows still in sight.
        // Below SMALLEST nobody can read them: then as many as fit across,
        // and the pop-up scrolls. Without this script the style sheet's own
        // columns stand.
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
            // What a card is taller than it is wide: its name and frame.
            const extra = Math.max(card.offsetHeight - card.offsetWidth, 0)
            // What is not boards: the headings, and the space under the last.
            const taken = grids.reduce((sum, grid) => sum + grid.offsetHeight, 0)
            const around = el.offsetHeight - taken
            const wall = el.closest(".wall")
            const height = wall.clientHeight - (el.getBoundingClientRect().top + wall.scrollTop) - 16

            let columns = 1
            let size = 0
            if (width < 600) {
              columns = counts.reduce((a, b) => a + b, 0) <= 4 ? 1 : 2
              size = (width - (columns - 1) * gap) / columns
            } else {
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

  defp cell(assigns) do
    tile = assigns.tile
    mark = mark(tile)

    assigns =
      assign(assigns,
        mark: mark,
        word: word(mark, tile),
        marks: if(mark != :rebuilt, do: rebuilt(tile)),
        diff: if(mark == :bad, do: tile.raw_diff, else: []),
        last: if(tile.raw == nil or tile.raw_diff == [], do: tile.last)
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
        </span>

        <.board
          position={@tile.raw || @tile.position}
          diff={@diff}
          last={@last}
          label={gettext("Board %{n} as it stands", n: @tile.no)}
        />

        <.clocks dom={@tile.dom} clock={@tile.clock} />

        <span :if={@marks} class="wall-marks">{@marks}</span>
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
