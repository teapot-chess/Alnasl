defmodule AlnaslWeb.RoundLive do
  @moduledoc """
  The main screen during play: every board of the round at a glance.

  A tile per board: who plays, the position the box is sure of, the clocks,
  the last move, and the state as a shape and a word. A board that needs the
  arbiter stands out by its frame as well as its colour, and is counted at
  the top. A tile is a link to the board's own page, where the repair tools
  are.

  Only what plays in the hall on show: the tournaments placed in it
  (`Alnasl.Placements`), and of those the boards of this hall and the games
  played here - a tournament split over two halls shows each hall its own
  half. The other tournaments the links bring are one line at the bottom.

  A hall with several tournaments shows them one under the other, each at
  its own round, with its own "start round" and its own "ready or not" -
  and a row of names at the top to look at one of them alone. A hall with
  one tournament has no row of names.

  Two views, kept per browser (a colocated hook and localStorage): tiles,
  or a list with a row per board. From 24 boards a browser that chose
  nothing gets the list. The QR code of the live page is made when Share
  is pressed, not on every redraw.

  Above the boards, what needs somebody (`Alnasl.Attention`): one row per
  board, worst first, with the button that does something about it. A board
  with nothing the matter stays quiet. The boards below can be narrowed to
  those, to the games being played or to the finished ones.

  "Boards now" opens a pop-up with only the boards as they stand now, each
  framed in the colour of how it is doing (`AlnaslWeb.WallComponents`).

  A board that moves redraws its own tile: the page collects the boards
  that changed and, at most three times a second, makes their tiles and
  their sections' counts again. A board that changed place, a new board or
  a tournament that changed redraws the page.

  A team event reads like one: the boards stand under their match ("Match
  3: Team A - Team B"), in the match's board order, each tile naming the
  team of each player, and the match carries its score as the boards saw
  it finish - labelled so, because the score that counts is the arbiter's,
  in OpenPairings.
  """

  use AlnaslWeb, :live_view

  alias Alnasl.{
    Attention,
    BoardLog,
    Boards,
    Games,
    Halls,
    OpenPairings,
    Outbox,
    Placements,
    Position,
    ResultsSite,
    Tables,
    Tournaments
  }

  alias AlnaslWeb.{AttentionComponents, Scope, TableWords, WallComponents, Words}

  # From this many tiles a browser that chose nothing sees the list.
  @list_from 24

  # How often "waiting for 40 s" is counted again.
  @age_ms 5_000

  # What the boards on the page can be narrowed to.
  @filters ~w(all needs playing finished)

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Boards.subscribe()
      Tournaments.subscribe()
      Process.send_after(self(), :age, @age_ms)
    end

    {:ok,
     assign(socket,
       refresh_due?: false,
       dirty: MapSet.new(),
       full?: false,
       snaps: %{},
       view: nil,
       pieces: "game",
       filter: "all",
       board_from: nil,
       board_to: nil,
       board_search: "",
       wall?: false,
       wall_filter: "all",
       wall_from: nil,
       wall_to: nil,
       wall_search: "",
       wall_mode: "raw",
       wall_names?: true,
       wall_cols: "auto",
       wall_debug?: false,
       shared: nil
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    round =
      case Integer.parse(params["round"] || "") do
        {n, ""} when n > 0 -> n
        _none -> nil
      end

    # One tournament alone when the address names one, or a round.
    if params["tid"] || round do
      case Scope.tournament(params, socket.assigns.current_scope) do
        nil ->
          {:noreply,
           socket
           |> put_flash(:error, gettext("That tournament is not in one of your halls."))
           |> push_navigate(to: ~p"/")}

        tournament ->
          {:noreply, socket |> assign(only: tournament.id, asked_round: round) |> load()}
      end
    else
      {:noreply, socket |> assign(only: nil, asked_round: round) |> load()}
    end
  end

  defp load(socket) do
    %{only: only, asked_round: asked} = socket.assigns
    account = socket.assigns.current_scope
    hall_id = Alnasl.Accounts.Scope.hall_id(account) || Halls.own_id()

    # The tournaments placed in this hall, and the boards of this hall: a
    # tournament split over two halls is two halves, and this is one.
    # The placements are asked once a load, not once a question.
    all_active = Halls.active(account)
    placed = placed(all_active)

    active =
      Enum.filter(all_active, fn t -> Enum.any?(placed[t.id], &(&1.hall_id == hall_id)) end)

    snapshots = Enum.filter(Boards.page_snapshots(), &(Halls.of(&1) == hall_id))

    shown =
      cond do
        only == nil -> active
        found = Enum.find(active, &(&1.id == only)) -> [found]
        true -> [Tournaments.get(only) || hd(active ++ [Tournaments.default()])]
      end

    # Only what is on the boards here: a tournament with a board of this hall
    # or a game played in it. One that is asked for by name is shown whatever
    # it has, and a hall with a single tournament keeps it, empty state and all.
    with_games = Games.tournament_ids(Enum.map(active, & &1.id))

    listed =
      if match?([_one], active),
        do: active,
        else: Enum.filter(active, &on_the_boards?(&1, snapshots, hall_id, with_games, placed))

    listed_ids = MapSet.new(listed, & &1.id)

    shown_now =
      if only == nil,
        do: Enum.filter(shown, &MapSet.member?(listed_ids, &1.id)),
        else: shown

    # A tournament asked for by name may not be active; its placements are
    # asked for it alone.
    ctx = %{
      snapshots: snapshots,
      hall_id: hall_id,
      arbiter?: Alnasl.Accounts.Scope.can?(socket.assigns.current_scope, :arbiter),
      placed: Map.merge(placed(Enum.reject(shown_now, &is_map_key(placed, &1.id))), placed)
    }

    sections = Enum.map(shown_now, &section(&1, asked || &1.round, ctx))

    title =
      case sections do
        [one] -> gettext("Round %{n}", n: one.round)
        _several -> gettext("Rounds")
      end

    # Every tournament the scope's links bring that is not on the boards
    # here: a line, not a section each.
    others =
      account
      |> Halls.visible(Tournaments.active())
      |> Enum.reject(&MapSet.member?(listed_ids, &1.id))

    socket
    |> assign(
      hall_id: hall_id,
      loose: loose(snapshots),
      snaps: Map.new(snapshots, &{&1.id, &1}),
      listed: listed,
      not_here: length(others),
      many?: length(listed) > 1,
      title: title,
      page_title: title,
      configured?: Outbox.configured?() or Alnasl.Halls.here(account, Tournaments.links()) != [],
      dirty: MapSet.new(),
      full?: false,
      refresh_due?: false
    )
    |> put_sections(sections)
  end

  # Connected boards not yet linked to a game: "Boards now" shows them too,
  # so that the boards and their clocks can be looked at while the hall is
  # being set up, before a round is paired or a table numbered.
  defp loose(snapshots) do
    for snap <- snapshots,
        snap[:connected?],
        snap[:board_no] == nil or snap[:round] == nil or snap[:tournament_id] == nil,
        do: %{
          dom: "loose-#{snap.id}",
          name: snap.name,
          raw: snap[:raw],
          clock: snap[:board_clock],
          polls_ok: (snap[:stats] && snap.stats[:polls_ok]) || 0,
          polls_missed: (snap[:stats] && snap.stats[:polls_missed]) || 0,
          serial: snap[:serial],
          port: snap[:port]
        }
  end

  # The sections, and what is counted over all of them.
  defp put_sections(socket, sections) do
    several? = match?([_, _ | _], sections)
    tiles = Enum.flat_map(sections, & &1.tiles)

    queue =
      for section <- sections, tile <- section.tiles, tile.needs != [] do
        AttentionComponents.item(
          tile,
          section.tid,
          if(several?, do: section.title || gettext("The hall's own tournament"))
        )
      end

    assign(socket,
      queue: AttentionComponents.sort(queue),
      groups: Map.new(@filters, fn f -> {f, Enum.count(tiles, &in_filter?(&1, f))} end),
      now: System.monotonic_time(:millisecond),
      sections: sections,
      alarms: sections |> Enum.map(& &1.alarms) |> Enum.sum(),
      tile_count: sections |> Enum.map(&length(&1.tiles)) |> Enum.sum()
    )
  end

  # Which boards a filter shows. A board that needs somebody is in no other
  # group: "playing" is what runs along by itself.
  defp in_filter?(_tile, "all"), do: true
  defp in_filter?(tile, "needs"), do: tile.needs != []
  defp in_filter?(tile, "finished"), do: tile.needs == [] and tile.state == :finished

  defp in_filter?(tile, "playing"),
    do: tile.needs == [] and tile.state not in [:finished, :unlinked]

  defp in_sector?(tile, from, to, q) do
    from_ok = is_nil(from) or tile.no >= from
    to_ok = is_nil(to) or tile.no <= to
    q_ok = query_match?(tile, q)
    from_ok and to_ok and q_ok
  end

  defp query_match?(_tile, q) when q in [nil, ""], do: true

  defp query_match?(tile, q) do
    needle = String.downcase(q)

    [
      Integer.to_string(tile.no),
      tile[:label],
      tile[:white],
      tile[:black],
      tile[:white_team],
      tile[:black_team],
      tile[:board_name]
    ]
    |> Enum.any?(fn
      val when is_binary(val) -> String.contains?(String.downcase(val), needle)
      _other -> false
    end)
  end

  defp visible(tiles, filter, from, to, q) do
    Enum.filter(tiles, &(in_filter?(&1, filter) and in_sector?(&1, from, to, q)))
  end

  # Suggestions that can be bulk-confirmed safely: decisive board suggestions
  # on games that are not yet finished and have no conflicting board/pairing alarms.
  defp uncontested_suggestions(sections, filter, from, to, q) do
    for section <- sections,
        tile <- visible(section.tiles, filter, from, to, q),
        tile.suggestion in ["1-0", "0-1", "1/2-1/2"],
        not tile.finished?,
        is_nil(tile.pairing_flag),
        tile.state not in [:out_of_sync, :wrong_start, :clock_alarm] do
      {section.tid, section.round, tile.no, tile.suggestion}
    end
  end

  defp parse_board_bound(nil), do: nil
  defp parse_board_bound(""), do: nil

  defp parse_board_bound(val) when is_binary(val) do
    case Integer.parse(String.trim(val)) do
      {n, ""} when n > 0 -> n
      _other -> nil
    end
  end

  defp parse_board_bound(n) when is_integer(n) and n > 0, do: n
  defp parse_board_bound(_other), do: nil

  # A board of this hall seated for it, or a game on a board this hall
  # plays. Only a tournament with games at all is asked which boards.
  defp on_the_boards?(tournament, snapshots, hall_id, with_games, placed) do
    Enum.any?(snapshots, &(&1[:tournament_id] == tournament.id and &1.board_no != nil)) or
      (MapSet.member?(with_games, tournament.id) and
         tournament.id
         |> Games.board_numbers()
         |> Enum.any?(&Placements.board_here?(placed[tournament.id], &1, hall_id)))
  end

  # Where the results site shows this tournament: the live boards of the
  # round on the page, the live page (which Share draws as a QR code), and -
  # when there is nothing to link to - why.
  defp site(tournament, round) do
    case ResultsSite.why_not(tournament) do
      nil ->
        %{
          tournament: tournament,
          page: ResultsSite.tournament_url(tournament),
          live: ResultsSite.live_url(tournament),
          round_url: ResultsSite.round_url(tournament, round),
          why: nil
        }

      why ->
        %{tournament: tournament, page: nil, live: nil, round_url: nil, why: why}
    end
  end

  # The placements of the tournaments on the page, asked once a load.
  defp placed(tournaments), do: Map.new(tournaments, &{&1.id, Placements.list(&1)})

  defp section(tournament, round, %{snapshots: snapshots, hall_id: hall_id} = ctx) do
    tid = tournament.id
    placements = ctx.placed[tid]
    here_board? = &Placements.board_here?(placements, &1, hall_id)

    here =
      for s <- snapshots,
          s[:tournament_id] == tid,
          s.round == round,
          s.board_no != nil,
          into: %{},
          do: {s.board_no, s}

    # A game counts when it was played here: on a board of this hall, or on
    # a board number this hall's placement holds. The other hall's half of
    # the tournament is the other hall's page.
    games =
      for game <- Games.list(tid, round),
          is_map_key(here, game.board_no) or here_board?.(game.board_no),
          into: %{},
          do: {game.board_no, game}

    histories = Enum.group_by(Games.all(tid, round), & &1.board_no)
    pairings = Map.new(Tournaments.boards(tid, round), &{&1.board, &1})

    # A tile is a board that is linked here or has a game played here. A
    # pairing with neither is only counted ("N pairings without a board
    # here"), in a hall with one tournament too: OpenPairings pairs the
    # whole tournament, and a tile for board 23 in a hall of eight boards
    # looked live to everybody who has better things to do than read the
    # word "Not linked" on it.
    numbers = Enum.uniq(Map.keys(here) ++ Map.keys(games)) |> Enum.sort()

    unplaced =
      pairings |> Map.keys() |> Enum.count(&(&1 not in numbers and here_board?.(&1)))

    site = site(tournament, round)
    title = Tournaments.title(tournament)

    tiles =
      for no <- numbers,
          do:
            tile(
              tid,
              round,
              no,
              here[no],
              games[no],
              pairings[no] || %{},
              histories[no] || [],
              site
            )

    info = Tournaments.info(tid)

    # Begun games whose pairing changed under them, with what the pairing
    # program has for their board now: "Accept all new pairings".
    changes =
      for no <- numbers,
          %{pairing_flag: flag} = game <- [games[no]],
          flag in ["changed", "gone"] do
        now = if p = pairings[no], do: {p[:white], p[:black]}

        %{
          board_no: no,
          was: {game.white, game.black},
          now: now,
          adoptable?: flag == "changed" and now != nil
        }
      end

    %{
      tournament: tournament,
      tid: tid,
      changes: changes,
      title: title,
      linked?: Tournaments.linked?(tournament),
      round: round,
      current?: round == tournament.round,
      boards_round: tournament.round,
      # The round the pairing program says is on, when the box looks elsewhere.
      remote_round:
        if(tournament.remote_round && tournament.remote_round != tournament.round,
          do: tournament.remote_round
        ),
      gone?: tournament.gone,
      waiting?: waiting_for_pairing?(tournament, round, info),
      time_control: info.time_control,
      site: site,
      # What a tile needs of its section, and nothing that moves with the
      # other tiles: a tile is redrawn when it changes, not when its
      # neighbour does.
      ctx: %{
        tid: tid,
        round: round,
        title: title,
        site?: site.page != nil,
        arbiter?: ctx.arbiter?,
        # Names of the linked tournaments a board of the box's own plays outside of.
        outside:
          if(tournament.kind == "local",
            do:
              AlnaslWeb.SeatingComponents.few_names(
                Enum.map(Alnasl.Seating.linked(), &(Tournaments.title(&1) || "")),
                3,
                " / "
              )
          )
      },
      pairings: pairings,
      placements: placements,
      unplaced: unplaced,
      # "Play without a clock": switched for the tournament, and when the
      # round starts as OpenPairings has it (nil: it does not say).
      no_clock?: Tournaments.no_clock?(tid),
      round_start: Tournaments.round_start(tid, round),
      team?: Tournaments.team_event?(tournament),
      rounds:
        Enum.uniq(Tournaments.rounds(tid) ++ Games.rounds(tid) ++ [round, tournament.round])
        |> Enum.sort()
    }
    |> put_tiles(tiles, snapshots)
  end

  # A linked tournament that starts its rounds by itself: the next one begins
  # when OpenPairings pairs it, so there is nothing for an arbiter to press.
  # Not said when the pairing program is on another round than the boards
  # (that has its own line and its own button), after the last round, or once
  # the tournament is over.
  defp waiting_for_pairing?(tournament, round, info) do
    Tournaments.linked?(tournament) and tournament.auto_start and not tournament.gone and
      round == tournament.round and
      (is_nil(tournament.remote_round) or tournament.remote_round == tournament.round) and
      tournament.state != "finished" and
      not (is_integer(info.planned_rounds) and round >= info.planned_rounds)
  end

  # The tiles of a section and everything counted from them: the states,
  # the alarms, the matches of a team event, and whether the round is ready.
  defp put_tiles(section, tiles, snapshots) do
    counts = Enum.frequencies_by(tiles, & &1.state)
    checks = Tables.checks(section.tid, section.round, snapshots, section.placements)

    Map.merge(section, %{
      tiles: tiles,
      matches: if(section.team?, do: matches(tiles)),
      counts: counts,
      alarms:
        Map.get(counts, :out_of_sync, 0) + Map.get(counts, :no_signal, 0) +
          Map.get(counts, :clock_alarm, 0) + Map.get(counts, :clock_lost, 0),
      flagged: Enum.count(tiles, & &1.pairing_flag),
      clockless: for(t <- tiles, t.clockless?, do: t.no) |> Enum.sort(),
      ready?: Tables.ready?(checks),
      not_ready: Enum.count(checks, &(&1.level in [:bad, :warn])),
      not_ready_kind: not_ready_kind(checks),
      has_boards?: Enum.any?(snapshots, &(&1[:tournament_id] == section.tid))
    })
  end

  # What the round is waiting for, when it is only one thing: boards without a
  # table number (the usual state of a hall before the numbering run). Then
  # the badge says so and leads straight to the run instead of a count.
  defp not_ready_kind(checks) do
    kinds =
      for %{level: level, what: what} <- checks, level in [:bad, :warn], uniq: true do
        if is_tuple(what), do: elem(what, 0), else: what
      end

    if kinds != [] and Enum.all?(kinds, &(&1 in [:no_table, :no_number])), do: :no_table
  end

  # --- one board changed ------------------------------------------------------

  # Boards moved: collect every dirty board's snapshot and rebuild their tiles,
  # then recompute `Tables.checks/4` (`put_tiles/3`) and `put_sections/2` ONCE
  # for the whole 300 ms batch instead of once per board.
  defp refresh_tiles(socket, []), do: {:ok, socket}

  defp refresh_tiles(socket, ids) do
    old_snaps = socket.assigns.snaps
    hall_id = socket.assigns.hall_id

    fetched =
      Enum.reduce_while(ids, {:ok, []}, fn id, {:ok, acc} ->
        old = old_snaps[id]
        snap = Boards.page_snapshot(id)
        here? = snap != nil and Halls.of(snap) == hall_id

        cond do
          not here? and old == nil -> {:cont, {:ok, acc}}
          not here? or old == nil -> {:halt, :full}
          place(old) != place(snap) -> {:halt, :full}
          true -> {:cont, {:ok, [snap | acc]}}
        end
      end)

    case fetched do
      :full ->
        :full

      {:ok, []} ->
        {:ok, socket}

      {:ok, updated_snaps} ->
        snaps =
          Enum.reduce(updated_snaps, old_snaps, fn snap, acc -> Map.put(acc, snap.id, snap) end)

        snap_values = Map.values(snaps)
        unlinked = snap_values |> Enum.sort_by(& &1.id) |> loose()

        {sections, touched} =
          Enum.reduce(
            updated_snaps,
            {socket.assigns.sections, MapSet.new()},
            fn snap, {sections, touched} ->
              index = Enum.find_index(sections, &(&1.tid == snap[:tournament_id]))
              section = index && Enum.at(sections, index)

              if section && section.round == snap.round && snap.board_no != nil do
                %{tid: tid, round: round} = section
                no = snap.board_no
                history = Games.history(tid, round, no)

                tile =
                  tile(
                    tid,
                    round,
                    no,
                    snap,
                    List.last(history),
                    section.pairings[no] || %{},
                    history,
                    section.site
                  )

                tiles =
                  section.tiles
                  |> Enum.reject(&(&1.no == no))
                  |> Kernel.++([tile])
                  |> Enum.sort_by(& &1.no)

                {List.replace_at(sections, index, %{section | tiles: tiles}),
                 MapSet.put(touched, index)}
              else
                {sections, touched}
              end
            end
          )

        sections =
          Enum.reduce(touched, sections, fn index, sections ->
            section = Enum.at(sections, index)
            List.replace_at(sections, index, put_tiles(section, section.tiles, snap_values))
          end)

        socket =
          socket
          |> assign(snaps: snaps, loose: unlinked)
          |> put_sections(sections)

        {:ok, socket}
    end
  end

  defp place(snap), do: {snap[:tournament_id], snap.round, snap.board_no}

  defp tile(tid, round, no, snap, game, pairing, history, site) do
    {fen, last} =
      cond do
        snap && snap[:fen] -> {snap.fen, snap[:last_move]}
        game -> Games.position(game)
        true -> {nil, nil}
      end

    plies = (snap && snap.plies) || (game && Games.plies(game)) || []
    state = tile_state(snap, game)

    # What decides whether the board needs somebody (`Alnasl.Attention`).
    facts = %{
      state: state,
      # Before the first move: what stands wrong on the board. The tile must
      # not call that waiting for the start, nor draw the position it should be.
      wrong_start: Attention.wrong_start(snap),
      warning: snap && snap[:warning],
      # The pairing changed under a game that had begun: the arbiter's to settle.
      pairing_flag: game && game.pairing_flag,
      # Pieces missing from the start, followed as if there: also after
      # the game, until the arbiter answers.
      missing: (snap && snap[:missing]) || (game && Alnasl.Games.missing(game)) || [],
      dead: (snap && snap[:dead]) || [],
      phantoms: (snap && snap[:phantoms]) || [],
      unseen: (snap && snap[:unseen]) || [],
      # The board's memory has another version of the game: the game page says.
      draft?: (snap && snap[:draft]) != nil,
      suggestion: (snap && snap[:suggestion]) || (game && game.suggestion),
      result: (game && game.result) || (snap && snap[:result])
    }

    Map.merge(facts, %{
      no: no,
      dom: Scope.dom(tid, no),
      path: Scope.game_path(tid, (snap && snap.round) || (game && game.round) || 1, no),
      white:
        (snap && snap[:white]) || (game && game.white) || pairing[:white] ||
          livechess_name(snap, :white),
      black:
        (snap && snap[:black]) || (game && game.black) || pairing[:black] ||
          livechess_name(snap, :black),
      white_rating: pairing[:white_rating],
      black_rating: pairing[:black_rating],
      # A team event: the board's match, and the team each player plays for.
      match: pairing[:match],
      white_team: pairing[:white_team],
      black_team: pairing[:black_team],
      # The result that counts for the match as the boards saw it: a game the
      # box saw finish with a result, not the arbiter's.
      seen: if(game != nil and game.status == "finished" and not game.local, do: game.result),
      label: if(pairing[:label] not in [nil, "", to_string(no)], do: pairing[:label]),
      position: fen && fen |> Position.from_fen() |> then(&(&1 && Position.to_text(&1))),
      # What the sensors read now, whatever the game makes of it: the
      # "Board as it stands" view.
      raw: snap && snap[:raw],
      raw_diff: raw_diff(snap && snap[:raw], fen),
      last: last,
      clock: (snap && snap[:clock]) || stored_clock(plies),
      count: length(plies),
      last_san: plies |> List.last() |> then(&(&1 && &1.san)),
      finished?: state == :finished,
      paused: (snap && snap[:paused]) || (game && game.paused) || false,
      needs: Attention.of(facts),
      since: (snap && snap[:since]) || %{},
      clock_alarm: snap && snap[:clock_alarm],
      confused: (snap && snap[:confused]) || [],
      # An alarm that has a name: a move out of turn, a move that is not one.
      alarm: snap && snap[:status] == :out_of_sync && AlnaslWeb.Words.alarm(snap[:detail]),
      reconstructed: Enum.count(plies, &(:recovered in &1.flags)),
      guessed: Enum.count(plies, &(:guessed in &1.flags)),
      # A board here, playing or about to, that has never shown a clock. A
      # game that is over needs none.
      clockless?:
        snap != nil and snap[:linked?] == true and snap[:clock] == nil and
          snap[:board_clock] == nil and state not in [:finished, :unlinked, :no_signal] and
          not over?(snap, facts, pairing),
      without_clock?: (snap && snap[:started_without_clock]) != nil,
      board_name: snap && snap.name,
      # Small, under the big board number: which physical board feeds it.
      sticker: snap && TableWords.sticker(snap),
      published: pairing[:result],
      # A game that stays on the box (an extra one, or one set aside) while
      # it is being played: the arbiter is told, never left to find out.
      stays_home?: game != nil and game.local and game.status == "live",
      game_no: game && game.game_no,
      # What "New game" would be: the game of the pairing, or an extra one.
      paired?: pairing != %{},
      new_kind: Games.kind_for(history, pairing != %{}),
      site_url: site.page && ResultsSite.board_url(site.tournament, round, no),
      polls_ok: (snap && snap[:stats] && snap.stats[:polls_ok]) || 0,
      polls_missed: (snap && snap[:stats] && snap.stats[:polls_missed]) || 0,
      serial: snap && snap[:serial],
      port: snap && snap[:port],
      connected?: (snap && snap[:connected?]) == true
    })
  end

  # The tiles of a team event under their matches: `[%{key, match, score,
  # tiles}]`, matches in order and each match's boards in its board order.
  # Boards no match names (a game on a board nobody paired) come last.
  defp matches(tiles) do
    {in_match, loose} = Enum.split_with(tiles, & &1.match)

    groups =
      in_match
      |> Enum.group_by(& &1.match.number)
      |> Enum.sort()
      |> Enum.map(fn {number, tiles} ->
        tiles = Enum.sort_by(tiles, & &1.match.board)
        match = hd(tiles).match
        %{key: number, match: match, score: score(match, tiles), tiles: tiles}
      end)

    if loose == [], do: groups, else: groups ++ [%{key: 0, match: nil, score: nil, tiles: loose}]
  end

  # The match as the boards saw it: points for each team from the games the
  # box saw finish. Not the official score - that is the arbiter's.
  defp score(match, tiles) do
    finished = Enum.filter(tiles, &(&1.seen in ["1-0", "0-1", "1/2-1/2"]))

    {a, b} =
      Enum.reduce(finished, {0, 0}, fn tile, {a, b} ->
        {white, black} =
          case tile.seen do
            "1-0" -> {2, 0}
            "0-1" -> {0, 2}
            _draw -> {1, 1}
          end

        a = a + if(tile.white_team == match.team_a, do: white, else: 0)
        a = a + if(tile.black_team == match.team_a, do: black, else: 0)
        b = b + if(tile.white_team == match.team_b, do: white, else: 0)
        b = b + if(tile.black_team == match.team_b, do: black, else: 0)
        {a, b}
      end)

    if finished == [],
      do: nil,
      else: %{a: a, b: b, done: length(finished), of: length(tiles)}
  end

  # Half points, counted in halves: 5 is 2½.
  defp points(halves) do
    whole = div(halves, 2)

    cond do
      rem(halves, 2) == 0 -> Integer.to_string(whole)
      whole == 0 -> "½"
      true -> "#{whole}½"
    end
  end

  defp match_title(nil), do: gettext("Boards outside the matches")

  defp match_title(match) do
    gettext("Match %{n}: %{a} - %{b}",
      n: match.number,
      a: match.team_a || "?",
      b: match.team_b || "?"
    )
  end

  # The squares where the board as it stands is not the game's position.
  # What the game kept of the clocks, for a board nothing is reading now (a
  # game attached from a PGN, a round already played): the last times known.
  defp stored_clock(plies) do
    case Enum.find(Enum.reverse(plies), &is_map(&1[:clock])) do
      %{clock: %{white_ms: w, black_ms: b}} -> %{white_ms: w, black_ms: b, running: nil}
      _none -> nil
    end
  end

  defp raw_diff(raw, fen) when is_binary(raw) and is_binary(fen) do
    with {:ok, read} <- Position.from_text(raw),
         game when game != nil <- Position.from_fen(fen) do
      Position.diff(game, read)
    else
      _none -> []
    end
  end

  defp raw_diff(_raw, _fen), do: []

  # A LiveChess board in a hall with no names of its own: the names
  # LiveChess has.
  defp livechess_name(%{livechess: %{facts: facts}}, side) do
    case facts[side] do
      %{name: name} when is_binary(name) -> name
      _none -> nil
    end
  end

  defp livechess_name(_snap, _side), do: nil

  # Over, whether or not anybody has pressed "Finish game": a result (the
  # game's, the kings', or the pairing program's, a forfeit and a bye's
  # included) or a board being gone over afterwards.
  defp over?(snap, facts, pairing) do
    facts.result != nil or facts.suggestion != nil or
      (snap[:status] == :settling and snap[:detail] == :analysis) or
      Games.official_result(pairing[:result]) != :open or pairing[:result] == "bye"
  end

  defp tile_state(nil, nil), do: :unlinked
  defp tile_state(nil, %{status: "finished"}), do: :finished
  defp tile_state(nil, _game), do: :unlinked
  defp tile_state(snap, _game), do: snap.status

  # The id of something that exists once per tournament: as it always was
  # for the box's own, with the tournament in it for another.
  defp sid(base, tid) do
    if tid == Tournaments.default_id(), do: base, else: "#{base}-t#{tid}"
  end

  # The permit has checked the account may act on it.
  defp tournament_of(%{"t" => text}) do
    case Integer.parse(text || "") do
      {id, ""} -> Tournaments.get(id) || Tournaments.default()
      _none -> Tournaments.default()
    end
  end

  defp tournament_of(_params), do: Tournaments.default()

  defp whole(text) when is_binary(text) do
    case Integer.parse(text) do
      {n, ""} when n in 1..999 -> n
      _other -> nil
    end
  end

  defp whole(_none), do: nil

  defp section_round(socket, tid) do
    case Enum.find(socket.assigns.sections, &(&1.tid == tid)) do
      nil -> Tournaments.round_in_play(tid)
      section -> section.round
    end
  end

  # --- events ------------------------------------------------------------------

  @impl true
  # "Ask now": what the pairing program has for this tournament, without
  # waiting for the next poll.
  def handle_event("refresh", params, socket) do
    tournament = tournament_of(params)

    case Tournaments.link_of(tournament) do
      nil ->
        {:noreply, socket}

      link ->
        case OpenPairings.poll(link, force: true) do
          {:ok, _link} ->
            {:noreply,
             socket
             |> put_flash(:info, gettext("OpenPairings was asked: this is what it has."))
             |> load()}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, AlnaslWeb.LinkWords.error(reason))}
        end
    end
  end

  def handle_event("next_round", params, socket) do
    tournament = tournament_of(params)

    # The round that was asked about ("Move the boards to round 4?") and the
    # one the boards were at then. Two arbiters who both say yes both mean
    # round 4, not one round each.
    with next when is_integer(next) <- whole(params["n"]),
         true <- whole(params["at"]) == tournament.round and next != tournament.round do
      Boards.start_round(tournament.id, next)

      socket = put_flash(socket, :info, gettext("The boards now follow round %{n}.", n: next))

      if match?([_one], socket.assigns.sections),
        do: {:noreply, push_patch(socket, to: Scope.round_path(tournament.id, next))},
        else: {:noreply, load(socket)}
    else
      _already ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           gettext("Nothing was changed: the boards are at round %{n} already.",
             n: tournament.round
           )
         )
         |> load()}
    end
  end

  # The pairing program is on another round than the box shows: follow it.
  def handle_event("follow", params, socket) do
    tournament = tournament_of(params)

    case tournament.remote_round do
      round when is_integer(round) ->
        Boards.start_round(tournament.id, round)

        socket = put_flash(socket, :info, gettext("The boards now follow round %{n}.", n: round))

        if match?([_one], socket.assigns.sections),
          do: {:noreply, push_patch(socket, to: Scope.round_path(tournament.id, round))},
          else: {:noreply, load(socket)}

      _none ->
        {:noreply, socket}
    end
  end

  # The tile's own menu: a result, or the next game, without opening the board.
  def handle_event("result", %{"board" => no, "result" => result} = params, socket) do
    tournament = tournament_of(params)
    round = section_round(socket, tournament.id)

    case Boards.set_game_result(tournament.id, round, String.to_integer(no), result) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           if(result == "*",
             do: gettext("Board %{n}: closed without a result.", n: no),
             else: gettext("Board %{n}: %{r}", n: no, r: result)
           )
         )
         |> load()}

      _error ->
        {:noreply, put_flash(socket, :error, gettext("The result could not be set."))}
    end
  end

  def handle_event("new_game", %{"board" => no} = params, socket) do
    tournament = tournament_of(params)
    round = section_round(socket, tournament.id)
    no = String.to_integer(no)

    board =
      Enum.find(
        Boards.list(),
        &(&1.tournament_id == tournament.id and &1.round == round and &1.board_no == no)
      )

    kind =
      case params["kind"] do
        "replace" -> :replace
        "extra" -> :extra
        _auto -> :auto
      end

    case board && Boards.new_game(board.id, kind) do
      :ok ->
        {:noreply,
         socket |> put_flash(:info, gettext("Board %{n}: a new game.", n: no)) |> load()}

      _not_running ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("No connected board is linked to board %{n}.", n: no)
         )}
    end
  end

  # "Send this one instead": the game on the board is the one that leaves
  # the box, the one before it stays.
  def handle_event("send_this", %{"board" => no} = params, socket) do
    tournament = tournament_of(params)
    round = section_round(socket, tournament.id)
    no = String.to_integer(no)

    with %Games.Game{} = game <- Games.current(tournament.id, round, no),
         :ok <- Boards.send_this(game) do
      {:noreply,
       socket
       |> put_flash(
         :info,
         gettext("Board %{n}: this game is the one that leaves Alnasl now.", n: no)
       )
       |> load()}
    else
      _nothing -> {:noreply, put_flash(socket, :error, gettext("That could not be done."))}
    end
  end

  # Tiles or a list: this browser's choice, which the page's hook keeps
  # (and tells again when the page opens).
  def handle_event("set_view", %{"view" => view}, socket) when view in ~w(boards list),
    do: {:noreply, assign(socket, view: view)}

  def handle_event("set_view", _params, socket), do: {:noreply, socket}

  # The game's position or the board as it stands: this browser's choice,
  # kept like the one above.
  def handle_event("set_pieces", %{"pieces" => pieces}, socket) when pieces in ~w(game board),
    do: {:noreply, assign(socket, pieces: pieces)}

  def handle_event("set_pieces", _params, socket), do: {:noreply, socket}

  # All the boards, or only those that need somebody, play, or are finished.
  def handle_event("filter", %{"show" => show}, socket) when show in @filters,
    do: {:noreply, assign(socket, filter: show)}

  def handle_event("filter", _params, socket), do: {:noreply, socket}

  def handle_event("sector_filter", %{"sector" => params}, socket) do
    {:noreply,
     assign(socket,
       board_from: parse_board_bound(params["from"]),
       board_to: parse_board_bound(params["to"]),
       board_search: String.trim(params["q"] || "")
     )}
  end

  def handle_event("clear_sector_filter", _params, socket) do
    {:noreply, assign(socket, board_from: nil, board_to: nil, board_search: "")}
  end

  def handle_event("bulk_confirm_suggestions", _params, socket) do
    %{sections: sections, filter: filter, board_from: from, board_to: to, board_search: q} =
      socket.assigns

    items = uncontested_suggestions(sections, filter, from, to, q)

    confirmed =
      Enum.count(items, fn {tid, round, no, result} ->
        Boards.set_game_result(tid, round, no, result) == :ok
      end)

    message =
      if confirmed == 0 do
        gettext("No uncontested suggested results to confirm in this view.")
      else
        ngettext(
          "Confirmed %{count} suggested result.",
          "Confirmed %{count} suggested results.",
          confirmed
        )
      end

    {:noreply, socket |> put_flash(:info, message) |> load()}
  end

  # The pop-up with only the boards.
  def handle_event("open_wall", _params, socket) do
    debug? = socket.assigns[:may_arbiter] == true and BoardLog.enabled?()
    {:noreply, assign(socket, wall?: true, wall_debug?: debug?)}
  end

  def handle_event("close_wall", _params, socket),
    do: {:noreply, assign(socket, wall?: false)}

  def handle_event("wall_filter", %{"filter" => filter}, socket)
      when filter in ~w(all problems playing finished),
      do: {:noreply, assign(socket, wall_filter: filter)}

  def handle_event("wall_sector_filter", %{"wall_sector" => params}, socket) do
    {:noreply,
     assign(socket,
       wall_from: parse_board_bound(params["from"]),
       wall_to: parse_board_bound(params["to"]),
       wall_search: String.trim(params["q"] || "")
     )}
  end

  def handle_event("clear_wall_sector_filter", _params, socket) do
    {:noreply, assign(socket, wall_from: nil, wall_to: nil, wall_search: "")}
  end

  def handle_event("wall_mode", %{"mode" => mode}, socket) when mode in ~w(raw game),
    do: {:noreply, assign(socket, wall_mode: mode)}

  def handle_event("wall_names", _params, socket),
    do: {:noreply, assign(socket, wall_names?: not socket.assigns.wall_names?)}

  def handle_event("wall_cols", %{"cols" => cols}, socket) when cols in ~w(auto 4 6 8),
    do: {:noreply, assign(socket, wall_cols: cols)}

  def handle_event("wall_debug", _params, socket) do
    if socket.assigns[:may_arbiter],
      do: {:noreply, assign(socket, wall_debug?: not socket.assigns.wall_debug?)},
      else: {:noreply, socket}
  end

  # The QR code of a tournament's live page, drawn when asked for.
  def handle_event("share", params, socket) do
    tournament = tournament_of(params)

    case Enum.find(socket.assigns.sections, &(&1.tid == tournament.id)) do
      %{site: %{live: url}} when is_binary(url) ->
        shared =
          if socket.assigns.shared && socket.assigns.shared.tid == tournament.id,
            do: nil,
            else: %{tid: tournament.id, url: url, qr: AlnaslWeb.Access.qr(url)}

        {:noreply, assign(socket, shared: shared)}

      _none ->
        {:noreply, socket}
    end
  end

  def handle_event("unshare", _params, socket), do: {:noreply, assign(socket, shared: nil)}

  # "Play without a clock", for one tournament. The permit has checked the
  # account may arbiter it.
  def handle_event("no_clock", %{"on" => on} = params, socket) when on in ~w(true false) do
    tournament = tournament_of(params)
    Tournaments.set_no_clock(tournament.id, on == "true")

    {:noreply,
     socket
     |> put_flash(
       :info,
       if(on == "true",
         do: gettext("Boards without a clock play without one."),
         else: gettext("Boards without a clock wait for one again.")
       )
     )
     |> load()}
  end

  # "Accept all new pairings": "These moves are that game" for every board
  # of the section whose pairing changed and still has a game. A pairing
  # that is gone stays for the arbiter on the board's own page. Arbiter
  # only (the permit's default).
  def handle_event("adopt_all_pairings", params, socket) do
    tournament = tournament_of(params)
    round = section_round(socket, tournament.id)

    only =
      case Enum.find(socket.assigns.sections, &(&1.tid == tournament.id)) do
        nil -> []
        section -> Enum.map(section.tiles, & &1.no)
      end

    count = Boards.adopt_all_pairings(tournament.id, round, only)

    {:noreply,
     socket
     |> put_flash(
       :info,
       ngettext(
         "%{count} game now carries the names of its new pairing, and is sent again.",
         "%{count} games now carry the names of their new pairings, and are sent again.",
         count
       )
     )
     |> load()}
  end

  def handle_event("make_current", params, socket) do
    tournament = tournament_of(params)
    round = section_round(socket, tournament.id)
    Boards.move_to_round(tournament.id, round)

    {:noreply,
     socket
     |> put_flash(:info, gettext("The boards now follow round %{n}.", n: round))
     |> load()}
  end

  # Boards change several times a second during a move. What changed is
  # collected and, at most three times a second, the tiles of those boards
  # are made again - not the page. A tournament that changed, or a board
  # that moved, still redraws everything.
  @impl true
  def handle_info({:board, id}, socket) when is_integer(id),
    do: socket |> assign(dirty: MapSet.put(socket.assigns.dirty, id)) |> schedule()

  def handle_info({:board, _all}, socket), do: socket |> assign(full?: true) |> schedule()

  # A round started by the pairing program, a tournament that appeared.
  def handle_info({:tournament, _id}, socket), do: socket |> assign(full?: true) |> schedule()

  # The waiting times of the queue move on though no board does.
  def handle_info(:age, socket) do
    Process.send_after(self(), :age, @age_ms)

    if socket.assigns.queue == [],
      do: {:noreply, socket},
      else: {:noreply, assign(socket, now: System.monotonic_time(:millisecond))}
  end

  def handle_info(:refresh, %{assigns: %{full?: true}} = socket), do: {:noreply, load(socket)}

  def handle_info(:refresh, socket) do
    case refresh_tiles(socket, MapSet.to_list(socket.assigns.dirty)) do
      {:ok, socket} -> {:noreply, assign(socket, dirty: MapSet.new(), refresh_due?: false)}
      :full -> {:noreply, load(socket)}
    end
  end

  def handle_info(_other, socket), do: {:noreply, socket}

  defp schedule(%{assigns: %{refresh_due?: true}} = socket), do: {:noreply, socket}

  defp schedule(socket) do
    Process.send_after(self(), :refresh, 300)
    {:noreply, assign(socket, refresh_due?: true)}
  end

  # --- page --------------------------------------------------------------------

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      nav={:round}
      help={:round}
      link={@link}
      hall={@hall}
      update={@update}
      box={@box}
      locale={@locale}
      scope={@current_scope}
      path={@current_path}
      alarms={@alarms}
      title={@title}
      subtitle={
        case @sections do
          [one] -> one.title
          _several -> nil
        end
      }
    >
      <:actions>
        <div
          :if={@many?}
          id="tournament-filter"
          class="seg"
          role="group"
          aria-label={gettext("Tournaments")}
        >
          <.link id="filter-all" patch={~p"/"} aria-current={to_string(@only == nil)}>
            {gettext("All")}
          </.link>

          <.link
            :for={t <- @listed}
            id={"filter-#{t.id}"}
            patch={~p"/t/#{t.id}"}
            aria-current={to_string(@only == t.id)}
          >
            {Tournaments.title(t) || gettext("The hall's own tournament")}
          </.link>
        </div>

        <.button
          :if={@tile_count > 0 or @loose != []}
          id="open-live-wall"
          small
          icon="grid"
          phx-click="open_wall"
          aria-haspopup="dialog"
        >
          {gettext("Boards now")}
        </.button>
        <details
          :if={@sections != []}
          id="pgn-menu"
          class="view-menu pgn-menu"
          phx-mounted={JS.ignore_attributes("open")}
          phx-click-away={JS.remove_attribute("open", to: "#pgn-menu")}
          phx-window-keydown={JS.remove_attribute("open", to: "#pgn-menu")}
          phx-key="Escape"
        >
          <summary class="btn small">
            <.icon name="pgn" /> {gettext("PGN")}
            <.icon name="chevron" />
          </summary>

          <div class="view-panel pgn-panel">
            <%= if match?([_one], @sections) do %>
              <% one = hd(@sections) %>
              <a
                id="pgn-download-round"
                href={Scope.round_file(one.tid, one.round)}
                download
                class="menu-item"
              >
                <.icon name="pgn" />
                <span>{gettext("Download round %{n} PGN", n: one.round)}</span>
              </a>
              <a
                id="pgn-download-tournament"
                href={Scope.tournament_file(one.tid)}
                download
                class="menu-item"
              >
                <.icon name="pgn" />
                <span>{gettext("Download tournament PGN")}</span>
              </a>
              <.link id="pgn-attach-link" navigate={~p"/pgn"} class="menu-item menu-foot">
                <.icon name="send" />
                <span>{gettext("Attach PGN...")}</span>
              </.link>
            <% else %>
              <.link id="pgn-attach-link" navigate={~p"/pgn"} class="menu-item">
                <.icon name="pgn" />
                <span>{gettext("Attach or export PGN...")}</span>
              </.link>
            <% end %>
          </div>
        </details>
        <%!-- How the page looks and where else it can be seen: set once, then
        out of the way. --%>
        <details
          :if={@tile_count > 0 or match?([_one], @sections)}
          id="view-share"
          class="view-menu"
          phx-mounted={JS.ignore_attributes("open")}
          phx-click-away={JS.remove_attribute("open", to: "#view-share")}
          phx-window-keydown={JS.remove_attribute("open", to: "#view-share")}
          phx-key="Escape"
        >
          <summary class="btn small">
            <.icon name="share" /> {gettext("View and share")}
          </summary>

          <div class="view-panel">
            <div :if={@tile_count > 0} class="view-group">
              <span class="view-label">{gettext("Show the boards as")}</span>
              <div
                id="live-view"
                class="seg"
                role="group"
                aria-label={gettext("Show the boards as")}
                phx-hook=".ViewChoice"
              >
                <button
                  id="view-boards"
                  type="button"
                  phx-click="set_view"
                  phx-value-view="boards"
                  data-view="boards"
                  aria-pressed={to_string(shown_view(@view, @tile_count) == "boards")}
                >
                  <.icon name="grid" /> {gettext("Boards")}
                </button>

                <button
                  id="view-list"
                  type="button"
                  phx-click="set_view"
                  phx-value-view="list"
                  data-view="list"
                  aria-pressed={to_string(shown_view(@view, @tile_count) == "list")}
                >
                  <.icon name="list" /> {gettext("List")}
                </button>
              </div>
            </div>

            <div
              :if={@tile_count > 0 and shown_view(@view, @tile_count) == "boards"}
              class="view-group"
            >
              <span class="view-label">{gettext("Show on the tiles")}</span>
              <div
                id="live-pieces"
                class="seg"
                role="group"
                aria-label={gettext("Show on the tiles")}
                phx-hook=".PiecesChoice"
              >
                <button
                  id="pieces-game"
                  type="button"
                  phx-click="set_pieces"
                  phx-value-pieces="game"
                  data-pieces="game"
                  aria-pressed={to_string(@pieces == "game")}
                  title={gettext("The position of the game: the moves Alnasl is sure of")}
                >
                  {gettext("Game")}
                </button>

                <button
                  id="pieces-board"
                  type="button"
                  phx-click="set_pieces"
                  phx-value-pieces="board"
                  data-pieces="board"
                  aria-pressed={to_string(@pieces == "board")}
                  title={gettext("What every board reads right now, piece by piece")}
                >
                  {gettext("Board as it stands")}
                </button>
              </div>
            </div>

            <div :if={match?([_one], @sections)} class="view-group">
              <.refresh_pairings section={hd(@sections)} may_arbiter={@may_arbiter} />
              <.site_buttons section={hd(@sections)} shared={@shared} close="#view-share" />
            </div>
          </div>
        </details>

        <script :type={Phoenix.LiveView.ColocatedHook} name=".PiecesChoice">
          // The game or the board as it stands, remembered in this browser.
          const KEY = "alnasl-live-pieces"
          export default {
            mounted() {
              let stored = null
              try { stored = localStorage.getItem(KEY) } catch (_e) { stored = null }
              if (stored === "game" || stored === "board") this.pushEvent("set_pieces", {pieces: stored})

              this.el.addEventListener("click", (event) => {
                const button = event.target.closest("[data-pieces]")
                if (!button) return
                try { localStorage.setItem(KEY, button.dataset.pieces) } catch (_e) { /* not kept */ }
              })
            }
          }
        </script>

        <script :type={Phoenix.LiveView.ColocatedHook} name=".ViewChoice">
          // Tiles or a list, remembered in this browser. Storage may be
          // missing or refused (a private window): then the page decides.
          const KEY = "alnasl-live-view"
          export default {
            mounted() {
              let stored = null
              try { stored = localStorage.getItem(KEY) } catch (_e) { stored = null }
              if (stored === "boards" || stored === "list") this.pushEvent("set_view", {view: stored})

              this.el.addEventListener("click", (event) => {
                const button = event.target.closest("[data-view]")
                if (!button) return
                try { localStorage.setItem(KEY, button.dataset.view) } catch (_e) { /* not kept */ }
              })
            }
          }
        </script>
      </:actions>

      <WallComponents.wall
        :if={@wall?}
        sections={@sections}
        loose={@loose}
        filter={@wall_filter}
        board_from={@wall_from}
        board_to={@wall_to}
        board_search={@wall_search}
        mode={@wall_mode}
        names?={@wall_names?}
        cols={@wall_cols}
        debug?={@wall_debug? and @may_arbiter}
        may_arbiter={@may_arbiter}
      />

      <AttentionComponents.needs_you
        :if={@queue != []}
        items={@queue}
        now={@now}
        may_arbiter={@may_arbiter}
      />

      <p
        :if={
          @queue == [] and @tile_count > 0 and Enum.all?(@sections, &(&1.ready? or not &1.current?))
        }
        id="needs-nobody"
        class="note"
      >
        {gettext("No board needs you.")}
      </p>

      <%!-- Sector / table-range filter, player search, and bulk suggestion confirm --%>
      <% bulk_suggestions =
        uncontested_suggestions(@sections, @filter, @board_from, @board_to, @board_search) %>
      <div
        :if={@tile_count > 0}
        id="round-sector-bar"
        class="row wrap spread mb-3"
      >
        <form id="round-sector-form" phx-change="sector_filter" class="row wrap">
          <label for="round-board-from" class="note">{gettext("From board")}</label>
          <input
            id="round-board-from"
            type="number"
            min="1"
            max="9999"
            name="sector[from]"
            value={@board_from}
            placeholder="1"
            class="input num-m"
          />
          <label for="round-board-to" class="note">{gettext("To board")}</label>
          <input
            id="round-board-to"
            type="number"
            min="1"
            max="9999"
            name="sector[to]"
            value={@board_to}
            placeholder="999"
            class="input num-m"
          />
          <label for="round-board-search" class="sr-only">{gettext("Search player or board")}</label>
          <input
            id="round-board-search"
            type="search"
            name="sector[q]"
            value={@board_search}
            placeholder={gettext("Search player or board")}
            phx-debounce="200"
            class="input"
          />
          <.button
            :if={@board_from != nil or @board_to != nil or @board_search != ""}
            id="round-sector-clear"
            small
            type="button"
            variant="ghost"
            phx-click="clear_sector_filter"
          >
            {gettext("Clear")}
          </.button>
        </form>

        <.button
          :if={@may_arbiter and bulk_suggestions != []}
          id="bulk-confirm-suggestions"
          small
          variant="primary"
          phx-click="bulk_confirm_suggestions"
          data-confirm={
            ngettext(
              "Confirm %{count} uncontested suggested result in this view?",
              "Confirm %{count} uncontested suggested results in this view?",
              length(bulk_suggestions)
            )
          }
        >
          {ngettext(
            "Confirm %{count} suggested result",
            "Confirm %{count} suggested results",
            length(bulk_suggestions)
          )}
        </.button>
      </div>

      <%!-- With one tournament the filters stand right above its boards,
      under what it has to say; with several, above all of them. --%>
      <.filters
        :if={length(@sections) > 1 and @tile_count > 1}
        filter={@filter}
        groups={@groups}
      />

      <section
        :for={section <- @sections}
        id={sid("round-section", section.tid)}
        class="round-section"
        aria-label={section.title || gettext("The hall's own tournament")}
      >
        <header
          :if={length(@sections) > 1}
          id={sid("round-head", section.tid)}
          class="row spread round-head"
        >
          <h2>
            {section.title || gettext("The hall's own tournament")}
            <span class="note">{gettext("Round %{n}", n: section.round)}</span>
          </h2>

          <div class="row"><.section_actions section={section} may_arbiter={@may_arbiter} /></div>
        </header>

        <p
          :if={section.gone?}
          id={sid("round-gone", section.tid)}
          class="callout warn"
          role="status"
        >
          {gettext(
            "OpenPairings no longer lists this tournament for the connect code: it was removed, archived or taken out of its group there. Nothing is reported to it any more. Its boards keep running; remove the tournament in Setup when you are done with it."
          )}
        </p>

        <p
          :if={section.remote_round && section.current?}
          id={sid("round-behind", section.tid)}
          class="callout"
          role="status"
        >
          {gettext("OpenPairings is on round %{n}; the boards follow round %{here}.",
            n: section.remote_round,
            here: section.round
          )}
          <.button
            :if={@may_arbiter}
            id={sid("follow", section.tid)}
            small
            phx-click="follow"
            phx-value-t={section.tid}
          >
            {gettext("Follow round %{n}", n: section.remote_round)}
          </.button>
        </p>

        <div class="round-toolbar">
          <div class="round-toolbar-left">
            <.filters
              :if={length(@sections) == 1 and @tile_count > 1}
              filter={@filter}
              groups={@groups}
            />

            <.link
              :if={section.has_boards? and section.current?}
              id={sid("round-ready", section.tid)}
              navigate={
                if section.not_ready_kind == :no_table, do: ~p"/boards/number", else: ~p"/boards"
              }
              class="row tight"
            >
              <.badge :if={section.ready?} tone="ok" icon="ok">
                {gettext("Ready for round %{n}", n: section.round)}
              </.badge>

              <.badge
                :if={!section.ready? and section.not_ready_kind == :no_table}
                tone="warn"
                icon="warning"
              >
                {ngettext(
                  "%{count} board has no table number: number it",
                  "%{count} boards have no table number: number them",
                  section.not_ready
                )}
              </.badge>

              <.badge
                :if={!section.ready? and section.not_ready_kind != :no_table}
                tone="warn"
                icon="warning"
              >
                {ngettext(
                  "Round %{n}: %{count} thing to look at",
                  "Round %{n}: %{count} things to look at",
                  section.not_ready,
                  n: section.round
                )}
              </.badge>
            </.link>

            <.badge
              :if={section.flagged > 0}
              id={sid("round-flagged", section.tid)}
              tone="bad"
              icon="warning"
            >
              {gettext("%{count} board(s): pairing changed", count: section.flagged)}
            </.badge>

            <span :if={section.time_control} id={sid("round-tc", section.tid)} class="note">
              {section.time_control}
            </span>

            <span
              :if={section.unplaced > 0 and section.tiles != []}
              id={sid("round-unplaced", section.tid)}
              class="note"
            >
              {ngettext(
                "%{count} pairing without a board here",
                "%{count} pairings without a board here",
                section.unplaced
              )}
            </span>

            <span
              :if={section.site.why}
              id={sid("site-none", section.tid)}
              class="note"
            >
              {no_site_reason(section.site.why)}
            </span>

            <div
              :if={section.tiles != []}
              id={sid("round-summary", section.tid)}
              class="summary"
              aria-label={gettext("Boards by state")}
            >
              <span
                :for={
                  state <- [
                    :out_of_sync,
                    :wrong_start,
                    :no_signal,
                    :clock_alarm,
                    :clock_lost,
                    :recovered,
                    :live,
                    :settling,
                    :waiting_start,
                    :finished,
                    :unlinked
                  ]
                }
                :if={section.counts[state]}
                class="row tight"
              >
                <b>{section.counts[state]}</b><.state state={state} />
              </span>
            </div>
          </div>

          <div class="round-toolbar-right">
            <.site_buttons :if={length(@sections) > 1} section={section} shared={@shared} />
            <.section_actions
              :if={length(@sections) == 1}
              section={section}
              may_arbiter={@may_arbiter}
              refresh?={false}
            />
          </div>
        </div>

        <.pairing_changes
          :if={section.changes != []}
          section={section}
          may_arbiter={@may_arbiter}
        />

        <div
          :if={section.current? and (section.clockless != [] or section.no_clock?)}
          id={sid("no-clock", section.tid)}
          class={["callout", (section.clockless != [] and not section.no_clock?) && "warn"]}
          role="status"
        >
          <p>
            <b :if={section.clockless != []}>
              {ngettext(
                "Board %{boards} has no clock.",
                "Boards %{boards} have no clock.",
                length(section.clockless),
                boards: Enum.join(section.clockless, ", ")
              )}
            </b>
            <%= cond do %>
              <% section.round_start -> %>
                {gettext(
                  "Without a clock, their games start at %{time}: the round's start time in OpenPairings.",
                  time: Calendar.strftime(section.round_start, "%H:%M")
                )}
              <% true -> %>
                {gettext(
                  "OpenPairings gives no start time for this round: without a clock, their games start as soon as this is on."
                )}
            <% end %>
          </p>

          <.button
            :if={@may_arbiter}
            id={sid("no-clock-toggle", section.tid)}
            small
            variant={if !section.no_clock?, do: "primary"}
            phx-click="no_clock"
            phx-value-t={section.tid}
            phx-value-on={to_string(!section.no_clock?)}
            aria-pressed={to_string(section.no_clock?)}
          >
            {if section.no_clock?,
              do: gettext("Playing without a clock - wait for a clock instead"),
              else: gettext("Play without a clock")}
          </.button>
        </div>

        <div
          :if={@shared && @shared.tid == section.tid}
          id={sid("share-panel", section.tid)}
          class="share-panel"
        >
          <.qr_code id={sid("site-qr-code", section.tid)} text={@shared.url} code={@shared.qr} />
          <div class="stack">
            <p class="note">
              {gettext("The live page on the results site: point a phone at the code.")}
            </p>

            <p id={sid("site-qr-url", section.tid)} class="note mono">{@shared.url}</p>

            <.button id={sid("share-close", section.tid)} small phx-click="unshare">
              {gettext("Close")}
            </.button>
          </div>
        </div>

        <div :if={section.tiles == []} id={sid("round-empty", section.tid)} class="panel">
          <div class="empty">
            <b>{gettext("No boards in round %{n} yet", n: section.round)}</b>
            <%= cond do %>
              <% section.unplaced > 0 -> %>
                <p>
                  {gettext(
                    "The pairings of this round have no board here yet. Link a board to a board number, or attach a game from a PGN."
                  )}
                </p>

                <.button
                  id={sid("empty-boards", section.tid)}
                  navigate={~p"/boards"}
                  variant="primary"
                >{gettext("Go to Boards")}</.button>
              <% section.linked? -> %>
                <p>
                  {gettext(
                    "OpenPairings has not paired this round, or Alnasl has not heard of it yet. The boards appear here by themselves when it is."
                  )}
                </p>
              <% @configured? or section.has_boards? -> %>
                <p>
                  {gettext("Link a board to a board number, or attach a game from a PGN.")}
                </p>

                <.button
                  id={sid("empty-boards", section.tid)}
                  navigate={~p"/boards"}
                  variant="primary"
                >{gettext("Go to Boards")}</.button>
              <% true -> %>
                <p>
                  {gettext(
                    "Tell Alnasl which tournament it works for first: a connect code from OpenPairings, or a results page."
                  )}
                </p>

                <.button
                  id={sid("empty-setup", section.tid)}
                  navigate={~p"/setup/connections"}
                  variant="primary"
                >{gettext("Go to Setup")}</.button>
            <% end %>
          </div>
        </div>

        <div
          :if={
            visible(section.tiles, @filter, @board_from, @board_to, @board_search) != [] and
              shown_view(@view, @tile_count) == "list"
          }
          id={sid("board-list-wrap", section.tid)}
          class="table-wrap"
        >
          <table id={sid("board-list", section.tid)} class="board-list">
            <thead>
              <tr>
                <th scope="col">{gettext("Board")}</th>

                <th scope="col">{gettext("Players")}</th>

                <th scope="col">{gettext("Last move")}</th>

                <th scope="col">{gettext("Clock")}</th>

                <th scope="col">{gettext("State")}</th>
              </tr>
            </thead>

            <tbody>
              <.live_component
                :for={tile <- visible(section.tiles, @filter, @board_from, @board_to, @board_search)}
                module={AlnaslWeb.RoundTile}
                id={"row-c-#{tile.dom}"}
                row?={true}
                tile={tile}
                ctx={section.ctx}
              />
            </tbody>
          </table>
        </div>

        <div
          :if={
            visible(section.tiles, @filter, @board_from, @board_to, @board_search) != [] and
              section.matches == nil and
              shown_view(@view, @tile_count) == "boards"
          }
          id={sid("tiles", section.tid)}
          class={[
            "tiles",
            length(section.tiles) <= 4 && "few",
            length(section.tiles) > 12 && "many"
          ]}
        >
          <.live_component
            :for={tile <- visible(section.tiles, @filter, @board_from, @board_to, @board_search)}
            module={AlnaslWeb.RoundTile}
            id={"tile-c-#{tile.dom}"}
            tile={tile}
            ctx={section.ctx}
            many?={@many?}
            as_read?={@pieces == "board"}
          />
        </div>
        <%!-- A team event: the boards under their match, in the match's board order. --%>
        <div
          :if={
            section.tiles != [] and section.matches != nil and
              shown_view(@view, @tile_count) == "boards"
          }
          id={sid("matches", section.tid)}
        >
          <section
            :for={group <- section.matches}
            :if={visible(group.tiles, @filter, @board_from, @board_to, @board_search) != []}
            id={sid("match", section.tid) <> "-#{group.key}"}
            class="match-group"
            aria-label={match_title(group.match)}
          >
            <h3 class="match-head">
              <span id={sid("match-title", section.tid) <> "-#{group.key}"}>
                {match_title(group.match)}
              </span>

              <span
                :if={group.score}
                id={sid("match-score", section.tid) <> "-#{group.key}"}
                class="match-score"
                title={
                  gettext(
                    "What the boards saw finish. The match's score is the arbiter's, in OpenPairings."
                  )
                }
              >
                {gettext("As the boards saw it: %{a} - %{b}",
                  a: points(group.score.a),
                  b: points(group.score.b)
                )}
                <span class="note">
                  {gettext("(%{done} of %{of} finished)",
                    done: group.score.done,
                    of: group.score.of
                  )}
                </span>
              </span>
            </h3>

            <div class={["tiles", length(group.tiles) <= 4 && "few"]}>
              <.live_component
                :for={tile <- visible(group.tiles, @filter, @board_from, @board_to, @board_search)}
                module={AlnaslWeb.RoundTile}
                id={"tile-c-#{tile.dom}"}
                tile={tile}
                ctx={section.ctx}
                many?={@many?}
                as_read?={@pieces == "board"}
              />
            </div>
          </section>
        </div>
      </section>

      <div :if={@sections == []} id="live-empty" class="panel">
        <div class="empty">
          <b>{gettext("Nothing is on the boards here yet")}</b>
          <p>
            {gettext("Link a board to a board number, or attach a game from a PGN.")}
          </p>

          <.button id="live-empty-boards" navigate={~p"/boards"} variant="primary">
            {gettext("Go to Boards")}
          </.button>
        </div>
      </div>

      <p :if={@not_here > 0} id="not-on-the-boards" class="note">
        {ngettext(
          "%{count} more tournament is not on the boards here.",
          "%{count} more tournaments are not on the boards here.",
          @not_here
        )}
        <.link id="not-on-the-boards-setup" navigate={~p"/setup/tournaments"}>{gettext("Setup")}</.link>
      </p>
    </Layouts.app>
    """
  end

  # All the boards, or one group of them, each with how many it holds.
  attr :filter, :string, required: true
  attr :groups, :map, required: true

  defp filters(assigns) do
    ~H"""
    <div id="live-filter" class="filters" role="group" aria-label={gettext("Which boards")}>
      <button
        :for={
          {show, label} <- [
            {"all", gettext("All")},
            {"needs", gettext("Needs you")},
            {"playing", gettext("Playing")},
            {"finished", gettext("Finished")}
          ]
        }
        id={"show-#{show}"}
        type="button"
        phx-click="filter"
        phx-value-show={show}
        aria-pressed={to_string(@filter == show)}
      >
        {label} <span class="count">{@groups[show]}</span>
      </button>
    </div>

    <p :if={@groups[@filter] == 0} id="filter-empty" class="note">
      {gettext("No board in this group right now.")}
    </p>
    """
  end

  # The rounds of one tournament, "ask the pairing program now" and "start
  # the next round": at the top of the page when it shows one tournament,
  # in each tournament's own heading when it shows several.
  attr :section, :map, required: true
  attr :may_arbiter, :boolean, default: false

  attr :refresh?, :boolean,
    default: true,
    doc: "with \"ask now\": false where the page keeps it elsewhere"

  defp section_actions(assigns) do
    ~H"""
    <div :if={length(@section.rounds) > 1} class="seg" role="group" aria-label={gettext("Rounds")}>
      <.link
        :for={n <- @section.rounds}
        id={sid("round", @section.tid) <> "-#{n}"}
        patch={Scope.round_path(@section.tid, n)}
        aria-current={to_string(n == @section.round)}
      >
        {n}
      </.link>
    </div>

    <.refresh_pairings :if={@refresh?} section={@section} may_arbiter={@may_arbiter} />
    <span
      :if={@section.waiting?}
      id={sid("waiting-for-pairing", @section.tid)}
      class="state waiting-pairing"
      role="status"
    >
      <.icon name="waiting" /> {gettext(
        "Waiting for OpenPairings to pair round %{n} - the boards switch by themselves when it does.",
        n: @section.round + 1
      )}
    </span>

    <details
      :if={@may_arbiter and not @section.waiting? and still_playing?(@section)}
      id={sid("next-round-menu", @section.tid)}
      class="next-round-menu"
      phx-mounted={JS.ignore_attributes("open")}
    >
      <summary class="btn small ghost">
        {gettext("Round %{n} is still playing", n: @section.round)}
      </summary>
      <.next_round_button section={@section} />
    </details>
    <.next_round_button
      :if={@may_arbiter and not @section.waiting? and not still_playing?(@section)}
      section={@section}
      primary
    />
    """
  end

  # Games of the shown round that are not over yet. While there are any, moving
  # the boards on is a step one takes on purpose, not the first button there is.
  defp still_playing?(%{current?: true, tiles: tiles}),
    do: Enum.any?(tiles, &(&1.state not in [:finished, :unlinked]))

  defp still_playing?(_section), do: false

  attr :section, :map, required: true
  attr :primary, :boolean, default: false

  defp next_round_button(assigns) do
    ~H"""
    <.button
      id={sid("next-round", @section.tid)}
      variant={if @primary, do: "primary"}
      small
      phx-click="next_round"
      phx-value-t={@section.tid}
      phx-value-n={@section.round + 1}
      phx-value-at={@section.boards_round}
      data-confirm={
        if @section.linked?,
          do:
            gettext(
              "Move this tournament's boards to round %{n} by hand? Normally Alnasl does this by itself when OpenPairings pairs the round. The games of this round stay as they are.",
              n: @section.round + 1
            ),
          else:
            gettext(
              "Move every linked board to round %{n}? The games of this round stay as they are.",
              n: @section.round + 1
            )
      }
    >
      {gettext("Start round %{n}", n: @section.round + 1)}
    </.button>
    """
  end

  attr :section, :map, required: true
  attr :may_arbiter, :boolean, default: false

  defp refresh_pairings(assigns) do
    ~H"""
    <.button
      :if={@may_arbiter and (@section.linked? and not @section.gone?)}
      id={sid("refresh-pairings", @section.tid)}
      small
      phx-click="refresh"
      phx-value-t={@section.tid}
    >{gettext("Ask OpenPairings now")}</.button>
    """
  end

  # Pairings changed under begun games: one bar for the lot. What changes
  # stands on the bar, board by board, before anybody presses anything.
  attr :section, :map, required: true
  attr :may_arbiter, :boolean, default: false

  defp pairing_changes(assigns) do
    assigns = assign(assigns, :adoptable, Enum.count(assigns.section.changes, & &1.adoptable?))

    ~H"""
    <div id={sid("pairing-changes", @section.tid)} class="callout bad" role="status">
      <p>
        <b>{gettext("Pairing changed in OpenPairings")}</b>
        {gettext(
          "Accepting keeps the moves and gives each game the names of the pairing as it is now - a colour switch, a corrected name. A board whose game is no longer in the pairing stays for you, on its own page."
        )}
      </p>

      <ul id={sid("pairing-changes-list", @section.tid)} class="pairing-changes">
        <li
          :for={change <- @section.changes}
          id={sid("pairing-change-#{change.board_no}", @section.tid)}
          class={[!change.adoptable? && "gone"]}
        >
          <b>{gettext("Table %{n}", n: change.board_no)}</b>
          <span>{pair_names(change.was)}</span>
          <.icon name="arrow" />
          <%= if change.adoptable? do %>
            <span>{pair_names(change.now)}</span>
          <% else %>
            <span class="note">{gettext("no game there any more - settle it on the board")}</span>
          <% end %>
        </li>
      </ul>

      <.button
        :if={@may_arbiter and @adoptable > 0}
        id={sid("adopt-all-pairings", @section.tid)}
        small
        variant="primary"
        phx-click="adopt_all_pairings"
        phx-value-t={@section.tid}
        data-confirm={
          ngettext(
            "Keep the moves of %{count} game and give it the names of its new pairing, as listed?",
            "Keep the moves of %{count} games and give them the names of their new pairings, as listed?",
            @adoptable
          )
        }
      >{gettext("Accept all new pairings")}</.button>
    </div>
    """
  end

  defp pair_names({white, black}),
    do: "#{white || gettext("unknown")} - #{black || gettext("unknown")}"

  defp pair_names(nil), do: gettext("unknown")

  # A tournament on the results site: open it, or show its QR code.
  attr :section, :map, required: true
  attr :shared, :map, default: nil
  attr :close, :string, default: nil, doc: "a menu to shut when the code is asked for"

  defp site_buttons(assigns) do
    ~H"""
    <.button
      :if={@section.site.round_url}
      id={sid("site-open", @section.tid)}
      small
      icon="external"
      href={@section.site.round_url}
      target="_blank"
      rel="noopener"
    >
      {gettext("Open the results site")}
    </.button>

    <.button
      :if={@section.site.live}
      id={sid("share", @section.tid)}
      small
      icon="share"
      phx-click={share_click(@close)}
      phx-value-t={@section.tid}
      aria-expanded={to_string(@shared != nil and @shared.tid == @section.tid)}
    >
      {gettext("Share")}
    </.button>
    """
  end

  defp share_click(nil), do: JS.push("share")
  defp share_click(menu), do: JS.remove_attribute("open", to: menu) |> JS.push("share")

  # Tiles or a list: what this browser chose, else the list from
  # @list_from tiles on - a hall of forty boards does not fit in tiles.
  defp shown_view(view, _count) when view in ["boards", "list"], do: view
  defp shown_view(_none, count) when count >= @list_from, do: "list"
  defp shown_view(_none, _count), do: "boards"

  # One board as a row of the list: table, players, last move, clock, state.
  # The board number opens the board's page, as a tile does. The row itself
  # is `AlnaslWeb.RoundTile`'s, which holds these cells.
  attr :tile, :map, required: true
  attr :ctx, :map, required: true

  @doc false
  def row_cells(assigns) do
    ~H"""
    <td class="row-board">
      <.link
        id={"row-link-#{@tile.dom}"}
        navigate={Scope.game_path(@ctx.tid, @ctx.round, @tile.no)}
        aria-label={
          gettext("Board %{n}: %{state}", n: @tile.no, state: state_word(shown_state(@tile)))
        }
      >
        {@tile.no}
      </.link>
      <span :if={@tile.label} class="note">{gettext("table %{label}", label: @tile.label)}</span>
      <span :if={@tile.match} class="note">
        {gettext("match %{match}, board %{place}",
          match: @tile.match.number,
          place: @tile.match.board
        )}
      </span>
    </td>

    <td class="row-players">
      <span class="row-player">
        <span class="dot white"></span>{@tile.white || gettext("White")}
      </span>

      <span class="row-player">
        <span class="dot black"></span>{@tile.black || gettext("Black")}
      </span>
    </td>

    <td class="row-move">
      <%= cond do %>
        <% @tile.result -> %>
          <b>{@tile.result}</b>
        <% @tile.last_san -> %>
          {div(@tile.count + 1, 2)}{if rem(@tile.count, 2) == 1, do: ".", else: "..."}
          <.figurine san={@tile.last_san} />
        <% true -> %>
          <span class="note">{gettext("No moves")}</span>
      <% end %>
    </td>

    <td class="row-clock">
      <%= if @tile.clock do %>
        <.clock
          id={"row-clock-#{@tile.dom}-white"}
          ms={@tile.clock.white_ms}
          running={@tile.clock.running == :white}
        />
        <.clock
          id={"row-clock-#{@tile.dom}-black"}
          ms={@tile.clock.black_ms}
          running={@tile.clock.running == :black}
        />
      <% else %>
        <span class="note">-</span>
      <% end %>
    </td>

    <td class="row-state">
      <.state state={shown_state(@tile)} />
      <span :if={@tile.alarm} id={"row-alarm-#{@tile.dom}"} class="note">{@tile.alarm}</span>
      <span :if={@tile.pairing_flag} class="note">
        {gettext("Pairing changed in OpenPairings")}
      </span>
    </td>
    """
  end

  # The frame of a tile that needs somebody, as loud as the worst of it.
  defp need_class(%{needs: []}), do: nil
  defp need_class(%{needs: [kind | _]}), do: "need-#{Attention.level(kind)}"

  defp shown_state(%{wrong_start: [_ | _]}), do: :wrong_start
  defp shown_state(tile), do: tile.state

  # A wrong starting position is shown as the board reads, whatever the view.
  defp show_raw?(tile, as_read?), do: tile.raw != nil and (as_read? or tile.wrong_start != [])

  # One board of the round: the tile, its menu, and what stays on the box.
  # Inside the wrapper that `AlnaslWeb.RoundTile` draws around it.
  attr :tile, :map, required: true
  attr :ctx, :map, required: true, doc: "the section's `ctx`: what a tile needs of it"
  attr :many?, :boolean, default: false
  attr :as_read?, :boolean, default: false, doc: "the board as it stands, not the game"

  @doc false
  def tile_body(assigns) do
    ~H"""
    <.link
      id={"tile-#{@tile.dom}"}
      navigate={Scope.game_path(@ctx.tid, @ctx.round, @tile.no)}
      class={[
        "tile",
        tone(shown_state(@tile)),
        need_class(@tile),
        @tile.pairing_flag && "flagged"
      ]}
      aria-label={gettext("Board %{n}: %{state}", n: @tile.no, state: state_word(shown_state(@tile)))}
    >
      <div class="tile-head">
        <span class="tile-no">{@tile.no}</span>
        <span
          :if={@many? and @ctx.title}
          id={"tile-tournament-#{@tile.dom}"}
          class="flag plain"
        >{@ctx.title}</span>
        <span :if={@tile.label} id={"tile-label-#{@tile.dom}"} class="flag plain">
          {gettext("table %{label}", label: @tile.label)}
        </span>

        <span :if={@tile.match} id={"tile-match-#{@tile.dom}"} class="flag plain">
          {gettext("match %{match}, board %{place}",
            match: @tile.match.number,
            place: @tile.match.board
          )}
        </span>
        <span :if={@tile.paused} class="flag plain">{gettext("Not sending")}</span>
        <span
          :if={@tile.stays_home?}
          id={"tile-local-flag-#{@tile.dom}"}
          class="flag"
        >{gettext("Stays in Alnasl")}</span>
        <span :if={@tile.warning} class="flag">{gettext("Move missing?")}</span>
        <span
          :for={square <- @tile.dead}
          id={"tile-dead-#{@tile.dom}-#{square}"}
          class="flag"
        >{AlnaslWeb.Words.dead(square)}</span>
        <span
          :for={{square, _piece} = ghost <- @tile.phantoms}
          id={"tile-ghost-#{@tile.dom}-#{square}"}
          class="flag"
        >{AlnaslWeb.Words.phantom(ghost)}</span>
        <span
          :for={{square, _piece, _read} = entry <- @tile.confused}
          id={"tile-confused-#{@tile.dom}-#{square}"}
          class="flag plain"
        >{AlnaslWeb.Words.confused(entry)}</span>
        <span
          :for={piece <- @tile.missing}
          id={"tile-missing-#{@tile.dom}-#{piece.square}"}
          class={["flag", piece.ack && "plain"]}
        >{AlnaslWeb.Words.missing(piece)}</span>
        <span :for={piece <- @tile.unseen} id={"tile-unseen-#{@tile.dom}"} class="flag">{AlnaslWeb.Words.unseen(
          piece
        )}</span> <.state state={shown_state(@tile)} />
      </div>

      <%!-- Worst first: a tile shows one of these lines (app.css), the queue
      above says how many things there are. --%>
      <div :if={@tile.alarm} id={"tile-alarm-#{@tile.dom}"} class="tile-note tile-alarm">
        <.icon name="error" />{@tile.alarm}
      </div>

      <div
        :if={@tile.wrong_start != []}
        id={"tile-wrong-start-#{@tile.dom}"}
        class="tile-note"
      >
        <.icon name="warning" />{AttentionComponents.problems(@tile.wrong_start)}
      </div>

      <div :if={@tile.pairing_flag} id={"tile-pairing-#{@tile.dom}"} class="tile-note">
        <.icon name="warning" />{gettext("Pairing changed in OpenPairings")}
      </div>

      <div :if={@tile.draft?} id={"tile-draft-#{@tile.dom}"} class="tile-note">
        <.icon name="warning" />{gettext("The board remembers it differently")}
      </div>

      <div
        :if={@ctx.outside not in [nil, ""] and @tile.board_name}
        id={"tile-outside-#{@tile.dom}"}
        class="tile-note"
      >
        <.icon name="warning" />{gettext("Not playing in %{tournament}",
          tournament: @ctx.outside
        )}
      </div>

      <div :if={@tile.without_clock?} id={"tile-no-clock-#{@tile.dom}"} class="tile-note">
        <.icon name="waiting" />{gettext("Playing without a clock")}
      </div>

      <div :if={@tile.reconstructed + @tile.guessed > 0} class="tile-marks">
        <span :if={@tile.guessed > 0} id={"tile-guessed-#{@tile.dom}"} class="flag guess">
          {AlnaslWeb.Words.marks(:guessed, @tile.guessed)}
        </span>

        <span
          :if={@tile.reconstructed > 0}
          id={"tile-reconstructed-#{@tile.dom}"}
          class="flag rec"
        >
          {AlnaslWeb.Words.marks(:recovered, @tile.reconstructed)}
        </span>
      </div>

      <div class="side">
        <span class="dot black"></span>
        <span
          id={"tile-black-#{@tile.dom}"}
          class="name"
          title={@tile.black_team && "#{@tile.black} (#{@tile.black_team})"}
        >
          {@tile.black || gettext("Black")}
          <span :if={@tile.black_rating} class="rating">{@tile.black_rating}</span>
          <span
            :if={@tile.black_team}
            id={"tile-black-team-#{@tile.dom}"}
            class="team"
          >{@tile.black_team}</span>
        </span>

        <.clock
          :if={@tile.clock}
          id={"tile-clock-#{@tile.dom}-black"}
          ms={@tile.clock.black_ms}
          running={@tile.clock.running == :black}
        />
      </div>

      <div class="tile-board">
        <.board
          :if={!show_raw?(@tile, @as_read?)}
          position={@tile.position}
          last={@tile.last}
          label={gettext("Position on board %{n}", n: @tile.no)}
        />
        <div :if={show_raw?(@tile, @as_read?)} id={"tile-raw-#{@tile.dom}"} class="tile-raw">
          <.board
            position={@tile.raw}
            diff={@tile.raw_diff}
            label={gettext("Board %{n} as it stands", n: @tile.no)}
          />
        </div>
      </div>

      <div class="side">
        <span class="dot white"></span>
        <span
          id={"tile-white-#{@tile.dom}"}
          class="name"
          title={@tile.white_team && "#{@tile.white} (#{@tile.white_team})"}
        >
          {@tile.white || gettext("White")}
          <span :if={@tile.white_rating} class="rating">{@tile.white_rating}</span>
          <span
            :if={@tile.white_team}
            id={"tile-white-team-#{@tile.dom}"}
            class="team"
          >{@tile.white_team}</span>
        </span>

        <.clock
          :if={@tile.clock}
          id={"tile-clock-#{@tile.dom}-white"}
          ms={@tile.clock.white_ms}
          running={@tile.clock.running == :white}
        />
      </div>

      <div class="tile-foot">
        <%= cond do %>
          <% @tile.result -> %>
            <span class="last">{@tile.result}</span>
          <% @tile.last_san -> %>
            <span>{div(@tile.count + 1, 2)}{if rem(@tile.count, 2) == 1, do: ".", else: "..."}</span>
            <span class="last"><.figurine san={@tile.last_san} /></span>
          <% true -> %>
            <span>{gettext("No moves")}</span>
        <% end %>

        <span :if={@tile.suggestion && !@tile.result} class="flag">{gettext("Result? %{r}",
          r: @tile.suggestion
        )}</span>
        <span
          :if={@tile.board_name}
          id={"tile-sticker-#{@tile.dom}"}
          class="right"
          title={@tile.board_name}
        >{@tile.sticker}</span>
      </div>
    </.link>

    <details
      :if={@ctx.arbiter? and (@tile.state != :unlinked or @tile.count > 0)}
      id={"tile-menu-#{@tile.dom}"}
      class="tile-menu"
      phx-mounted={JS.ignore_attributes("open")}
    >
      <summary>
        {if @tile.finished?, do: gettext("Next game"), else: gettext("Enter the result")}
      </summary>

      <div class="row">
        <.button
          :for={result <- ["1-0", "1/2-1/2", "0-1"]}
          :if={!@tile.finished?}
          id={"tile-result-#{@tile.dom}-#{String.replace(result, "/", "")}"}
          small
          phx-click="result"
          phx-value-t={@ctx.tid}
          phx-value-board={@tile.no}
          phx-value-result={result}
        >{result}</.button>
        <.button
          :if={!@tile.finished?}
          id={"tile-result-#{@tile.dom}-none"}
          small
          phx-click="result"
          phx-value-t={@ctx.tid}
          phx-value-board={@tile.no}
          phx-value-result="*"
          data-confirm={gettext("Close this game without a result?")}
        >{gettext("No result")}</.button>
        <.button
          id={"tile-new-game-#{@tile.dom}"}
          small
          variant={if @tile.finished? and @tile.new_kind == :replace, do: "primary"}
          phx-click="new_game"
          phx-value-t={@ctx.tid}
          phx-value-board={@tile.no}
          phx-value-kind={@tile.new_kind}
          data-confirm={Words.new_game_confirm(@tile.new_kind, @tile.finished?)}
        >
          {if @tile.new_kind == :replace,
            do: gettext("New game"),
            else: gettext("An extra game: it stays in Alnasl")}
        </.button>

        <.button
          :if={@tile.new_kind == :extra and @tile.paired?}
          id={"tile-new-game-replace-#{@tile.dom}"}
          small
          phx-click="new_game"
          phx-value-t={@ctx.tid}
          phx-value-board={@tile.no}
          phx-value-kind="replace"
          data-confirm={Words.new_game_confirm(:replace_decided, @tile.finished?)}
        >{gettext("It replaces the game of the pairing")}</.button>
      </div>
    </details>

    <div
      :if={@ctx.site? && @tile.site_url}
      id={"tile-site-#{@tile.dom}"}
      class="tile-site"
    >
      <.site_link id={"tile-site-link-#{@tile.dom}"} href={@tile.site_url}>
        {gettext("Live page")}
      </.site_link>
    </div>

    <div :if={@tile.stays_home?} id={"tile-local-#{@tile.dom}"} class="tile-local">
      <span>
        {gettext("This game stays in Alnasl: it is game %{n} on this board.",
          n: @tile.game_no
        )}
      </span>

      <.button
        :if={@ctx.arbiter?}
        id={"tile-send-this-#{@tile.dom}"}
        small
        phx-click="send_this"
        phx-value-t={@ctx.tid}
        phx-value-board={@tile.no}
        data-confirm={Words.send_this_confirm()}
      >{gettext("Send this one instead")}</.button>
    </div>
    """
  end
end
