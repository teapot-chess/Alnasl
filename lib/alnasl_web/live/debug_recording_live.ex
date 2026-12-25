defmodule AlnaslWeb.DebugRecordingLive do
  @moduledoc """
  The Debug page over a recording: the same two columns, to go through a line
  at a time, forward and back. What Alnasl makes of it is worked out again,
  by this version (`Alnasl.DebugReplay`); nothing is saved or sent.

  `current` in the address is the recording the board is in the middle of
  (`Alnasl.Recorder.current/1`), as far as it had come when the page opened.
  """

  use AlnaslWeb, :live_view

  alias Alnasl.{BoardLog, Boards, DebugReplay, DebugRows, Placements, Recorder}
  alias AlnaslWeb.Components.Pager
  alias AlnaslWeb.{DebugComponents, Words}

  @impl true
  def mount(%{"board" => board, "name" => name}, _session, socket) do
    socket =
      assign(socket,
        page_title: gettext("Debug"),
        on?: BoardLog.enabled?(),
        name: name,
        file: name,
        began: nil,
        board_id: nil,
        board_name: "",
        paths: [],
        cats: DebugComponents.default_cats(),
        raw?: false,
        reading?: true,
        failed?: false,
        all: [],
        rows: [],
        picked: nil,
        page: 1,
        pages: 1,
        total: 0,
        driver: nil,
        stats: DebugRows.new().stats
      )

    with true <- socket.assigns.on?,
         {id, ""} <- Integer.parse(board),
         true <- allowed?(socket.assigns, id),
         [_ | _] = files <- files(id, name) do
      row = Boards.get(id)
      board_name = if row, do: row.name, else: gettext("removed board %{id}", id: id)

      {:ok,
       socket
       |> assign(board_id: id, board_name: board_name, paths: Enum.map(files, & &1.path))
       |> assign(name: if(name == "current", do: hd(files).name, else: name))
       |> read(1, :first)}
    else
      false when not socket.assigns.on? ->
        {:ok, assign(socket, reading?: false)}

      _none ->
        {:ok,
         socket
         |> put_flash(:error, gettext("That recording is not there."))
         |> push_navigate(to: ~p"/recordings")}
    end
  end

  # As in the list of recordings: arbiters where the board is, and for a
  # board since removed, the owner of the hall it was in.
  defp allowed?(%{current_scope: scope}, id) do
    case Boards.get(id) do
      nil -> Recorder.removed_visible?(scope, id)
      board -> Placements.can?(scope, :arbiter, board)
    end
  end

  defp files(id, "current"), do: Recorder.current(id)

  defp files(id, name) do
    Recorder.flush()
    id |> Recorder.find(name) |> List.wrap()
  end

  # Beside the page: a big file on a small box takes its time.
  defp read(socket, page, pick) do
    if connected?(socket) do
      paths = socket.assigns.paths
      opts = [page: page, questions?: :questions in socket.assigns.cats]

      socket
      |> assign(reading?: true)
      |> start_async(:read, fn -> {pick, DebugReplay.read(paths, opts)} end)
    else
      socket
    end
  end

  @impl true
  def handle_async(:read, {:ok, {pick, {:ok, read}}}, socket) do
    socket =
      socket
      |> assign(reading?: false, failed?: false, all: read.rows, driver: read.driver)
      |> assign(Map.take(read, [:page, :pages, :total, :stats]))
      |> assign(:began, socket.assigns.began || began(read.rows))
      |> show()

    rows = socket.assigns.rows

    {:noreply,
     assign(socket, picked: if(pick == :last, do: List.last(rows), else: List.first(rows)))}
  end

  def handle_async(:read, _failed, socket),
    do: {:noreply, assign(socket, reading?: false, failed?: true, all: [], rows: [], picked: nil)}

  defp show(socket) do
    %{all: all, cats: cats} = socket.assigns
    assign(socket, rows: Enum.filter(all, &DebugComponents.shown?(&1, cats)))
  end

  @impl true
  def handle_event("cat", %{"cat" => cat}, socket) do
    cats = DebugComponents.switch(socket.assigns.cats, cat)
    socket = assign(socket, cats: cats)

    # The questions are only made into rows when somebody wants them.
    if cat == "questions",
      do: {:noreply, read(socket, 1, :first)},
      else: {:noreply, show(socket)}
  end

  def handle_event("raw", _params, socket),
    do: {:noreply, assign(socket, raw?: not socket.assigns.raw?)}

  def handle_event("pick", %{"id" => id}, socket) do
    row = Enum.find(socket.assigns.rows, &(to_string(&1.id) == id))
    {:noreply, assign(socket, picked: row || socket.assigns.picked)}
  end

  # Over the edge of a page is onto the next one.
  def handle_event("step", _params, %{assigns: %{reading?: true}} = socket),
    do: {:noreply, socket}

  def handle_event("step", %{"dir" => dir}, socket) do
    %{rows: rows, picked: picked, page: page, pages: pages} = socket.assigns
    next = DebugComponents.step(rows, picked, dir)

    cond do
      next != picked -> {:noreply, assign(socket, picked: next)}
      dir == "back" and page > 1 -> {:noreply, read(socket, page - 1, :last)}
      dir != "back" and page < pages -> {:noreply, read(socket, page + 1, :first)}
      true -> {:noreply, socket}
    end
  end

  def handle_event("page", %{"to" => to}, socket),
    do: {:noreply, read(socket, Pager.page(to), :first)}

  def handle_event("switch", _params, socket) do
    Alnasl.Settings.put("board_debug_log", true)
    {:noreply, socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_info({:setting, "board_debug_log"}, socket) do
    if BoardLog.enabled?() != socket.assigns.on?,
      do: {:noreply, push_navigate(socket, to: socket.assigns.current_path)},
      else: {:noreply, socket}
  end

  def handle_info(_other, socket), do: {:noreply, socket}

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
      <DebugComponents.off :if={not @on?} may={@may_arbiter} />

      <div :if={@on? and @board_id} class="debug-page">
        <div class="feed-top">
          <b id="debug-recording">{@board_name}</b>
          <span class="note">{@began} <span class="mono">{@name}</span></span>
          <div class="feed-do">
            <.button id="debug-live" small navigate={~p"/debug/#{@board_id}"}>
              {gettext("Back to now")}
            </.button>
            <.button
              id="debug-save"
              small
              href={~p"/files/capture/#{@board_id}/#{@file}"}
              download
            >
              {gettext("Save recording")}
            </.button>
            <.button id="debug-recordings" small navigate={~p"/recordings"}>
              {gettext("Recordings")}
            </.button>
          </div>
        </div>

        <p class="note">
          {gettext(
            "Gone through again by this version, from the first move. Nothing is saved or sent."
          )}
        </p>

        <div class="feed-wrap">
          <DebugComponents.feed
            rows={@rows}
            cats={@cats}
            raw?={@raw? and @stats.bytes > 0}
            bytes?={@stats.bytes > 0}
            picked={@picked}
            stats={@stats}
          >
            <:tools>
              <div class="feed-step">
                <.button id="debug-back" small phx-click="step" phx-value-dir="back">
                  {gettext("Back")}
                </.button>
                <.button id="debug-on" small phx-click="step" phx-value-dir="on">
                  {gettext("Next")}
                </.button>
                <span :if={@reading?} id="debug-reading" class="note">{gettext("Reading...")}</span>
              </div>
            </:tools>
            <:empty>
              <b :if={@reading?}>{gettext("Reading...")}</b>
              <b :if={@failed?}>{gettext("That recording is empty or could not be read.")}</b>
              <b :if={not @reading? and not @failed?}>{gettext("Nothing of that kind on this page")}</b>
            </:empty>
          </DebugComponents.feed>

          <DebugComponents.boards row={@picked || %{board: nil, certain: nil}} />
        </div>

        <Pager.pager id="debug-pager" page={@page} pages={@pages} total={@total} />
      </div>
    </Layouts.app>
    """
  end

  defp began([%{t: t} | _]), do: t |> DateTime.from_unix!(:millisecond) |> Words.datetime()
  defp began(_none), do: nil
end
