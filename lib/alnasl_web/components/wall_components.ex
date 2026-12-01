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

  def wall(assigns) do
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

        <section :for={section <- @sections} :if={section.tiles != []} class="wall-section">
          <h3 :if={length(@sections) > 1}>
            {section.title || gettext("The hall's own tournament")}
            <span class="note">{gettext("Round %{n}", n: section.round)}</span>
          </h3>

          <ul class="wall-boards">
            <.cell :for={tile <- section.tiles} :key={tile.dom} tile={tile} section={section} />
          </ul>
        </section>
      </.focus_wrap>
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

        <span :if={@marks} class="wall-marks">{@marks}</span>
      </.link>
    </li>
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
