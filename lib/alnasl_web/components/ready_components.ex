defmodule AlnaslWeb.ReadyComponents do
  @moduledoc """
  The top of the Boards page: how many boards are ready for the round, what
  is still to be sorted out - each with the button that goes with it - and the
  ready ones folded into a line each.

  The findings are `Alnasl.Tables.checks/4`'s; their sentences are
  `AlnaslWeb.TableWords`'s.
  """

  use AlnaslWeb, :html

  alias AlnaslWeb.{Scope, TableWords, Words}

  # Findings shown before the rest folds away.
  @shown 6

  attr :round, :integer, required: true
  attr :tid, :integer, required: true
  attr :checks, :list, required: true
  attr :ready?, :boolean, required: true
  attr :snapshots, :list, required: true
  attr :pairings, :map, required: true, doc: "board number => pairing of the round"
  attr :may_arbiter, :boolean, default: false

  def readiness(assigns) do
    mine = Enum.filter(assigns.snapshots, &(&1[:tournament_id] == assigns.tid))
    ready = ready_boards(mine, assigns.round, assigns.checks)
    by_id = Map.new(assigns.snapshots, &{&1.id, &1})

    {checks, unnumbered} = by_cause(assigns.checks)

    # Worst first; what is only worth knowing comes last.
    findings =
      checks
      |> Enum.sort_by(&order(&1.level))
      |> Enum.with_index()
      |> Enum.map(fn {check, i} -> {check, i, check.board_id && by_id[check.board_id]} end)

    {first, rest} = Enum.split(findings, @shown)

    assigns =
      assign(assigns,
        total: length(mine),
        ready: ready,
        first: first,
        rest: rest,
        todo:
          Enum.count(checks, &(&1.level in [:bad, :warn])) + if(unnumbered == [], do: 0, else: 1),
        unnumbered: length(unnumbered),
        none_numbered?: Enum.all?(mine, &(&1[:table_no] == nil))
      )

    ~H"""
    <section id="round-checks" class="readiness" aria-labelledby="readiness-title">
      <div class="readiness-head">
        <h2 id="readiness-title">
          <%= if @total > 0 do %>
            {gettext("Ready for round %{n}: %{ready} of %{total}",
              n: @round,
              ready: length(@ready),
              total: @total
            )}
          <% else %>
            {gettext("Ready for round %{n}?", n: @round)}
          <% end %>
        </h2>

        <.badge :if={@ready?} id="checks-ready" tone="ok" icon="ok">{gettext("Ready")}</.badge>

        <.badge :if={!@ready?} id="checks-not-ready" tone="warn" icon="warning">
          {gettext("Not ready")}
        </.badge>
      </div>

      <progress
        :if={@total > 0}
        id="readiness-bar"
        class="readiness-bar"
        max={@total}
        value={length(@ready)}
        aria-label={
          gettext("%{ready} of %{total} boards ready", ready: length(@ready), total: @total)
        }
      ></progress>

      <p :if={@checks == []} id="checks-none" class="note">
        {gettext(
          "Every board answers, has its table number, feeds its own board of the round and shows the starting position - the clock too, where there is one."
        )}
      </p>

      <h3 :if={@todo > 0} id="sort-title">{gettext("To sort out (%{count})", count: @todo)}</h3>

      <ul :if={@checks != []} id="checks-list" class="sort-list">
        <li :if={@unnumbered > 0} id="check-unnumbered" class="sort warn">
          <b class="sort-no">{@unnumbered}</b>

          <span class="sort-text">
            <b>{gettext("No table number")}</b>
            <span>
              {gettext("%{count} boards have no table number yet.", count: @unnumbered)}
            </span>
          </span>

          <span :if={@may_arbiter} class="sort-do row">
            <.button id="sort-number-touch" variant="primary" navigate={~p"/boards/number"}>
              {gettext("Number boards by touching them")}
            </.button>
            <.button
              :if={@none_numbered?}
              id="sort-number-order"
              phx-click="number_in_order"
              data-confirm={
                gettext(
                  "Give every board, in the order they were connected, consecutive table numbers - and link each to that board of round %{n}?",
                  n: @round
                )
              }
            >
              {gettext("Number in order")}
            </.button>
          </span>
        </li>

        <.finding :for={entry <- @first} entry={entry} may_arbiter={@may_arbiter} />

        <li :if={@rest != []} class="sort-rest">
          <details id="checks-rest" phx-mounted={JS.ignore_attributes("open")}>
            <summary class="fold">
              <.icon name="chevron" class="fold-mark" />
              {ngettext("%{count} more", "%{count} more", length(@rest))}
            </summary>

            <ul class="sort-list">
              <.finding :for={entry <- @rest} entry={entry} may_arbiter={@may_arbiter} />
            </ul>
          </details>
        </li>
      </ul>

      <details
        :if={@ready != []}
        id="ready-boards"
        class="ready-boards"
        open
        phx-mounted={JS.ignore_attributes("open")}
      >
        <summary class="fold">
          <.icon name="chevron" class="fold-mark" />
          {gettext("Ready (%{count})", count: length(@ready))}
        </summary>

        <ul>
          <li :for={s <- @ready} id={"ready-#{s.id}"}>
            <b class="sort-no">{s.board_no}</b>
            <span class="ready-who">{who(@pairings[s.board_no], s)}</span>
            <span class="ready-how">{how(s)}</span>
            <.button
              id={"change-#{s.id}"}
              small
              variant="ghost"
              phx-click="change_board"
              phx-value-id={s.id}
              aria-label={gettext("Change board %{n}", n: s.board_no)}
            >
              {gettext("Change")}
            </.button>
          </li>
        </ul>
      </details>
    </section>
    """
  end

  attr :entry, :any, required: true, doc: "`{check, index, snapshot | nil}`"
  attr :may_arbiter, :boolean, required: true

  defp finding(assigns) do
    {check, index, board} = assigns.entry
    {tone, sentence} = TableWords.check(check)

    assigns =
      assign(assigns,
        check: check,
        index: index,
        board: board,
        tone: tone,
        sentence: sentence,
        kind: elem(check.what, 0)
      )

    ~H"""
    <li id={"check-#{@index}"} class={["sort", @tone]}>
      <b class="sort-no">{number(@board)}</b>

      <span class="sort-text">
        <b :if={title(@kind, @board)}>{title(@kind, @board)}</b>
        <span>{@sentence}</span>
        <span :if={@kind == :start_wrong and @board} class="note">
          {Words.problem(hd(@board.problems))}
        </span>
      </span>

      <%= case action(@kind, @board) do %>
        <% :open -> %>
          <.button
            id={"sort-open-#{@index}"}
            class="sort-do"
            variant={if @check.level == :bad, do: "primary"}
            navigate={Scope.game_path(@board[:tournament_id], @board.round, @board.board_no)}
          >
            {gettext("Open board")}
          </.button>
        <% :show -> %>
          <.button
            id={"sort-show-#{@index}"}
            class="sort-do"
            variant={if @check.level == :bad, do: "primary"}
            phx-click="show_me"
            phx-value-id={@board.id}
          >
            {gettext("Show which board")}
          </.button>
        <% :change -> %>
          <.button
            :if={@may_arbiter}
            id={"sort-change-#{@index}"}
            class="sort-do"
            phx-click="change_board"
            phx-value-id={@board.id}
          >
            {change_label(@kind)}
          </.button>
        <% nil -> %>
      <% end %>
    </li>
    """
  end

  # One cause, one line. A board without a table number usually feeds no board
  # of the round for that very reason, so it is not said twice; and two or
  # more of them are one line with a count. Returns the checks still listed on
  # their own and the ids of the boards that line stands for.
  defp by_cause(checks) do
    unnumbered = for %{what: {:no_table, _name}, board_id: id} <- checks, do: id
    ids = MapSet.new(unnumbered)
    grouped? = length(unnumbered) > 1

    checks =
      Enum.reject(checks, fn
        %{what: {:no_number, _name}, board_id: id} -> MapSet.member?(ids, id)
        %{what: {:no_table, _name}} -> grouped?
        _other -> false
      end)

    {checks, if(grouped?, do: unnumbered, else: [])}
  end

  # The boards of the round that nothing is said against.
  defp ready_boards(mine, round, checks) do
    troubles = Enum.filter(checks, &(&1.level in [:bad, :warn]))
    ids = MapSet.new(troubles, & &1.board_id)

    # A finding about two boards at once names them instead.
    names =
      for %{what: {_kind, _value, names}} <- troubles,
          is_list(names),
          name <- names,
          into: MapSet.new(),
          do: name

    mine
    |> Enum.filter(fn s ->
      s.round == round and s.board_no != nil and not MapSet.member?(ids, s.id) and
        not MapSet.member?(names, s.name)
    end)
    |> Enum.sort_by(& &1.board_no)
  end

  defp order(:bad), do: 0
  defp order(:warn), do: 1
  defp order(_info), do: 2

  defp number(nil), do: "–"
  defp number(board), do: board[:table_no] || board[:board_no] || "–"

  defp title(:no_signal, board) do
    if board && board.info[:error],
      do: gettext("Cannot open the port"),
      else: gettext("No signal")
  end

  defp title(:start_wrong, _board), do: gettext("Starting position is not right")
  defp title(:no_table, _board), do: gettext("No table number")
  defp title(:no_number, _board), do: gettext("Not linked to a board")
  defp title(:other_board, _board), do: gettext("Another board on this port")

  defp title(kind, _board) when kind in [:duplicate_table, :duplicate_board, :same_serial],
    do: gettext("Seen twice")

  defp title(kind, _board) when kind in [:gap, :gap_match],
    do: gettext("A board number without a board")

  defp title(:outside, _board), do: gettext("Outside the linked tournaments")
  defp title(_info, _board), do: nil

  defp action(_kind, nil), do: nil
  defp action(:start_wrong, _board), do: :open
  defp action(kind, _board) when kind in [:no_signal, :other_board], do: :show
  defp action(kind, _board) when kind in [:no_table, :no_number, :outside], do: :change
  defp action(_info, _board), do: nil

  defp change_label(:no_table), do: gettext("Give a number")
  defp change_label(:no_number), do: gettext("Choose a board")
  defp change_label(_kind), do: gettext("Change")

  defp who(%{white: white, black: black}, _board) when is_binary(white) or is_binary(black),
    do: "#{white || gettext("White")} - #{black || gettext("Black")}"

  defp who(_none, board), do: board.name

  defp how(%{plies: [_ | _]}), do: gettext("Game under way")
  defp how(%{clock_check: :ok}), do: gettext("Position and clock fine")
  defp how(_board), do: gettext("Position fine")
end
