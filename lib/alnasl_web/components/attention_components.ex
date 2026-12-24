defmodule AlnaslWeb.AttentionComponents do
  @moduledoc """
  The words and the rows of "Needs you": what `Alnasl.Attention` found, said
  once, with the button that does something about it.
  """

  use AlnaslWeb, :html

  alias Alnasl.Attention

  # Rows shown before the rest folds away.
  @shown 6

  @doc "The queue at the top of Live: one row per board, worst first."
  attr :items, :list, required: true, doc: "from `item/3`, in `sort/1`'s order"
  attr :now, :integer, required: true, doc: "monotonic milliseconds"
  attr :may_arbiter, :boolean, default: false

  def needs_you(assigns) do
    {first, rest} = Enum.split(assigns.items, @shown)
    assigns = assign(assigns, first: first, rest: rest)

    ~H"""
    <section id="needs-you" class="needs" aria-labelledby="needs-you-title">
      <h2 id="needs-you-title">{gettext("Needs you (%{count})", count: length(@items))}</h2>

      <ul>
        <.row :for={item <- @first} item={item} now={@now} may_arbiter={@may_arbiter} />
      </ul>

      <%!-- A whole hall set up wrong must not push the boards off the page. --%>
      <details
        :if={@rest != []}
        id="needs-rest"
        class="need-rest"
        phx-mounted={JS.ignore_attributes("open")}
      >
        <summary class="fold">
          <.icon name="chevron" class="fold-mark" />
          {ngettext("%{count} more board", "%{count} more boards", length(@rest))}
        </summary>

        <ul>
          <.row :for={item <- @rest} item={item} now={@now} may_arbiter={@may_arbiter} />
        </ul>
      </details>
    </section>
    """
  end

  attr :item, :map, required: true
  attr :now, :integer, required: true
  attr :may_arbiter, :boolean, required: true

  defp row(assigns) do
    ~H"""
    <li id={"need-#{@item.tile.dom}"} class={["need", @item.level]}>
      <.link
        class="need-main"
        navigate={@item.tile.path}
        aria-label={gettext("Open board %{n}", n: @item.tile.no)}
      >
        <span class="need-no">{@item.tile.no}</span>
        <span class="need-text">
          <b id={"need-title-#{@item.tile.dom}"}>{title(@item.kind, @item.tile)}</b>
          <span>{sentence(@item.kind, @item.tile)}</span>
          <span :if={@item.more > 0 or @item.group} class="note">
            {extra(@item)}
          </span>
        </span>
      </.link>

      <span :if={@item.since} id={"need-age-#{@item.tile.dom}"} class="need-age">
        {age(@now - @item.since)}
      </span>

      <%= if @item.kind == :result and @may_arbiter do %>
        <.button
          id={"need-confirm-#{@item.tile.dom}"}
          class="need-do"
          phx-click="result"
          phx-value-t={@item.tid}
          phx-value-board={@item.tile.no}
          phx-value-result={@item.tile.suggestion}
          data-confirm={
            gettext("Board %{n}: finish the game as %{r}?",
              n: @item.tile.no,
              r: @item.tile.suggestion
            )
          }
        >
          {gettext("Confirm %{r}", r: @item.tile.suggestion)}
        </.button>
      <% else %>
        <.button
          id={"need-open-#{@item.tile.dom}"}
          class="need-do"
          navigate={@item.tile.path}
          variant={if @item.level == :bad, do: "primary"}
        >
          {action(@item.kind, @item.tile)}
        </.button>
      <% end %>
    </li>
    """
  end

  @doc """
  One row of the queue for a tile that needs somebody. `group` names its
  tournament when the page shows several.
  """
  def item(tile, tid, group) do
    [kind | rest] = tile.needs

    %{
      tile: tile,
      tid: tid,
      kind: kind,
      level: Attention.level(kind),
      more: length(rest),
      since: tile.since[kind],
      group: group
    }
  end

  @doc "Worst first, and among equals the one that has waited longest."
  def sort(items) do
    Enum.sort_by(items, fn item ->
      {Attention.rank(item.kind), item.since == nil, item.since, item.tile.no}
    end)
  end

  defp extra(%{more: 0, group: group}), do: group

  defp extra(%{more: more, group: group}) do
    also = ngettext("and %{count} more thing", "and %{count} more things", more)
    if group, do: "#{group} · #{also}", else: also
  end

  @doc "The state of a board that needs somebody, in a few words."
  def title(:out_of_sync, _board), do: gettext("Out of sync")
  def title(:no_signal, _board), do: gettext("No signal")
  def title(:wrong_start, _board), do: gettext("Wrong start position")
  def title(:clock_alarm, _board), do: gettext("Clock wrong way")
  def title(:clock_lost, _board), do: gettext("Clock not answering")
  def title(:pairing, _board), do: gettext("Pairing changed in OpenPairings")
  def title(:move_missing, _board), do: gettext("Move missing?")
  def title(:missing, _board), do: gettext("A piece is missing")
  def title(:dead, _board), do: gettext("A square seems dead")
  def title(:phantom, _board), do: gettext("A ghost piece")
  def title(:unseen, _board), do: gettext("A piece is not read")
  def title(:draft, _board), do: gettext("The board remembers it differently")

  def title(:result, board),
    do: gettext("The board suggests %{r}", r: board.suggestion)

  @doc "What is the matter, in a sentence."
  def sentence(:out_of_sync, board),
    do:
      board.alarm ||
        gettext("The board and the game differ. No move is taken until they agree.")

  def sentence(:no_signal, _board),
    do: gettext("The board stopped answering. Check its cable.")

  def sentence(:wrong_start, board), do: problems(board.wrong_start)

  def sentence(:clock_alarm, board),
    do:
      (board.clock_alarm && AlnaslWeb.Words.clock_alarm(board.clock_alarm)) ||
        gettext("The clock runs on the wrong side.")

  def sentence(:clock_lost, _board),
    do: gettext("The moves go on, their times do not. Check the clock and its cable.")

  def sentence(:pairing, _board),
    do: gettext("The pairing changed under a game that had begun. It is yours to settle.")

  def sentence(:move_missing, _board),
    do: gettext("The clock was pressed more often than moves were read.")

  def sentence(:missing, board) do
    board.missing |> Enum.reject(& &1.ack) |> hd() |> AlnaslWeb.Words.missing()
  end

  def sentence(:dead, board), do: AlnaslWeb.Words.dead(hd(board.dead))
  def sentence(:phantom, board), do: AlnaslWeb.Words.phantom(hd(board.phantoms))
  def sentence(:unseen, board), do: AlnaslWeb.Words.unseen(hd(board.unseen))

  def sentence(:draft, _board),
    do: gettext("Compare the board's memory with the game, then take one.")

  def sentence(:result, _board), do: gettext("Nothing is final until you say so.")

  @doc "A wrong starting position in one line: the first mistake, and how many more."
  def problems([:turned | [_ | _] = rest]), do: gettext("Turned round:") <> " " <> problems(rest)
  def problems([first]), do: AlnaslWeb.Words.problem(first)

  def problems([first | rest]),
    do: AlnaslWeb.Words.problem(first) <> " " <> gettext("...and %{n} more", n: length(rest))

  defp action(:move_missing, _board), do: gettext("Check moves")
  defp action(_kind, board), do: gettext("Open board %{n}", n: board.no)

  @doc "How long something has waited, roughly: seconds, minutes, hours."
  def age(ms) when ms < 60_000,
    do: gettext("%{s} s", s: max(div(ms, 1000), 0))

  def age(ms) when ms < 3_600_000, do: gettext("%{m} min", m: div(ms, 60_000))

  def age(ms),
    do: gettext("%{h} h %{m} min", h: div(ms, 3_600_000), m: div(rem(ms, 3_600_000), 60_000))
end
