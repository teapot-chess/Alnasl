defmodule AlnaslWeb.DebugLive do
  @moduledoc """
  What one board says and what Alnasl makes of it, as it happens: with a game
  on it or without. In the menu of whoever may arbitrate in the hall; while
  Full debug is off (`Alnasl.BoardLog.enabled?/0`) it has the switch and
  nothing else.

  Nothing here touches the board or the game. The board's process hands on
  what passes through it (`Alnasl.BoardFeed`), this page makes rows of it
  (`Alnasl.DebugRows`) and keeps the newest few hundred for as long as it is
  open. What went before is in the recording, a line at a time as well
  (`AlnaslWeb.DebugRecordingLive`).
  """

  use AlnaslWeb, :live_view

  alias Alnasl.{BoardFeed, BoardLog, Boards, DebugRows, Placements, Settings}
  alias AlnaslWeb.DebugComponents
  alias AlnaslWeb.Words

  # Rows kept, and dropped to, a hundred at a time: a list that loses its
  # first line with every new one is a list that is sent again every time.
  # The questions have a drawer of their own, or an hour of them would push
  # the one move that went wrong off the page.
  @keep 300
  @keep_quiet 100
  @slack 100
  # Paused is for reading, and reading takes a while.
  @keep_paused 2_000
  @flush_ms 150

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: gettext("Debug"),
       on?: BoardLog.enabled?(),
       options: [],
       board: nil,
       cats: DebugComponents.default_cats(),
       raw?: false,
       paused?: false,
       behind: 0,
       feed: DebugRows.new(),
       now: %{board: nil, certain: nil},
       stats: DebugRows.new().stats,
       kept: %{},
       rows: [],
       picked: nil,
       flushing?: false,
       stale?: false
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    socket = assign(socket, :options, options(socket))

    case {socket.assigns.live_action, params["board"]} do
      {:board, text} ->
        case find(socket, text) do
          nil ->
            {:noreply,
             socket
             |> put_flash(:error, gettext("There is no such board in this hall."))
             |> push_patch(to: ~p"/debug")}

          board ->
            {:noreply, open(socket, board)}
        end

      # Straight to the board there is, where there is one.
      {:index, _none} ->
        case socket.assigns.options do
          [{_label, id}] when socket.assigns.on? -> {:noreply, push_patch(socket, to: path(id))}
          _none_or_many -> {:noreply, close(socket)}
        end
    end
  end

  defp path(id), do: ~p"/debug/#{id}"

  # The boards of this hall, by the names the Boards page gives them.
  defp options(%{assigns: %{may_arbiter: true, current_scope: scope}}) do
    for board <- Alnasl.Halls.here(scope, Boards.list()), do: {label(board), board.id}
  end

  defp options(_socket), do: []

  defp label(%{board_no: no, round: round, name: name}) when is_integer(no) and is_integer(round),
    do: gettext("%{name} - round %{round}, board %{board}", name: name, round: round, board: no)

  defp label(%{name: name}), do: gettext("%{name} - no game", name: name)

  defp find(socket, text) do
    with {id, ""} <- Integer.parse(text),
         %{} = board <- Boards.get(id),
         true <- Placements.can?(socket.assigns.current_scope, :arbiter, board) do
      board
    else
      _none -> nil
    end
  end

  defp open(socket, board) do
    socket = close(socket)
    listen? = connected?(socket) and socket.assigns.on?
    # First listen, then look: a row twice is better than a row missed.
    if listen?, do: BoardFeed.subscribe(board.id)
    socket |> assign(board: Boards.page_snapshot(board)) |> begin()
  end

  defp close(socket) do
    if board = socket.assigns.board, do: BoardFeed.unsubscribe(board.id)
    socket |> assign(board: nil) |> begin()
  end

  defp begin(socket) do
    board = socket.assigns.board || %{}

    feed =
      DebugRows.new(
        driver: board[:driver],
        address: board[:address],
        flipped: board[:flipped],
        board: board[:raw],
        certain: board[:certain],
        connected?: board[:connected?]
      )

    assign(socket,
      feed: feed,
      now: DebugRows.now(feed),
      stats: feed.stats,
      kept: %{},
      rows: [],
      picked: nil,
      paused?: false,
      behind: 0
    )
  end

  # --- what the person does -------------------------------------------------------

  @impl true
  def handle_event("open", %{"debug" => %{"id" => id}}, socket) do
    case Integer.parse(id) do
      {id, ""} -> {:noreply, push_patch(socket, to: path(id))}
      _none -> {:noreply, push_patch(socket, to: ~p"/debug")}
    end
  end

  def handle_event("cat", %{"cat" => cat}, socket) do
    cats = DebugComponents.switch(socket.assigns.cats, cat)
    {:noreply, socket |> assign(cats: cats) |> show()}
  end

  def handle_event("raw", _params, socket),
    do: {:noreply, assign(socket, raw?: not socket.assigns.raw?)}

  def handle_event("pause", _params, %{assigns: %{paused?: true}} = socket),
    do: {:noreply, socket |> assign(paused?: false, behind: 0, picked: nil) |> show()}

  def handle_event("pause", _params, socket), do: {:noreply, assign(socket, paused?: true)}

  # The same row again puts it back: the list goes on by itself.
  def handle_event("pick", %{"id" => id}, socket) do
    %{rows: rows, picked: picked} = socket.assigns

    case Enum.find(rows, &(to_string(&1.id) == id)) do
      %{id: id} when picked != nil and picked.id == id -> {:noreply, assign(socket, picked: nil)}
      row -> {:noreply, assign(socket, picked: row || picked)}
    end
  end

  def handle_event("step", %{"dir" => dir}, socket) do
    %{rows: rows, picked: picked} = socket.assigns
    {:noreply, assign(socket, picked: DebugComponents.step(rows, picked, dir))}
  end

  def handle_event(
        "note",
        %{"note" => %{"text" => text}},
        %{assigns: %{board: %{id: id}}} = socket
      ) do
    text = text |> String.trim() |> String.slice(0, 500)

    with true <- text != "",
         %{} = board <- find(socket, to_string(id)),
         :ok <- Boards.note(board, text) do
      {:noreply, socket}
    else
      false -> {:noreply, socket}
      _down -> {:noreply, put_flash(socket, :error, gettext("The board is not connected."))}
    end
  end

  def handle_event("switch", _params, socket) do
    Settings.put("board_debug_log", not BoardLog.enabled?())
    {:noreply, socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # --- what the board does ----------------------------------------------------------

  @impl true
  def handle_info({:board_feed, id, t, item}, %{assigns: %{board: %{id: id}}} = socket) do
    {feed, rows} = take(socket.assigns, t, item)
    kept = Enum.reduce(rows, socket.assigns.kept, &Map.put(&2, &1.id, &1))
    stale? = socket.assigns.stale? or news?(item)
    {:noreply, socket |> assign(feed: feed, kept: kept, stale?: stale?) |> flush_soon()}
  end

  def handle_info(:flush, socket) do
    socket = assign(socket, flushing?: false)
    board = socket.assigns.board
    socket = if socket.assigns.stale? and board, do: look_again(socket, board), else: socket
    {:noreply, socket |> prune() |> show()}
  end

  def handle_info({:setting, "board_debug_log"}, socket) do
    socket = assign(socket, on?: BoardLog.enabled?())

    case socket.assigns.board do
      %{id: id} -> {:noreply, open(socket, Boards.get(id))}
      nil -> {:noreply, push_patch(socket, to: ~p"/debug")}
    end
  end

  def handle_info(_other, socket), do: {:noreply, socket}

  # The board was put on another game, or turned round. What Alnasl has now
  # is asked of the board itself: a game taken up again begins where it was.
  defp take(assigns, t, {:cfg, cfg}) do
    feed = %{assigns.feed | flipped: cfg.flipped == true}
    here = Boards.page_snapshot(assigns.board.id) || %{}
    game = Map.take(cfg, [:round, :board, :game])

    if game == assigns.feed.game,
      do: {feed, []},
      else: DebugRows.feed(%{feed | game: game}, t, {:game, game, here[:certain]})
  end

  defp take(assigns, t, item), do: DebugRows.feed(assigns.feed, t, item)

  # What changes the line above the list.
  defp news?({:cfg, _cfg}), do: true
  defp news?({:heard, _, event}) when event in [:connected, :disconnected], do: true
  defp news?({:heard, _, {:info, _}}), do: true
  defp news?(_item), do: false

  defp look_again(socket, board) do
    assign(socket, stale?: false, board: Boards.page_snapshot(board.id) || board)
  end

  # A loop with a bad cable has a hundred things a second to say; a page
  # has six chances a second to say them.
  defp flush_soon(%{assigns: %{flushing?: true}} = socket), do: socket

  defp flush_soon(socket) do
    Process.send_after(self(), :flush, @flush_ms)
    assign(socket, flushing?: true)
  end

  defp prune(socket) do
    %{kept: kept, paused?: paused?} = socket.assigns
    {quiet, main} = kept |> Map.values() |> Enum.split_with(&(&1.cats == [:questions]))
    main = newest(main, if(paused?, do: @keep_paused, else: @keep))
    quiet = newest(quiet, if(paused?, do: @keep_paused, else: @keep_quiet))

    if length(main) + length(quiet) == map_size(kept),
      do: socket,
      else: assign(socket, kept: Map.new(main ++ quiet, &{&1.id, &1}))
  end

  defp newest(rows, keep) do
    if length(rows) > keep + @slack,
      do: rows |> Enum.sort_by(& &1.id, :desc) |> Enum.take(keep),
      else: rows
  end

  # Puts on the page what is kept and asked for. Paused, the list stands
  # still and only says how far behind it is.
  defp show(%{assigns: %{paused?: true} = assigns} = socket) do
    shown = shown(assigns)
    last = List.last(assigns.rows)
    behind = if last, do: Enum.count(shown, &(&1.id > last.id)), else: length(shown)
    here = Enum.filter(shown, &(last == nil or &1.id <= last.id))
    socket |> assign(behind: behind, stats: assigns.feed.stats) |> put_rows(here)
  end

  defp show(%{assigns: assigns} = socket) do
    socket
    |> assign(stats: assigns.feed.stats, now: DebugRows.now(assigns.feed))
    |> put_rows(shown(assigns))
  end

  defp shown(%{kept: kept, cats: cats}) do
    kept
    |> Map.values()
    |> Enum.filter(&DebugComponents.shown?(&1, cats))
    |> Enum.sort_by(& &1.id)
  end

  # What came of a row often comes later: the one picked is kept current.
  defp put_rows(socket, rows) do
    picked = socket.assigns.picked
    assign(socket, rows: rows, picked: picked && Enum.find(rows, picked, &(&1.id == picked.id)))
  end

  # --- the page ------------------------------------------------------------------------

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      nav={:full_debug}
      help={:debug}
      link={@link}
      hall={@hall}
      update={@update}
      box={@box}
      locale={@locale}
      scope={@current_scope}
      path={@current_path}
      title={gettext("Debug")}
    >
      <:actions>
        <.button :if={@on? and @may_arbiter} id="debug-turn-off" small phx-click="switch">
          {gettext("Turn Full debug off")}
        </.button>
      </:actions>

      <DebugComponents.off :if={not @on? or not @may_arbiter} may={@may_arbiter} />

      <div :if={@on? and @may_arbiter} class="debug-page">
        <div class="feed-top">
          <.form for={%{}} as={:debug} id="debug-open" phx-change="open" class="row">
            <label class="sr-only" for="debug-board-id">{gettext("Board")}</label>
            <select id="debug-board-id" name="debug[id]" class="input fit">
              {Phoenix.HTML.Form.options_for_select(
                [{gettext("Pick a board"), ""} | @options],
                @board && @board.id
              )}
            </select>
          </.form>

          <span :if={@board} id="debug-connected" class={["flag", @board.connected? && "ok"]}>
            {if @board.connected?, do: gettext("Connected"), else: gettext("Not connected")}
          </span>
          <span :if={@board} id="debug-about" class="note">{about(@board)}</span>

          <div :if={@board} class="feed-do">
            <.button id="debug-look-back" small navigate={~p"/debug/#{@board.id}/recording/current"}>
              {gettext("Look back")}
            </.button>
            <.button
              id="debug-save"
              small
              href={~p"/files/capture/#{@board.id}/current"}
              download
            >{gettext("Save recording")}</.button>
          </div>
        </div>

        <p :if={@board && note(@board)} id="debug-note-board" class="note">{note(@board)}</p>

        <div :if={@board == nil} id="debug-none" class="panel">
          <div class="empty">
            <b>{gettext("Pick a board")}</b>
            <p>{gettext("Any board that is connected will do, with a game on it or without.")}</p>
          </div>
        </div>

        <div :if={@board} class="feed-wrap">
          <DebugComponents.feed
            rows={@rows}
            cats={@cats}
            raw?={@raw? and wired?(@board)}
            bytes?={wired?(@board)}
            picked={@picked}
            stats={@stats}
            follow?={not @paused?}
          >
            <:tools>
              <.button id="debug-pause" small phx-click="pause" aria-pressed={to_string(@paused?)}>
                {cond do
                  not @paused? -> gettext("Pause")
                  @behind == 0 -> gettext("Go on")
                  true -> gettext("Go on (%{n} new)", n: @behind)
                end}
              </.button>
              <form id="debug-note" phx-submit="note" class="feed-note">
                <label class="sr-only" for="debug-note-text">{gettext("Note")}</label>
                <input
                  id="debug-note-text"
                  name="note[text]"
                  class="input"
                  maxlength="500"
                  autocomplete="off"
                  placeholder={gettext("what you just did")}
                />
                <.button id="debug-note-add" small type="submit">{gettext("Add note")}</.button>
              </form>
            </:tools>
            <:empty>
              <b>{gettext("Nothing yet")}</b>
              <p>{gettext("Lift a piece, or press the clock.")}</p>
            </:empty>
          </DebugComponents.feed>

          <DebugComponents.boards row={@picked || @now} />
        </div>
      </div>
    </Layouts.app>
    """
  end

  defp wired?(%{driver: driver}), do: driver in ["dgt_serial", "dgt_bus"]

  defp about(board) do
    [
      Words.driver(board.driver),
      board.port,
      board.firmware && gettext("firmware %{f}", f: board.firmware)
    ]
    |> Enum.filter(&(&1 not in [nil, ""]))
    |> Enum.join(", ")
  end

  defp note(%{driver: "remote"}) do
    gettext(
      "This board is on a bridge. Its bytes are in the recording on the bridge's own computer; here is what the bridge made of them."
    )
  end

  defp note(%{linked?: false}),
    do: gettext("There is no game on this board: Alnasl reads it, and does nothing with it.")

  defp note(_board), do: nil
end
