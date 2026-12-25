defmodule AlnaslWeb.PgnLive do
  @moduledoc """
  PGN in and out.

  In: a file (or pasted text) is read and every game replayed with the move
  checker - a game with an illegal move is listed as such and can do nothing.
  A good game can then

  - be **played on a simulator board**, for a demonstration or a test of the
    whole chain without hardware;
  - be **attached** to a board of the round: a game that was played but not
    captured. It replaces what the box and the server hold for that board, so
    it asks first;
  - be **compared** with the game captured on a board: the first move where
    a scoresheet and the board disagree.

  Out: any game or a whole round as a PGN file, with the clock times.
  """

  use AlnaslWeb, :live_view

  alias Alnasl.{Boards, Games, Pgn, PgnMatch, Tournaments}
  alias AlnaslWeb.Scope

  # Boards speak several times a second between them; the list of stored games
  # is read again twice a second at most.
  @refresh_ms 500

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Boards.subscribe()

    # One tournament at a time: the first one shown, until another is picked.
    first = hd(Alnasl.Halls.active(socket.assigns.current_scope) ++ [Tournaments.default()])

    {:ok,
     socket
     |> assign(
       page_title: "PGN",
       server?: Alnasl.Accounts.server?(),
       games: [],
       problems: [],
       tid: first.id,
       round: first.round,
       confirm: nil,
       verdicts: %{},
       matches: %{},
       done: %{},
       by: :names,
       confirm_all: nil,
       paired?: false,
       refresh_due?: false
     )
     |> assign(paste_form: to_form(%{"text" => ""}, as: :paste), targets: %{})
     |> allow_upload(:pgn, accept: :any, max_entries: 4, max_file_size: 5_000_000)
     |> load()}
  end

  defp load(socket) do
    %{tid: tid, round: round} = socket.assigns
    shown = Alnasl.Halls.active(socket.assigns.current_scope)

    assign(socket,
      stored: Games.list(tid, round),
      rounds: Enum.uniq(Tournaments.rounds(tid) ++ Games.rounds(tid) ++ [round]) |> Enum.sort(),
      numbers: tid |> Tournaments.boards(round) |> Enum.map(& &1.board),
      paired?: Tournaments.rounds(tid) != [],
      shown: shown,
      names:
        Map.new(shown, &{&1.id, Tournaments.title(&1) || gettext("The hall's own tournament")})
    )
  end

  defp read(socket, text) do
    {games, problems} = Pgn.load(text)

    indexed =
      Enum.with_index(socket.assigns.games |> Enum.map(&elem(&1, 0)) |> Kernel.++(games), 1)
      |> Enum.map(fn {g, i} -> {g, i} end)

    socket
    |> assign(games: indexed, problems: socket.assigns.problems ++ problems, confirm: nil)
    |> rematch()
  end

  # Every game held is looked up among the pairings. The page moves to the
  # round most of them belong to, and the boards they surely have are chosen
  # for them: what is left to do is to look and say yes.
  defp rematch(socket) do
    %{tid: tid, round: round, games: games, by: by} = socket.assigns
    matches = PgnMatch.match(tid, games, round, by)

    case PgnMatch.dominant_round(matches) do
      found when is_integer(found) and found != round ->
        # Another round: what was chosen for the old one means nothing here.
        socket
        |> assign(matches: matches, round: found, confirm: nil, targets: %{}, auto: %{})
        |> load()
        |> chosen()

      _same ->
        chosen(assign(socket, matches: matches))
    end
  end

  # The boards of the round on the page that the matches settle, under what
  # the arbiter has chosen by hand.
  #
  # `auto` is what was filled in the last time. A board still holding it is
  # not the arbiter's choice, so it moves with the matches: a game that has
  # become a duplicate, or belongs to another round, does not keep its board.
  defp chosen(socket) do
    %{matches: matches, round: round, targets: targets} = socket.assigns
    before = socket.assigns[:auto] || %{}
    auto = auto_targets(matches, round)
    by_hand = for {i, board} <- targets, Map.get(before, i) != board, into: %{}, do: {i, board}
    assign(socket, auto: auto, targets: Map.merge(auto, by_hand))
  end

  defp auto_targets(matches, round),
    do:
      for({i, %{sure?: true, round: ^round, board: board}} <- matches, into: %{}, do: {i, board})

  # What `attach_all` would do: `[{index, game, round, board}]` for every game
  # not yet attached that has a board - chosen by hand, or surely found.
  defp placements(assigns) do
    for {game, i} <- assigns.games,
        not is_map_key(assigns.done, i),
        {round, board} <- [place(assigns, i)],
        do: {i, game, round, board}
  end

  defp place(assigns, i) do
    case {assigns.targets[i], assigns.matches[i]} do
      {board, _match} when is_integer(board) -> {assigns.round, board}
      {_none, %{sure?: true, round: round, board: board}} -> {round, board}
      _unplaced -> nil
    end
  end

  # --- events ------------------------------------------------------------------

  @impl true
  def handle_event("validate", _params, socket), do: {:noreply, socket}

  # sobelow_skip ["Traversal.FileModule"]
  def handle_event("upload", _params, socket) do
    texts =
      consume_uploaded_entries(socket, :pgn, fn %{path: path}, _entry ->
        {:ok, path |> File.read!() |> Pgn.text()}
      end)

    case texts do
      [] ->
        {:noreply, put_flash(socket, :error, gettext("Choose a PGN file first."))}

      texts ->
        socket = Enum.reduce(texts, socket, &read(&2, &1))

        {:noreply,
         put_flash(socket, :info, gettext("%{n} game(s) read.", n: length(socket.assigns.games)))}
    end
  end

  def handle_event("paste", %{"paste" => %{"text" => text}}, socket) do
    before = length(socket.assigns.games)
    problems = length(socket.assigns.problems)
    socket = read(socket, text)

    if length(socket.assigns.games) == before and length(socket.assigns.problems) == problems do
      {:noreply, put_flash(socket, :error, gettext("No game was found in that text."))}
    else
      {:noreply,
       socket
       |> assign(paste_form: to_form(%{"text" => ""}, as: :paste))
       |> put_flash(
         :info,
         gettext("%{n} game(s) read.", n: length(socket.assigns.games) - before)
       )}
    end
  end

  def handle_event("clear", _params, socket),
    do:
      {:noreply,
       assign(socket,
         games: [],
         problems: [],
         confirm: nil,
         confirm_all: nil,
         verdicts: %{},
         matches: %{},
         targets: %{},
         auto: %{},
         done: %{}
       )}

  def handle_event("pick_tournament", %{"tournament_id" => value}, socket) do
    with {tid, ""} <- Integer.parse(value), %{} = tournament <- Tournaments.get(tid) do
      {:noreply,
       socket
       |> assign(
         tid: tournament.id,
         round: tournament.round,
         confirm: nil,
         confirm_all: nil,
         targets: %{},
         auto: %{},
         matches: %{},
         done: %{}
       )
       |> load()
       |> rematch()}
    else
      _none -> {:noreply, socket}
    end
  end

  def handle_event("round", %{"round" => round}, socket) do
    round = int(round, socket.assigns.round)

    {:noreply,
     socket
     |> assign(
       round: round,
       confirm: nil,
       confirm_all: nil,
       targets: auto_targets(socket.assigns.matches, round),
       auto: auto_targets(socket.assigns.matches, round)
     )
     |> load()}
  end

  def handle_event("target", %{"index" => index, "board_no" => board_no}, socket) do
    {:noreply,
     assign(socket,
       targets: Map.put(socket.assigns.targets, int(index, 0), int(board_no, nil)),
       confirm: nil,
       # Asked about the boards as they were chosen before.
       confirm_all: nil
     )}
  end

  # Simulator boards are a box's; the server has none to offer.
  def handle_event(event, _params, %{assigns: %{server?: true}} = socket)
      when event in ~w(simulate simulate_all),
      do: {:noreply, socket}

  def handle_event("simulate", %{"index" => index}, socket) do
    with {game, i} <- find(socket, index) do
      number = socket.assigns.targets[i]

      [board] =
        Boards.add_simulators(1, socket.assigns.round,
          tournament_id: socket.assigns.tid,
          games: [game],
          first: number || next_free(socket),
          faults: %{"lift" => 0.08, "slide" => 0.1}
        )

      {:noreply,
       socket
       |> put_flash(
         :info,
         gettext("\"%{name}\" is playing that game on board %{n}.",
           name: board.name,
           n: board.board_no
         )
       )
       |> load()}
    else
      _missing -> {:noreply, socket}
    end
  end

  def handle_event("simulate_all", _params, socket) do
    games = Enum.map(socket.assigns.games, &elem(&1, 0))

    if games == [] do
      {:noreply, socket}
    else
      boards =
        Boards.add_simulators(length(games), socket.assigns.round,
          tournament_id: socket.assigns.tid,
          games: games,
          first: next_free(socket),
          faults: %{"lift" => 0.08, "slide" => 0.1}
        )

      {:noreply,
       socket
       |> put_flash(
         :info,
         gettext("%{n} simulator board(s) are playing these games.", n: length(boards))
       )
       |> load()}
    end
  end

  def handle_event("ask_attach", %{"index" => index}, socket) do
    with {_game, i} <- find(socket, index),
         number when is_integer(number) <- socket.assigns.targets[i] do
      {:noreply,
       assign(socket,
         confirm: {i, number, Games.current(socket.assigns.tid, socket.assigns.round, number)}
       )}
    else
      _none ->
        {:noreply,
         put_flash(socket, :error, gettext("Choose the board this game belongs to first."))}
    end
  end

  def handle_event("cancel_attach", _params, socket), do: {:noreply, assign(socket, confirm: nil)}

  def handle_event("attach", _params, %{assigns: %{confirm: {i, number, _existing}}} = socket) do
    {game, _} = Enum.find(socket.assigns.games, fn {_g, index} -> index == i end)
    {:ok, stored} = Boards.attach_pgn(socket.assigns.tid, socket.assigns.round, number, game)

    {:noreply,
     socket
     |> assign(
       confirm: nil,
       done: Map.put(socket.assigns.done, i, {socket.assigns.round, number})
     )
     |> put_flash(
       :info,
       gettext(
         "The game is now board %{n} of round %{r}, and is on its way to the results site.",
         n: number,
         r: socket.assigns.round
       ) <> kept_result(List.wrap(if other_result?(game, stored), do: number))
     )
     |> load()}
  end

  def handle_event("attach", _params, socket), do: {:noreply, socket}

  # Every game that has a board, in one go - after saying how many boards
  # already hold a game that this replaces.
  def handle_event("ask_attach_all", _params, socket) do
    case placements(socket.assigns) do
      [] ->
        {:noreply, put_flash(socket, :error, gettext("No game has a board yet."))}

      placed ->
        asked =
          for {i, _game, round, board} <- placed,
              do: {i, round, board, Games.current(socket.assigns.tid, round, board)}

        {:noreply, assign(socket, confirm: nil, confirm_all: asked)}
    end
  end

  # Who plays, or what the game's own Round and Board tags say.
  def handle_event("match_by", %{"by" => by}, socket) when by in ~w(names tag) do
    {:noreply,
     socket
     |> assign(
       by: String.to_existing_atom(by),
       targets: %{},
       auto: %{},
       confirm_all: nil,
       confirm: nil
     )
     |> rematch()}
  end

  def handle_event("cancel_attach_all", _params, socket),
    do: {:noreply, assign(socket, confirm_all: nil)}

  def handle_event("attach_all", _params, %{assigns: %{confirm_all: [_ | _] = asked}} = socket) do
    {done, kept} =
      Enum.reduce(asked, {socket.assigns.done, []}, fn {i, round, board, _existing},
                                                       {done, kept} ->
        case Enum.find(socket.assigns.games, fn {_game, n} -> n == i end) do
          {game, _i} ->
            {:ok, stored} = Boards.attach_pgn(socket.assigns.tid, round, board, game)
            kept = if other_result?(game, stored), do: [board | kept], else: kept
            {Map.put(done, i, {round, board}), kept}

          nil ->
            {done, kept}
        end
      end)

    {:noreply,
     socket
     |> assign(confirm_all: nil, done: done)
     |> put_flash(
       :info,
       gettext(
         "%{n} game(s) are now boards of their rounds, and on their way to the results site.",
         n: map_size(done) - map_size(socket.assigns.done)
       ) <> kept_result(Enum.sort(kept))
     )
     |> load()}
  end

  def handle_event("attach_all", _params, socket), do: {:noreply, socket}

  def handle_event("compare", %{"index" => index}, socket) do
    with {game, i} <- find(socket, index),
         {:board, number} when is_integer(number) <- {:board, socket.assigns.targets[i]},
         {:game, %{} = stored} <-
           {:game, Games.current(socket.assigns.tid, socket.assigns.round, number)} do
      verdict =
        {number, Pgn.first_difference(Games.sans(stored), game.moves), length(Games.sans(stored)),
         length(game.moves)}

      {:noreply, assign(socket, verdicts: Map.put(socket.assigns.verdicts, i, verdict))}
    else
      {:game, nil} ->
        {:noreply, put_flash(socket, :error, gettext("Alnasl has no game for that board yet."))}

      _none ->
        {:noreply, put_flash(socket, :error, gettext("Choose the board to compare with first."))}
    end
  end

  defp find(socket, index) do
    i = int(index, 0)
    Enum.find(socket.assigns.games, fn {_game, n} -> n == i end)
  end

  defp next_free(socket), do: next_free_no(socket.assigns)

  defp next_free_no(assigns) do
    used =
      (Boards.list()
       |> Enum.filter(&(&1.tournament_id == assigns.tid))
       |> Enum.map(& &1.board_no)) ++ Enum.map(assigns.stored, & &1.board_no)

    (used |> Enum.reject(&is_nil/1) |> Enum.max(fn -> 0 end)) + 1
  end

  @doc """
  The board numbers of `assigns.tid` an event would touch, for
  `AlnaslWeb.Permit`: the hall a board is played in decides, as on Live.
  `attach` the number it asked about, `ask_attach` and `simulate` the
  game's chosen board (a simulator without one takes the next free number),
  `simulate_all` the run of numbers it is about to take.
  """
  def board_numbers("attach", _params, %{confirm: {_i, number, _existing}}), do: [number]

  def board_numbers("ask_attach_all", _params, assigns),
    do: assigns |> placements() |> Enum.map(&elem(&1, 3))

  def board_numbers("attach_all", _params, %{confirm_all: [_ | _] = asked}),
    do: Enum.map(asked, &elem(&1, 2))

  def board_numbers("ask_attach", %{"index" => index}, assigns) do
    case assigns.targets[int(index, 0)] do
      number when is_integer(number) -> [number]
      _none -> []
    end
  end

  def board_numbers("simulate", %{"index" => index}, assigns),
    do: [assigns.targets[int(index, 0)] || next_free_no(assigns)]

  def board_numbers("simulate_all", _params, %{games: [_ | _] = games} = assigns) do
    first = next_free_no(assigns)
    Enum.to_list(first..(first + length(games) - 1))
  end

  def board_numbers(_event, _params, _assigns), do: []

  # The PGN names another result than the pairing program made final.
  defp other_result?(game, stored),
    do:
      stored.official != nil and game.result in ["1-0", "0-1", "1/2-1/2"] and
        game.result != stored.result

  defp kept_result([]), do: ""

  defp kept_result(boards) do
    " " <>
      gettext(
        "The PGN has another result for board %{boards}; the result entered in OpenPairings stays.",
        boards: Enum.join(boards, ", ")
      )
  end

  defp int(text, default) do
    case Integer.parse(to_string(text)) do
      {n, ""} when n > 0 -> n
      _bad -> default
    end
  end

  # A board that plays takes its row under "Take games out" along. Without
  # this a game just put on a simulator board stood at 0 moves for good.
  @impl true
  def handle_info({:board, _id}, %{assigns: %{refresh_due?: false}} = socket) do
    Process.send_after(self(), :refresh, @refresh_ms)
    {:noreply, assign(socket, refresh_due?: true)}
  end

  def handle_info(:refresh, socket),
    do: {:noreply, socket |> assign(refresh_due?: false) |> load()}

  def handle_info(_other, socket), do: {:noreply, socket}

  # --- page --------------------------------------------------------------------

  defp upload_error(:too_large), do: gettext("That file is too large (5 MB at most).")
  defp upload_error(:not_accepted), do: gettext("That is not a .pgn file.")
  defp upload_error(:too_many_files), do: gettext("Four files at a time.")
  defp upload_error(_other), do: gettext("That file could not be read.")

  @impl true
  def render(assigns) do
    assigns = assign(assigns, ready: placements(assigns))

    ~H"""
    <Layouts.app
      flash={@flash}
      nav={:pgn}
      help={:pgn}
      link={@link}
      hall={@hall}
      update={@update}
      box={@box}
      locale={@locale}
      scope={@current_scope}
      path={@current_path}
      title="PGN"
    >
      <:actions>
        <form
          :if={length(@shown) > 1}
          id="pgn-tournament-form"
          phx-change="pick_tournament"
          class="row"
        >
          <label for="pgn-tournament" class="note">{gettext("Tournament")}</label>
          <select id="pgn-tournament" name="tournament_id" class="input fit">
            <option :for={t <- @shown} value={t.id} selected={t.id == @tid}>{@names[t.id]}</option>
          </select>
        </form>

        <form id="pgn-round-form" phx-change="round" class="row">
          <label for="pgn-round" class="note">{gettext("Round")}</label>
          <select id="pgn-round" name="round" class="input fit">
            <option :for={n <- @rounds} value={n} selected={n == @round}>{n}</option>
          </select>
        </form>
      </:actions>

      <div class="cols">
        <.panel id="pgn-in" title={gettext("Bring in games")}>
          <form id="upload-form" phx-change="validate" phx-submit="upload" class="stack">
            <div class="field">
              <label for={@uploads.pgn.ref}>{gettext("PGN file(s)")}</label>
              <.live_file_input upload={@uploads.pgn} class="input" />
              <span class="hint">{gettext("One file may hold many games.")}</span>
            </div>

            <p :for={entry <- @uploads.pgn.entries} class="note">
              {entry.client_name}
              <span
                :for={err <- upload_errors(@uploads.pgn, entry)}
                class="error bad-text"
              >{upload_error(err)}</span>
            </p>

            <p :for={err <- upload_errors(@uploads.pgn)} class="error bad-text">
              {upload_error(err)}
            </p>

            <div class="row">
              <.button id="upload-submit" variant="primary" type="submit">{gettext("Read the file")}</.button>
            </div>
          </form>

          <.form
            for={@paste_form}
            id="paste-form"
            phx-submit="paste"
            class="stack mt-6"
          >
            <.input
              field={@paste_form[:text]}
              id="paste-text"
              type="textarea"
              label={gettext("...or paste or type the moves")}
              placeholder="1. e4 e5 2. Nf3 Nc6 3. Bb5 a6"
              rows="5"
              spellcheck="false"
            />
            <div class="row">
              <.button id="paste-submit" type="submit">{gettext("Read this text")}</.button>
            </div>
          </.form>
        </.panel>

        <.panel id="pgn-out" title={gettext("Take games out (round %{n})", n: @round)} flush>
          <:actions>
            <.button
              :if={@stored != []}
              id="export-round"
              small
              href={Scope.round_file(@tid, @round)}
              download
            >{gettext("Whole round as PGN")}</.button>
            <.button
              :if={@stored != []}
              id="export-tournament"
              small
              href={Scope.tournament_file(@tid)}
              download
            >{gettext("All games as PGN")}</.button>
          </:actions>

          <div :if={@stored == []} id="stored-empty" class="empty">
            <b>{gettext("Alnasl has no games for this round yet")}</b>
            <p>
              {gettext(
                "A game appears here once a board plays it, or when you attach one from a PGN below. Another round? Pick it above."
              )}
            </p>
          </div>

          <table :if={@stored != []} id="stored-games" class="cards">
            <thead>
              <tr>
                <th>{gettext("Board")}</th>

                <th>{gettext("Players")}</th>

                <th class="num">{gettext("Moves")}</th>

                <th>{gettext("Result")}</th>

                <th><span class="sr-only">{gettext("Actions")}</span></th>
              </tr>
            </thead>

            <tbody>
              <tr :for={game <- @stored} id={"stored-#{game.board_no}"}>
                <td class="lead" data-label={gettext("Board")}>
                  <.link navigate={Scope.game_path(@tid, @round, game.board_no)}>{game.board_no}</.link>
                </td>

                <td data-label={gettext("Players")}>{game.white || "?"} - {game.black || "?"}</td>

                <td class="num" data-label={gettext("Moves")}>
                  {div(length(Games.sans(game)) + 1, 2)}
                </td>

                <td data-label={gettext("Result")}>
                  {game.result || "*"}
                  <span :if={game.source == "pgn"} class="flag plain">{gettext("from PGN")}</span>
                </td>

                <td class="act">
                  <.button
                    id={"export-#{game.board_no}"}
                    small
                    href={Scope.game_file(@tid, @round, game.board_no)}
                    download
                  >PGN</.button>
                </td>
              </tr>
            </tbody>
          </table>
        </.panel>
      </div>

      <div :if={@problems != []} id="pgn-problems" class="alarm warn" role="status">
        <.icon name="warning" />
        <div>
          <b>{gettext("%{n} game(s) could not be used", n: length(@problems))}</b>
          <ul class="callout-list">
            <li :for={{index, white, black, message} <- @problems}>
              {gettext("Game %{i} (%{white} - %{black}): %{message}",
                i: index,
                white: white || "?",
                black: black || "?",
                message: message
              )}
            </li>
          </ul>
        </div>
      </div>

      <div
        :if={@confirm_all}
        id="attach-all-confirm"
        class="alarm warn"
        role="alertdialog"
        aria-labelledby="attach-all-title"
      >
        <.icon name="warning" />
        <div>
          <% replaced =
            Enum.count(@confirm_all, fn {_i, _r, _b, existing} ->
              existing && existing.plies != "[]"
            end) %>
          <b id="attach-all-title">{gettext("Attach %{n} games to their boards?",
            n: length(@confirm_all)
          )}</b>
          <p :if={replaced > 0}>
            {gettext(
              "%{n} of those boards already hold a game with moves. It will be replaced, here and on the results site.",
              n: replaced
            )}
          </p>

          <p :if={replaced == 0}>
            {gettext("They will be sent to the results site as those boards' games.")}
          </p>

          <div class="row mt-3">
            <.button :if={@may_arbiter} id="attach-all-yes" variant="primary" phx-click="attach_all">{gettext(
              "Yes, attach them"
            )}</.button>
            <.button id="attach-all-no" phx-click="cancel_attach_all">{gettext("No")}</.button>
          </div>
        </div>
      </div>

      <div
        :if={@confirm}
        id="attach-confirm"
        class="alarm warn"
        role="alertdialog"
        aria-labelledby="attach-title"
      >
        <.icon name="warning" />
        <div>
          <% {_i, number, existing} = @confirm %>
          <b id="attach-title">{gettext("Attach this game as board %{n} of round %{r}?",
            n: number,
            r: @round
          )}</b>
          <p :if={existing && existing.plies != "[]"}>
            {gettext(
              "Alnasl already has a game of %{n} move(s) for that board. It will be replaced, here and on the results site.",
              n: div(length(Games.sans(existing)) + 1, 2)
            )}
          </p>

          <p :if={!existing || existing.plies == "[]"}>
            {gettext("It will be sent to the results site as that board's game.")}
          </p>

          <div class="row mt-3">
            <.button :if={@may_arbiter} id="attach-yes" variant="primary" phx-click="attach">{gettext(
              "Yes, attach it"
            )}</.button>
            <.button id="attach-no" phx-click="cancel_attach">{gettext("No")}</.button>
          </div>
        </div>
      </div>

      <.panel
        :if={@games != []}
        id="read-games"
        title={gettext("Games read (%{n})", n: length(@games))}
        flush
      >
        <:actions>
          <.button
            :if={@may_arbiter and not @server?}
            id="simulate-all"
            small
            phx-click="simulate_all"
          >{gettext("Play them all on simulator boards")}</.button>
          <.button id="clear-games" small phx-click="clear">{gettext("Clear")}</.button>
        </:actions>

        <div id="pgn-match" class="callout pad">
          <form id="match-by-form" phx-change="match_by" class="row">
            <label for="match-by" class="note">{gettext("Find the board by")}</label>
            <select id="match-by" name="by" class="input fit">
              <option value="names" selected={@by == :names}>{gettext("who plays")}</option>
              <option value="tag" selected={@by == :tag}>
                {gettext("the game's Round tag (round and board)")}
              </option>
            </select>
          </form>

          <%= cond do %>
            <% @ready != [] -> %>
              <.badge tone="ok" icon="ok">
                {gettext("%{n} of %{total} game(s) found their board, in round %{rounds}.",
                  n: length(@ready),
                  total: length(@games),
                  rounds:
                    @ready |> Enum.map(&elem(&1, 2)) |> Enum.uniq() |> Enum.sort() |> Enum.join(", ")
                )}
              </.badge>
              <.button :if={@may_arbiter} id="attach-all" variant="primary" phx-click="ask_attach_all">
                {gettext("Attach %{n} games to their boards", n: length(@ready))}
              </.button>
            <% @paired? and map_size(@done) < length(@games) -> %>
              <p>
                {gettext(
                  "None of these games could be matched to a board of the pairings. Choose the boards below."
                )}
              </p>
            <% @paired? -> %>
              <.badge tone="ok" icon="ok">{gettext("Every game is attached.")}</.badge>
            <% true -> %>
              <p>
                {gettext("This tournament has no pairings to match against. Choose the boards below.")}
              </p>
          <% end %>
        </div>

        <div class="table-wrap">
          <table id="games-table">
            <thead>
              <tr>
                <th>#</th>

                <th>{gettext("Players")}</th>

                <th class="num">{gettext("Moves")}</th>

                <th>{gettext("Result")}</th>

                <th>{gettext("Board of round %{n}", n: @round)}</th>

                <th><span class="sr-only">{gettext("Actions")}</span></th>
              </tr>
            </thead>

            <tbody>
              <tr :for={{game, i} <- @games} id={"read-#{i}"}>
                <td>{i}</td>

                <td>
                  {game.headers["White"] || "?"} - {game.headers["Black"] || "?"}
                  <div class="note">{game.headers["Event"]} {game.headers["Date"]}</div>
                  <.found
                    id={"match-#{i}"}
                    found={@matches[i]}
                    done={@done[i]}
                    paired?={@paired?}
                    tid={@tid}
                  />
                  <.verdict :if={@verdicts[i]} id={"verdict-#{i}"} verdict={@verdicts[i]} />
                </td>

                <td class="num">{div(length(game.moves) + 1, 2)}</td>

                <td>{game.result}</td>

                <td>
                  <form id={"target-form-#{i}"} phx-change="target">
                    <input type="hidden" name="index" value={i} />
                    <label class="sr-only" for={"target-#{i}"}>{gettext("Board for game %{i}", i: i)}</label>
                    <select id={"target-#{i}"} name="board_no" class="input fit">
                      <option value="">{gettext("choose...")}</option>

                      <option
                        :for={
                          n <- Enum.uniq(@numbers ++ Enum.map(@stored, & &1.board_no)) |> Enum.sort()
                        }
                        value={n}
                        selected={@targets[i] == n}
                      >
                        {gettext("board %{n}", n: n)}
                      </option>
                    </select>
                  </form>
                </td>

                <td class="act">
                  <.button
                    :if={@may_arbiter and not @server?}
                    id={"simulate-#{i}"}
                    small
                    phx-click="simulate"
                    phx-value-index={i}
                  >{gettext("Simulate")}</.button>
                  <.button id={"compare-#{i}"} small phx-click="compare" phx-value-index={i}>{gettext(
                    "Compare"
                  )}</.button>
                  <.button
                    :if={@may_arbiter}
                    id={"attach-#{i}"}
                    small
                    phx-click="ask_attach"
                    phx-value-index={i}
                  >{gettext("Attach")}</.button>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </.panel>
    </Layouts.app>
    """
  end

  # What the page made of one game: where it belongs, or why it does not know.
  attr :id, :string, required: true
  attr :found, :any, default: nil
  attr :done, :any, default: nil
  attr :paired?, :boolean, default: false
  attr :tid, :integer, default: nil

  defp found(%{done: {round, board}} = assigns) do
    assigns = assign(assigns, round: round, board: board)

    ~H"""
    <div id={@id}>
      <.badge tone="ok" icon="ok">
        {gettext("Attached: board %{b} of round %{r}", b: @board, r: @round)}
      </.badge>
    </div>
    """
  end

  defp found(%{found: %{how: how, round: round, board: board}} = assigns)
       when how in [:straight, :reversed] do
    assigns = assign(assigns, how: how, round: round, board: board)

    ~H"""
    <div id={@id}>
      <.badge :if={@how == :straight} tone="ok" icon="ok">
        {gettext("Round %{r}, board %{b}", r: @round, b: @board)}
      </.badge>
      <.badge :if={@how == :reversed} tone="warn" icon="warning">
        {gettext("Round %{r}, board %{b}, colours reversed", r: @round, b: @board)}
      </.badge>
    </div>
    """
  end

  defp found(%{found: %{how: :tag, sure?: true, round: round, board: board}} = assigns) do
    assigns = assign(assigns, round: round, board: board)

    ~H"""
    <div id={@id}>
      <.badge tone="ok" icon="ok">
        {gettext("Round %{r}, board %{b}, as the PGN says", r: @round, b: @board)}
      </.badge>
    </div>
    """
  end

  defp found(%{found: %{how: :tag, board: board}} = assigns) do
    assigns = assign(assigns, board: board)

    ~H"""
    <div id={@id} class="note">
      {gettext("The PGN says board %{b}, but its players are not paired there.", b: @board)}
    </div>
    """
  end

  defp found(%{found: %{how: :ambiguous, options: options}} = assigns) do
    assigns =
      assign(assigns, rounds: options |> Enum.map(&elem(&1, 0)) |> Enum.sort() |> Enum.join(", "))

    ~H"""
    <div id={@id}>
      <.badge tone="warn" icon="warning">
        {gettext("These two play in rounds %{rounds}: choose the round, then the board",
          rounds: @rounds
        )}
      </.badge>
    </div>
    """
  end

  defp found(%{found: %{how: :duplicate, with: others}} = assigns) do
    assigns = assign(assigns, others: Enum.join(others, ", "))

    ~H"""
    <div id={@id}>
      <.badge tone="warn" icon="warning">
        {gettext("Game %{others} fits the same board: choose one by hand", others: @others)}
      </.badge>
    </div>
    """
  end

  defp found(%{found: %{how: :none}, paired?: true} = assigns) do
    ~H"""
    <div id={@id} class="note">{gettext("No pairing has these two players.")}</div>
    """
  end

  defp found(assigns), do: ~H"<span></span>"

  attr :id, :string, required: true
  attr :verdict, :any, required: true

  defp verdict(%{verdict: {number, :same, _mine, _theirs}} = assigns) do
    assigns = assign(assigns, number: number)

    ~H"""
    <div id={@id}>
      <.badge tone="ok" icon="ok">{gettext("The same moves as board %{n}", n: @number)}</.badge>
    </div>
    """
  end

  defp verdict(%{verdict: {number, {ply, mine, theirs}, _a, _b}} = assigns) do
    assigns = assign(assigns, number: number, ply: ply, mine: mine, theirs: theirs)

    ~H"""
    <div id={@id}>
      <.badge tone="warn" icon="warning">
        {gettext("First difference with board %{n}", n: @number)}
      </.badge>

      <span>
        {gettext("move %{move} (%{side}): the board has %{mine}, this PGN has %{theirs}",
          move: div(@ply + 1, 2),
          side: if(rem(@ply, 2) == 1, do: gettext("White"), else: gettext("Black")),
          mine: @mine || gettext("nothing more"),
          theirs: @theirs || gettext("nothing more")
        )}
      </span>
    </div>
    """
  end
end
