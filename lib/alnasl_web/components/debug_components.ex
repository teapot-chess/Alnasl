defmodule AlnaslWeb.DebugComponents do
  @moduledoc """
  The Debug page's two columns and its two boards, shared by the live page
  (`AlnaslWeb.DebugLive`) and an old recording (`AlnaslWeb.DebugRecordingLive`).
  The rows are `Alnasl.DebugRows`', the words `AlnaslWeb.DebugWords`'.
  """

  use Phoenix.Component
  use Gettext, backend: AlnaslWeb.Gettext

  import AlnaslWeb.CoreComponents

  alias Alnasl.{DebugRows, Position}
  alias AlnaslWeb.{DebugWords, Words}

  @cats [:pieces, :clock, :questions, :problems]

  @doc "The kinds of rows there is a chip for."
  def cats, do: @cats

  @doc "What is shown until somebody says otherwise: everything but the questions, which are most of it."
  def default_cats, do: [:pieces, :clock, :problems]

  @doc "`cats` with the chip `name` switched; a name that is none of them switches nothing."
  def switch(cats, name) do
    case Enum.find(@cats, &(Atom.to_string(&1) == name)) do
      nil -> cats
      cat -> if cat in cats, do: List.delete(cats, cat), else: [cat | cats]
    end
  end

  @doc "Is `row` one of the kinds in `cats`? Notes, and which game it is, always."
  def shown?(row, cats), do: :notes in row.cats or Enum.any?(row.cats, &(&1 in cats))

  @doc "The row before or after `picked` in `rows`; the last one when nothing is picked."
  def step(rows, nil, _dir), do: List.last(rows)

  def step(rows, picked, "back"),
    do: rows |> Enum.take_while(&(&1.id < picked.id)) |> List.last() || picked

  def step(rows, picked, _on), do: Enum.find(rows, picked, &(&1.id > picked.id))

  attr :rows, :list, required: true
  attr :cats, :list, required: true
  attr :raw?, :boolean, required: true
  attr :bytes?, :boolean, required: true, doc: "does this board come with bytes"
  attr :picked, :map, default: nil
  attr :stats, :map, required: true
  attr :follow?, :boolean, default: false, doc: "new rows arrive at the bottom"
  slot :tools
  slot :empty, required: true

  def feed(assigns) do
    ~H"""
    <section id="debug-feed" class="panel feed">
      <div class="feed-bar">
        <div class="seg" role="group" aria-label={gettext("Show")}>
          <button
            :for={cat <- cats()}
            id={"feed-cat-#{cat}"}
            type="button"
            phx-click="cat"
            phx-value-cat={cat}
            aria-pressed={to_string(cat in @cats)}
          >
            {DebugWords.cat(cat)}
          </button>
        </div>
        <label :if={@bytes?} class="check" for="feed-raw">
          <input
            id="feed-raw"
            type="checkbox"
            checked={@raw?}
            phx-click="raw"
          /> {gettext("Raw")}
        </label>
        {render_slot(@tools)}
      </div>

      <div
        id="feed-scroll"
        class="feed-scroll"
        tabindex="0"
        role="region"
        aria-label={gettext("What the board says, and what Alnasl makes of it")}
        phx-hook=".DebugFeed"
        data-follow={to_string(@follow? and @picked == nil)}
        data-picked={@picked && "feed-row-#{@picked.id}"}
      >
        <div :if={@rows == []} id="feed-empty" class="empty">{render_slot(@empty)}</div>

        <table :if={@rows != []} id="feed-table" class={["feed-table", @raw? && "with-raw"]}>
          <thead>
            <tr>
              <th class="t">{gettext("Time")}</th>
              <th :if={@raw?} class="raw">{gettext("Raw")}</th>
              <th>{gettext("What the board says")}</th>
              <th>{gettext("What Alnasl makes of it")}</th>
            </tr>
          </thead>
          <tbody id="feed-rows">
            <tr
              :for={row <- @rows}
              :key={row.id}
              id={"feed-row-#{row.id}"}
              class={[
                @picked && @picked.id == row.id && "on",
                bad?(row) && "bad",
                row.dir == :tx && "out"
              ]}
              phx-click="pick"
              phx-value-id={row.id}
            >
              <td class="t"><button type="button">{at(row.t)}</button></td>
              <td :if={@raw?} class="raw">
                <span :if={row.dir} class="dir">
                  {if row.dir == :tx, do: gettext("out"), else: gettext("in")}
                </span>
                {short(row)}
              </td>
              <td class="says">{DebugWords.says(row)}</td>
              <td class="makes"><.makes :for={entry <- row.makes} entry={entry} /></td>
            </tr>
          </tbody>
        </table>
      </div>

      <div :if={@raw? and @picked != nil and @picked.bytes != nil} id="feed-bytes" class="feed-bytes">
        <span :for={{bytes, what} <- DebugRows.explain(@picked)}>
          <code>{shorten(bytes, 8)}</code> {DebugWords.byte(what)}
        </span>
      </div>

      <div id="feed-stats" class="feed-stats">
        <span :if={@bytes?}><b>{@stats.bytes}</b> {gettext("bytes in")}</span>
        <span :if={@bytes?}><b>{@stats.messages}</b> {gettext("messages")}</span>
        <span :if={@bytes?} class={@stats.skipped > 0 && "warn"}>
          <b>{@stats.skipped}</b> {gettext("bytes skipped")}
        </span>
        <span :if={@bytes?} class={@stats.damaged > 0 && "warn"}>
          <b>{@stats.damaged}</b> {gettext("damaged")}
        </span>
        <span class={@stats.missed > 0 && "warn"}>
          <b>{@stats.missed}</b> {gettext("not answered")}
        </span>
      </div>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".DebugFeed">
        // Newest at the bottom, and the list stays there by itself - unless
        // somebody scrolled up to read, or picked a line. Up and down go
        // from line to line while the list has the focus.
        export default {
          mounted() {
            this.stick = true
            this.el.addEventListener("scroll", () => {
              const left = this.el.scrollHeight - this.el.scrollTop - this.el.clientHeight
              this.stick = left < 40
            }, {passive: true})
            this.el.addEventListener("keydown", e => {
              const dir = {ArrowUp: "back", ArrowDown: "on"}[e.key]
              if (!dir || e.altKey || e.ctrlKey || e.metaKey) return
              e.preventDefault()
              this.pushEvent("step", {dir})
            })
            this.settle()
          },
          updated() { this.settle() },
          settle() {
            const picked = this.el.dataset.picked
            if (picked && picked !== this.picked) {
              const row = document.getElementById(picked)
              if (row) row.scrollIntoView({block: "nearest"})
            }
            this.picked = picked
            const follow = this.el.dataset.follow === "true"
            // "Go on" is asking for the newest, wherever one was reading.
            if (follow && this.follow === false) this.stick = true
            this.follow = follow
            if (follow && this.stick) this.el.scrollTop = this.el.scrollHeight
          }
        }
      </script>
    </section>
    """
  end

  # Among the problems, for whoever lists those alone, but good news.
  defp bad?(%{says: [{"connected", _data}]}), do: false
  defp bad?(%{cats: cats}), do: :problems in cats

  attr :entry, :map, required: true

  defp makes(assigns) do
    assigns =
      assign(assigns,
        moves: DebugWords.moves(assigns.entry),
        text: DebugWords.makes(assigns.entry),
        later: DebugWords.later(assigns.entry.after)
      )

    ~H"""
    <div class={["make", @entry.level]}>
      <b :for={move <- @moves}>{move}</b> <span :if={@text != ""}>{@text}</span>
      <small :if={@later != ""}>{@later}</small>
    </div>
    """
  end

  attr :row, :map, required: true, doc: "`board` and `certain`, 64 characters each or nil"

  def boards(assigns) do
    assigns = assign(assigns, :differ, DebugRows.differ(assigns.row))

    ~H"""
    <section id="debug-boards" class="panel feed-boards">
      <div>
        <h3>{gettext("The board reports")}</h3>
        <.board
          id="debug-board-raw"
          position={@row.board}
          diff={@differ}
          coords
          label={gettext("The board reports")}
        />
      </div>
      <div>
        <h3>{gettext("Alnasl has")}</h3>
        <.board
          id="debug-board-certain"
          position={@row.certain}
          diff={@differ}
          coords
          label={gettext("Alnasl has")}
        />
      </div>
      <p id="debug-differ" class="note">
        {cond do
          @row.board == nil or @row.certain == nil -> gettext("Nothing to compare yet.")
          @differ == [] -> gettext("The same.")
          true -> gettext("Different on %{squares}.", squares: squares(@differ))
        end}
      </p>
    </section>
    """
  end

  attr :may, :boolean, required: true

  @doc "What the page is while Full debug is off."
  def off(assigns) do
    ~H"""
    <section id="debug-off" class="panel">
      <div class="empty">
        <b>{gettext("Full debug is off")}</b>
        <p>
          {gettext(
            "With it on, this page shows what a board says and what Alnasl makes of it, line by line. Boards and games go on either way, and so do the recordings."
          )}
        </p>
        <div class="row">
          <.button :if={@may} id="debug-turn-on" variant="primary" phx-click="switch">
            {gettext("Turn it on")}
          </.button>
        </div>
      </div>
    </section>
    """
  end

  defp squares(differ) when length(differ) > 8,
    do: ngettext("%{count} square", "%{count} squares", length(differ))

  defp squares(differ), do: Enum.map_join(differ, ", ", &Position.square_name/1)

  # To the millisecond: two rows of one second are two rows for a reason.
  defp at(ms) do
    ms_part = ms |> Integer.mod(1000) |> Integer.to_string() |> String.pad_leading(3, "0")
    "#{ms |> DateTime.from_unix!(:millisecond) |> Words.time()}.#{ms_part}"
  end

  defp short(%{bytes: nil}), do: ""
  defp short(%{bytes: bytes, size: size}) when size > byte_size(bytes), do: shorten(bytes, 10)
  defp short(%{bytes: bytes}), do: shorten(bytes, 10)

  defp shorten(bytes, most) when byte_size(bytes) > most,
    do: DebugWords.hex(binary_part(bytes, 0, most)) <> " ..."

  defp shorten(bytes, _most), do: DebugWords.hex(bytes)
end
