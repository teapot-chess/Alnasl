defmodule Alnasl.HallPlay do
  @moduledoc """
  One hall plays one tournament, or one group of them - the Open and the
  under-twelves of one OpenPairings group - and never two that have nothing
  to do with each other. Separate events on one server each have a hall of
  their own (`Alnasl.Halls`). The hall's own local tournament is where idle
  boards wait, not a tenant: none of this is about it.

  ## What is one group

  The board link names no group in a tournament's document, and an
  account's listing names none at all (`docs/board-link-api.md` in
  OpenPairings). What the box can tell is the code that brought it:

    * a **tournament code** reaches one tournament, a **group code** one
      group: every tournament a code of either kind lists is one group with
      the others it lists (`unit/1` is the code);
    * an **account code** (or a code of a kind the box does not know) lists
      whatever the account may edit: nothing there says which belong
      together. The arbiter chooses, and what they tick is the group;
    * two codes are two groups, even when the arbiter knows the two
      tournaments are one event: nothing in the data says so. The group's
      own code brings them together.

  ## What happens

  Something arriving in a hall that plays something else is set aside there
  at once (`arrived/2`) and waits for the arbiter (`waiting/1`): "This hall
  is playing X. Replace it with Y?" Nothing else changes until they say so
  (`play/3`). A tournament that arrives later through an account code is
  never played by itself; one that arrives later through a group code joins
  the group, as the contract says it does.

  Replacing (`play/3`) sets aside what the hall played (`set_aside_note`
  "replaced"), and its boards there move to the new one, a table to the
  board it stands for there. A board with a game under way is not moved
  without being told what the moves are (`carry:`, as
  `Alnasl.Tables.assign_carry/3`). Nothing is deleted: the games, the PGN
  files, the recordings and what waits in the outbox stay the old one's,
  and its pairing program goes on being asked. Setup lists what is set
  aside, and plays it again the same way.

  ## Halls from before

  `tidy/0`, at start-up, once: a hall that plays two groups or more keeps
  the one its boards are on (most boards on a game, then most boards) and
  sets the others aside (`"upgrade"`). A hall with a game under way in one
  that would go is left for the next start, so no move is relabelled.
  """

  import Ecto.Query, only: [from: 2]

  alias Alnasl.{Boards, Halls, Log, Placements, Repo, Settings, Tables, Tournaments}
  alias Alnasl.Tournaments.{Link, Placement, Tournament}

  @group_kinds ["tournament", "group"]
  @tidy_key "hall_play_tidy"

  # --- groups --------------------------------------------------------------------

  @doc """
  The group a tournament belongs to, as far as the box can tell: the code it
  is asked through (`{:link, id}`; `{:link, nil}` for the rows a takeover
  wrote, which came from one hall). `nil` for the box's own tournaments.
  """
  def unit(%Tournament{kind: "linked", link_id: id}), do: {:link, id}
  def unit(_other), do: nil

  @doc "Does the code say its tournaments are one group (a tournament code or a group code)?"
  def group_link?(%Link{kind: kind}), do: kind in @group_kinds
  def group_link?(_other), do: false

  # --- what a hall plays ------------------------------------------------------------

  @doc """
  The linked tournaments hall `hall_id` plays: placed there, not set aside,
  and still listed (or listed no longer, with a board of the hall on it).
  """
  def playing(hall_id) do
    hall_id = hall_id || Halls.own_id()
    index = Placements.index()

    on_boards =
      for b <- Boards.list(), Halls.of(b) == hall_id, into: MapSet.new(), do: b.tournament_id

    Enum.filter(Tournaments.list(), fn t ->
      t.kind == "linked" and hall_id in Placements.playing_halls_of(t, index) and
        (not t.gone or MapSet.member?(on_boards, t.id))
    end)
  end

  @doc """
  What hall `hall_id` plays that is not of the groups of `tournaments`:
  what playing them there would replace. `[]` - nothing to ask.
  """
  def conflict(hall_id, tournaments) do
    tournaments = Enum.filter(tournaments, &match?(%Tournament{kind: "linked"}, &1))
    conflict_of(hall_id, tournaments)
  end

  # The box's own tournaments replace nothing.
  defp conflict_of(_hall_id, []), do: []

  defp conflict_of(hall_id, tournaments) do
    units = tournaments |> Enum.map(&unit/1) |> MapSet.new()
    ids = MapSet.new(tournaments, & &1.id)

    hall_id
    |> playing()
    |> Enum.reject(&(MapSet.member?(ids, &1.id) or MapSet.member?(units, unit(&1))))
  end

  @doc """
  The tournaments set aside in hall `hall_id`: `[%{tournament, note, at}]`,
  most recent first. `note` is why: `"new"` (arrived while the hall played
  something else, waiting for an answer), `"declined"`, `"replaced"` or
  `"upgrade"`.
  """
  def aside(hall_id) do
    hall_id = hall_id || Halls.own_id()

    Repo.all(
      from p in Placement,
        where: p.hall_id == ^hall_id and not is_nil(p.set_aside_at),
        order_by: [desc: p.set_aside_at, desc: p.id]
    )
    |> Enum.flat_map(fn p ->
      case Tournaments.get(p.tournament_id) do
        %Tournament{} = t -> [%{tournament: t, note: p.set_aside_note, at: p.set_aside_at}]
        nil -> []
      end
    end)
  end

  @doc """
  What waits for the arbiter in hall `hall_id`, a code at a time:
  `[%{link, tournaments, choose?, playing}]`. `choose?` - the code does not
  say they are one group, and there are several: the arbiter ticks which.
  `playing` is what the hall plays now (what an answer would replace).
  """
  def waiting(hall_id) do
    new =
      for %{note: "new", tournament: %{gone: false} = t} <- aside(hall_id), do: t

    if new == [] do
      []
    else
      playing = playing(hall_id)

      new
      |> Enum.sort_by(& &1.id)
      |> Enum.group_by(& &1.link_id)
      |> Enum.sort_by(fn {_link, ts} -> hd(ts).id end)
      |> Enum.map(fn {link_id, ts} ->
        link = Tournaments.get_link(link_id)

        %{
          link: link,
          tournaments: ts,
          choose?: not group_link?(link) and length(ts) > 1,
          playing: Enum.reject(playing, &(&1.id in Enum.map(ts, fn t -> t.id end)))
        }
      end)
    end
  end

  # --- setting aside ------------------------------------------------------------

  @doc "Sets a tournament aside in a hall, saying why. It stays in the hall, unplayed."
  def set_aside(%Tournament{} = t, hall_id, note) do
    hall_id = hall_id || Halls.own_id()
    Placements.write_down(t)

    case Repo.get_by(Placement, tournament_id: t.id, hall_id: hall_id) do
      nil ->
        :ok

      p ->
        p
        |> Ecto.Changeset.change(
          set_aside_at: p.set_aside_at || DateTime.utc_now(:second),
          set_aside_note: note
        )
        |> Repo.update!()

        :ok
    end
  end

  @doc """
  Stops playing `t` in `hall_id` without removing its OpenPairings link or
  deleting any games. Its boards in that hall return to the hall's own
  tournament, unlinked, and the tournament moves to "Set aside" so the hall
  can pick another tournament or stand idle.
  """
  def stop_playing(%Tournament{kind: "linked"} = t, hall_id) do
    hall_id = hall_id || Halls.own_id()
    home = Halls.local_tournament(hall_id)

    for board <- Boards.list(),
        board.tournament_id == t.id,
        Halls.of(board) == hall_id do
      Boards.update(board, %{tournament_id: home.id, round: nil, board_no: nil})
    end

    set_aside(t, hall_id, "stopped")
    Tournaments.notify(t.id)
    Halls.notify()
    :ok
  end

  def stop_playing(_other, _hall_id), do: :ok

  @doc "\"Not now\": the tournament stays set aside, and the question goes."
  def decline(%Tournament{} = t, hall_id) do
    hall_id = hall_id || Halls.own_id()

    from(p in Placement,
      where:
        p.tournament_id == ^t.id and p.hall_id == ^hall_id and not is_nil(p.set_aside_at) and
          p.set_aside_note == "new"
    )
    |> Repo.update_all(set: [set_aside_note: "declined"])

    Tournaments.notify(t.id)
    Halls.notify()
    :ok
  end

  # In play in the hall: its placement there no longer set aside, or one
  # made, every free table - a range it had there comes back with it.
  defp bring_in(%Tournament{} = t, hall_id) do
    Placements.write_down(t)

    case Repo.get_by(Placement, tournament_id: t.id, hall_id: hall_id) do
      nil ->
        Placements.put(t, hall_id, %{table_from: nil, table_to: nil})

      %Placement{set_aside_at: nil} ->
        :ok

      p ->
        p |> Ecto.Changeset.change(set_aside_at: nil, set_aside_note: nil) |> Repo.update!()
    end

    :ok
  end

  # --- arriving -----------------------------------------------------------------

  @doc """
  A code's listing has just brought `new` tournaments (rows made this
  moment). Those the hall of the code should not play by themselves are set
  aside there, `"new"`, for the arbiter to answer:

    * of a tournament or group code: when the hall plays something, and none
      of it is of this code;
    * of any other code: always, unless the hall plays nothing linked and
      this is the one and only tournament the code has brought.
  """
  def arrived(_link, []), do: :ok

  def arrived(%Link{} = link, new) do
    hall_id = link.hall_id || Halls.own_id()
    ids = Enum.map(new, & &1.id)
    playing = hall_id |> playing() |> Enum.reject(&(&1.id in ids))

    hold? =
      if group_link?(link) do
        playing != [] and not Enum.any?(playing, &(&1.link_id == link.id))
      else
        others = Enum.reject(Tournaments.of_link(link), &(&1.id in ids))
        not (playing == [] and others == [] and match?([_one], new))
      end

    if hold? do
      for t <- new do
        set_aside(t, hall_id, "new")
        Tournaments.notify(t.id)
      end

      Log.add(:info, "hall.waiting", %{
        tournaments: Enum.map_join(new, ", ", &(Tournaments.title(&1) || "")),
        hall: hall_name(hall_id)
      })

      Halls.notify()
    end

    :ok
  end

  # --- playing ------------------------------------------------------------------

  @doc """
  Hall `hall_id` plays `chosen` (one group: tournaments of one code) from
  now on.

  By default it replaces everything the hall played; `alongside: true`
  keeps what is of the same group and replaces only the rest. The boards of
  what is set aside move to the chosen ones: a table to the tournament whose
  range holds it, else to the first chosen. A board with a game under way
  is moved only when `carry:` says what the moves are - `:adopt` (the game
  of the board the table stands for there) or `:fresh` (closed without a
  result and kept, the board begins again).

    * `{:ok, %{aside: [tournament], moved: n, carried: [carried]}}`;
    * `{:error, :under_way, [%{board, game, tournament}]}` - say `carry:`;
    * `{:error, :mixed}` - the tournaments are not of one code;
    * `{:error, :none}` - nothing to play.
  """
  def play(hall_id, chosen, opts \\ []) do
    hall_id = hall_id || Halls.own_id()
    chosen = Enum.filter(chosen, &match?(%Tournament{kind: "linked"}, &1))
    units = chosen |> Enum.map(&unit/1) |> Enum.uniq()
    ids = Enum.map(chosen, & &1.id)

    goes =
      if opts[:alongside],
        do: conflict(hall_id, chosen),
        else: hall_id |> playing() |> Enum.reject(&(&1.id in ids))

    cond do
      chosen == [] ->
        {:error, :none}

      length(units) > 1 ->
        {:error, :mixed}

      true ->
        boards = moving(hall_id, goes)
        busy = under_way(boards, hd(chosen))

        if busy != [] and opts[:carry] not in [:adopt, :fresh],
          do: {:error, :under_way, busy},
          else: switch(hall_id, chosen, goes, boards, opts[:carry] || :adopt, "replaced")
    end
  end

  @doc """
  The boards of hall `hall_id` that playing `chosen` there would move with a
  game under way: `[%{board, game, tournament}]`.
  """
  def under_way_for(hall_id, chosen, opts \\ []) do
    hall_id = hall_id || Halls.own_id()
    ids = Enum.map(chosen, & &1.id)

    goes =
      if opts[:alongside],
        do: conflict(hall_id, chosen),
        else: hall_id |> playing() |> Enum.reject(&(&1.id in ids))

    case chosen do
      [first | _] -> under_way(moving(hall_id, goes), first)
      [] -> []
    end
  end

  defp moving(hall_id, goes) do
    ids = Enum.map(goes, & &1.id)
    Enum.filter(Boards.list(), &(Halls.of(&1) == hall_id and &1.tournament_id in ids))
  end

  defp under_way(boards, target) do
    for board <- boards,
        Tables.under_way?(board, target),
        game = Alnasl.Games.current(board.tournament_id, board.round, board.board_no),
        do: %{board: board, game: game, tournament: Tournaments.get(board.tournament_id)}
  end

  defp switch(hall_id, chosen, goes, boards, carry, note) do
    for t <- chosen, do: bring_in(t, hall_id)
    for t <- goes, do: set_aside(t, hall_id, note)

    chosen = Enum.map(chosen, &Tournaments.get!(&1.id))
    ids = Enum.map(chosen, & &1.id)

    carried =
      for board <- boards,
          target = target(board, chosen, ids, hall_id),
          {:ok, _board, carried} = Tables.assign_carry(board, target, carry: carry),
          carried != nil,
          do: carried

    if goes != [] and note == "replaced" do
      Log.add(:info, "hall.replaced", %{
        from: Enum.map_join(goes, ", ", &(Tournaments.title(&1) || "")),
        to: Enum.map_join(chosen, ", ", &(Tournaments.title(&1) || "")),
        hall: hall_name(hall_id)
      })
    end

    for t <- chosen ++ goes, do: Tournaments.notify(t.id)
    Halls.notify()
    {:ok, %{aside: goes, moved: length(boards), carried: carried}}
  end

  defp target(%{table_no: table}, chosen, ids, hall_id) when is_integer(table) do
    case Placements.for_table(table, hall_id) do
      %Tournament{id: id} = t -> if id in ids, do: t, else: hd(chosen)
      nil -> hd(chosen)
    end
  end

  defp target(_board, chosen, _ids, _hall_id), do: hd(chosen)

  # --- halls from before --------------------------------------------------------

  @doc """
  Once, at start-up: every hall that plays two groups or more keeps one.
  A hall that cannot be tidied yet (a game under way in a group that would
  go) is tried again at the next start. Returns `%{hall_id => kept}` for
  the halls tidied now.
  """
  def tidy do
    case Settings.get(@tidy_key) do
      %{"done" => true} ->
        %{}

      state ->
        pending = if is_map(state), do: state["pending"], else: nil
        halls = Halls.list() |> Enum.filter(&(pending == nil or &1.id in pending))
        links = Map.new(Tournaments.links(), &{&1.id, &1})

        results = for hall <- halls, do: {hall.id, tidy_hall(hall.id, links)}
        left = for {id, :later} <- results, do: id

        Settings.put(
          @tidy_key,
          if(left == [], do: %{"done" => true}, else: %{"pending" => left})
        )

        for {id, {:kept, kept}} <- results, into: %{}, do: {id, kept}
    end
  end

  defp tidy_hall(hall_id, links) do
    groups = hall_id |> playing() |> Enum.group_by(&strict_unit(&1, links))

    if map_size(groups) <= 1 do
      :nothing
    else
      boards = Enum.filter(Boards.list(), &(Halls.of(&1) == hall_id))

      {_unit, kept} =
        Enum.max_by(groups, fn {_unit, ts} ->
          ids = Enum.map(ts, & &1.id)
          mine = Enum.filter(boards, &(&1.tournament_id in ids))
          # Most boards on a game, then most boards, then the first added.
          {Enum.count(mine, &(&1.board_no != nil)), length(mine),
           -Enum.min(Enum.map(ts, & &1.id))}
        end)

      goes = groups |> Map.values() |> List.flatten() |> Enum.reject(&(&1 in kept))
      moving = moving(hall_id, goes)

      if under_way(moving, hd(kept)) != [] do
        :later
      else
        {:ok, _done} = switch(hall_id, kept, goes, moving, :adopt, "upgrade")

        Log.add(:warn, "hall.tidied", %{
          kept: Enum.map_join(kept, ", ", &(Tournaments.title(&1) || "")),
          aside: Enum.map_join(goes, ", ", &(Tournaments.title(&1) || "")),
          hall: hall_name(hall_id)
        })

        {:kept, kept}
      end
    end
  end

  # The tidy's groups: a code of an account says nothing of which belong
  # together, so each of its tournaments is a group of its own.
  defp strict_unit(%Tournament{link_id: nil}, _links), do: {:link, nil}

  defp strict_unit(%Tournament{link_id: id} = t, links) do
    if group_link?(links[id]), do: {:link, id}, else: {:tournament, t.id}
  end

  defp hall_name(id) do
    case Halls.get(id) do
      %{name: name} -> name
      nil -> ""
    end
  end
end
