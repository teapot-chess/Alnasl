defmodule Alnasl.DebugReplay do
  @moduledoc """
  A recording as the rows of the Debug page (`Alnasl.DebugRows`): what the
  board said that day, and what Alnasl makes of it now.

  Now, not then. The moves are worked out again by the tracker of this
  version, from the starting position the recording names, as the dry run on
  the Recordings page does (`Alnasl.Recorder.dry_run/3`). A recording that
  begins in the middle of a game begins in the middle of nothing here.

  A file is up to 8 MB. It is gone through line by line, and only the rows of
  the page asked for are kept: another page is another trip through the file,
  which takes a second or so and no memory. Several files that follow each
  other are read as one (`Alnasl.Recorder.current/1`).
  """

  alias Alnasl.{DebugRows, Position, Session, Settings}

  @per_page 200
  # As in the dry run: long enough for a last move to settle.
  @tail_ms 5_500

  def per_page, do: @per_page

  @doc """
  `{:ok, %{rows, page, pages, total, stats, driver}}` or `{:error, :empty}`.
  Options: `:page` (1 up; one past the end is the last), `:questions?`, and
  `:tracker` for other settings than the installation's.
  """
  # sobelow_skip ["Traversal.FileModule"]
  def read(paths, opts \\ []) do
    page = max(opts[:page] || 1, 1)

    state = %{
      rows: nil,
      questions?: opts[:questions?] == true,
      tracker: opts[:tracker] || Settings.tracker_opts(),
      from: (page - 1) * @per_page + 1,
      to: page * @per_page,
      kept: %{},
      session: nil,
      game: nil,
      flipped: false,
      driver: nil,
      t0: nil,
      t: nil
    }

    state =
      paths
      |> List.wrap()
      |> Enum.reduce(state, fn path, state ->
        path |> File.stream!() |> Enum.reduce(state, &line/2)
      end)
      |> tail()

    cond do
      state.t0 == nil ->
        {:error, :empty}

      state.kept == %{} and page > 1 and state.rows.next_id > 1 ->
        read(paths, Keyword.put(opts, :page, pages(state.rows.next_id - 1)))

      true ->
        total = state.rows.next_id - 1

        {:ok,
         %{
           rows: state.kept |> Map.values() |> Enum.sort_by(& &1.id),
           page: page,
           pages: pages(total),
           total: total,
           stats: state.rows.stats,
           driver: state.driver
         }}
    end
  rescue
    File.Error -> {:error, :empty}
  end

  defp pages(total), do: max(div(total + @per_page - 1, @per_page), 1)

  defp line(text, state) do
    case Jason.decode(text) do
      {:ok, %{"t" => t, "k" => kind} = fields} when is_integer(t) ->
        state = state |> begin(t, fields) |> tick(t)
        read_line(%{state | t: t}, t, kind, fields)

      _not_ours ->
        state
    end
  end

  # The first line says what kind of board it was; without one it is guessed
  # to be a board on its own port, and the bytes say the rest.
  defp begin(%{rows: nil} = state, t, fields) do
    driver = fields["driver"]

    rows =
      DebugRows.new(
        driver: driver,
        address: address(fields["address"]),
        questions?: state.questions?
      )

    %{state | rows: rows, driver: driver, t0: t}
  end

  defp begin(state, _t, _fields), do: state

  defp address(address) when is_integer(address), do: address

  defp address(address) when is_binary(address) do
    case Integer.parse(address) do
      {n, ""} -> n
      _other -> nil
    end
  end

  defp address(_none), do: nil

  # Another game, or none: a new session. The same game with the board
  # turned round is the same game.
  defp read_line(state, t, "cfg", fields) do
    state = %{state | flipped: fields["flipped"] == true}
    game = {fields["game_id"], fields["round"], fields["board"], fields["game"]}

    if state.session != nil and state.game == game do
      state
    else
      fen = fields["start_fen"]
      opts = if fen, do: Keyword.put(state.tracker, :start_fen, fen), else: state.tracker
      state = %{state | session: Session.new(opts), game: game}
      about = %{round: fields["round"], board: fields["board"], game: fields["game"]}
      feed(state, t, {:game, about, certain(state.session)})
    end
  end

  defp read_line(state, t, kind, fields) do
    case event(kind, fields) do
      nil -> state
      event -> state |> feed(t, {:heard, state.flipped, event}) |> play(t, event)
    end
  end

  defp event("pos", %{"b" => text}) do
    case Position.from_text(text) do
      {:ok, board} -> {:position, board}
      :error -> nil
    end
  end

  defp event("clk", %{"r" => "off"}), do: {:info, %{clock: false}}

  defp event("clk", %{"w" => white, "b" => black} = line) do
    reading = %{white_ms: white, black_ms: black, running: side(line["r"]) || :none}

    case side(line["l"]) do
      nil -> {:clock, reading}
      armed -> {:clock, Map.put(reading, :armed, armed)}
    end
  end

  defp event(way, %{"h" => hex}) when way in ["rx", "tx"] do
    case Base.decode16(hex, case: :mixed) do
      {:ok, bytes} -> {:raw, if(way == "rx", do: :rx, else: :tx), bytes}
      :error -> nil
    end
  end

  defp event("st", %{"v" => "connected"}), do: :connected
  defp event("st", %{"v" => "disconnected"}), do: :disconnected
  defp event("note", %{"text" => text}), do: {:note, text}
  defp event(_kind, _fields), do: nil

  defp side("white"), do: :white
  defp side("black"), do: :black
  defp side(_none), do: nil

  # A recording without a word about a game still gets one, from the start.
  defp play(%{session: nil} = state, t, {:position, _} = event),
    do: play(%{state | session: Session.new(state.tracker)}, t, event)

  defp play(%{session: nil} = state, _t, _event), do: state

  defp play(state, t, {:position, board}) do
    board = if state.flipped, do: Position.rotate(board), else: board
    handle(state, t, {:position, board})
  end

  defp play(state, t, event)
       when elem(event, 0) in [:clock, :info] or event in [:connected, :disconnected],
       do: handle(state, t, event)

  defp play(state, _t, _event), do: state

  defp handle(state, t, event) do
    {session, events} = Session.handle(state.session, t - state.t0, event)
    state = %{state | session: session}
    if events == [], do: state, else: feed(state, t, {:made, events, certain(session)})
  end

  # The tracker's own deadlines on the way to `t`.
  defp tick(%{session: nil} = state, _t), do: state

  defp tick(state, t) do
    case Session.deadline(state.session) do
      due when is_integer(due) and due < t - state.t0 ->
        state |> handle(due + state.t0, :tick) |> tick(t)

      _none ->
        state
    end
  end

  defp tail(%{t: nil} = state), do: state
  defp tail(state), do: tick(state, state.t + @tail_ms)

  defp certain(session), do: Position.to_text(session.tracker.pos.board)

  defp feed(state, t, item) do
    {rows, changed} = DebugRows.feed(state.rows, t, item)

    kept =
      for row <- changed, row.id in state.from..state.to//1, reduce: state.kept do
        kept -> Map.put(kept, row.id, row)
      end

    %{state | rows: rows, kept: kept}
  end
end
