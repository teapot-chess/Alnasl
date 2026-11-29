defmodule Alnasl.HallPlayTest do
  @moduledoc """
  One hall plays one tournament or one group (`Alnasl.HallPlay`): a group
  code's tournaments play together; anything else that arrives waits to be
  asked; replacing moves the boards and keeps every game; a game under way
  is never relabelled without being told; an account's tournaments are
  chosen, never picked; a hall from before is tidied once, without loss.
  """

  use Alnasl.DataCase, async: false

  import Alnasl.LinkHelpers

  alias Alnasl.{
    Boards,
    FakeOpenPairings,
    Games,
    HallPlay,
    Halls,
    OpenPairings,
    Placements,
    Repo,
    Settings,
    Tables,
    Tournaments
  }

  alias Alnasl.Tournaments.Placement

  setup do
    pairing_program()
  end

  defp board(name, table) do
    {:ok, board} =
      Boards.create(%{name: name, driver: "simulator", port: "sim-#{name}", enabled: false})

    {:ok, board} = Tables.set_table(board, table)
    board
  end

  defp seat(board, tournament) do
    {:ok, board} = Tables.assign(Boards.get!(board.id), Tournaments.get!(tournament.id))
    board
  end

  defp play_moves(tournament, board_no, sans \\ ~w(e4 e5 Nf3)) do
    game = Games.ensure(tournament.id, 1, board_no, %{})
    moves = for san <- sans, do: %{san: san, flags: [], clock: nil}
    {game, _} = Games.apply_event(game, {:moves, moves}, 1_000)
    game
  end

  defp ids(list), do: list |> Enum.map(& &1.id) |> Enum.sort()

  defp here, do: Halls.own_id()

  describe "what arrives" do
    test "a group code: its tournaments play together, and one added to the group later joins" do
      FakeOpenPairings.add_tournament(17, name: "Open", group: "Festival")
      FakeOpenPairings.add_tournament(18, name: "U12", group: "Festival")
      {:ok, _link, _} = OpenPairings.add_code(FakeOpenPairings.group_code("Festival"))

      assert ids(HallPlay.playing(here())) == ids([by_remote(17), by_remote(18)])
      assert HallPlay.waiting(here()) == []

      FakeOpenPairings.add_tournament(19, name: "U16", group: "Festival")
      poll()

      assert by_remote(19).id in ids(HallPlay.playing(here()))
    end

    test "a second code while the hall plays the first: set aside, asked, nothing else changes" do
      open = linked(17, name: "Open")
      b = board("A", 1) |> seat(open)

      FakeOpenPairings.add_tournament(18, name: "Blitz")
      {:ok, _link, _} = OpenPairings.add_code(FakeOpenPairings.code(18))
      blitz = by_remote(18)

      assert ids(HallPlay.playing(here())) == [open.id]
      assert Placements.aside?(blitz, here())

      assert [%{tournaments: [%{id: id}], playing: [%{id: playing}], choose?: false}] =
               HallPlay.waiting(here())

      assert {id, playing} == {blitz.id, open.id}

      # Not on the Live page, the Boards page or any list of the hall.
      refute blitz.id in ids(Tournaments.active())
      refute blitz.id in ids(Halls.active(%Alnasl.Accounts.Scope{open?: true}))
      refute blitz.id in ids(Alnasl.Seating.linked())
      assert Boards.get!(b.id).tournament_id == open.id

      # "Not now": still aside, no longer asked.
      HallPlay.decline(blitz, here())
      assert HallPlay.waiting(here()) == []
      assert [%{note: "declined"}] = HallPlay.aside(here())
    end

    test "an account code with several: nothing plays until the arbiter chooses" do
      FakeOpenPairings.add_tournament(17, name: "Open")
      FakeOpenPairings.add_tournament(18, name: "Rapid")
      {:ok, link, _} = OpenPairings.add_code(FakeOpenPairings.account_code([17, 18]))

      assert HallPlay.playing(here()) == []
      assert [%{choose?: true, tournaments: waiting}] = HallPlay.waiting(here())
      assert ids(waiting) == ids([by_remote(17), by_remote(18)])

      assert {:ok, _} = HallPlay.play(here(), [by_remote(17)])
      assert ids(HallPlay.playing(here())) == [by_remote(17).id]

      # A tournament the account gets later does not walk onto the boards.
      FakeOpenPairings.add_tournament(19, name: "Blitz")
      FakeOpenPairings.set_account(Tournaments.get_link(link.id) |> code_of(), [17, 18, 19])
      poll()

      assert by_remote(19)
      refute by_remote(19).id in ids(HallPlay.playing(here()))
      assert Enum.any?(HallPlay.waiting(here()), &(by_remote(19).id in ids(&1.tournaments)))
    end

    test "an account code with one tournament, in a hall that plays nothing: it plays" do
      FakeOpenPairings.add_tournament(17, name: "Open")
      {:ok, _link, _} = OpenPairings.add_code(FakeOpenPairings.account_code([17]))

      assert ids(HallPlay.playing(here())) == [by_remote(17).id]
      assert HallPlay.waiting(here()) == []
    end
  end

  describe "replacing" do
    setup do
      open = linked(17, name: "Open", boards: 3)
      FakeOpenPairings.add_tournament(18, name: "Blitz", boards: 3)
      {:ok, _link, _} = OpenPairings.add_code(FakeOpenPairings.code(18))
      %{open: Tournaments.get!(open.id), blitz: by_remote(18)}
    end

    test "the boards move, the old one is set aside with its games, and it comes back", %{
      open: open,
      blitz: blitz
    } do
      a = board("A", 1) |> seat(open)
      b = board("B", 2) |> seat(open)
      finished = Games.ensure(open.id, 1, 3, %{}) |> Games.finish("1-0")

      assert {:ok, %{aside: [%{id: aside}], moved: 2}} = HallPlay.play(here(), [blitz])
      assert aside == open.id

      assert ids(HallPlay.playing(here())) == [blitz.id]
      assert Boards.get!(a.id).tournament_id == blitz.id
      assert {Boards.get!(b.id).round, Boards.get!(b.id).board_no} == {1, 2}
      assert [%{tournament: %{id: ^aside}, note: "replaced"}] = HallPlay.aside(here())

      # Nothing of the old one is gone.
      assert Repo.get(Alnasl.Games.Game, finished.id).result == "1-0"
      assert Tournaments.get(open.id)

      # And back.
      assert {:ok, %{aside: [%{id: back}]}} = HallPlay.play(here(), [Tournaments.get!(open.id)])
      assert back == blitz.id
      assert ids(HallPlay.playing(here())) == [open.id]
      assert Boards.get!(a.id).tournament_id == open.id
    end

    test "a game under way is not moved until the arbiter says what its moves are", %{
      open: open,
      blitz: blitz
    } do
      a = board("A", 1) |> seat(open)
      game = play_moves(open, 1)

      assert {:error, :under_way, [%{board: %{id: busy}}]} = HallPlay.play(here(), [blitz])
      assert busy == a.id
      # Nothing changed.
      assert ids(HallPlay.playing(here())) == [open.id]
      assert Boards.get!(a.id).tournament_id == open.id

      # Start fresh: the game is closed without a result and stays the Open's.
      assert {:ok, %{carried: [%{outcome: :fresh}]}} =
               HallPlay.play(here(), [blitz], carry: :fresh)

      kept = Repo.get(Alnasl.Games.Game, game.id)
      assert kept.tournament_id == open.id and kept.result == "*"
      assert Games.sans(kept) == ~w(e4 e5 Nf3)
      assert Boards.get!(a.id).tournament_id == blitz.id
    end

    test "or its moves are the new tournament's game on that table", %{open: open, blitz: blitz} do
      a = board("A", 1) |> seat(open)
      game = play_moves(open, 1)

      assert {:ok, %{carried: [%{outcome: :adopted}]}} =
               HallPlay.play(here(), [blitz], carry: :adopt)

      moved = Repo.get(Alnasl.Games.Game, game.id)
      assert moved.tournament_id == blitz.id and moved.board_no == 1
      assert Boards.get!(a.id).tournament_id == blitz.id
    end

    test "what waits to be sent for the old one is still there", %{open: open, blitz: blitz} do
      game = play_moves(open, 2)
      Alnasl.Outbox.enqueue(game)
      before = Alnasl.Outbox.counts([open.id])

      assert {:ok, _} = HallPlay.play(here(), [blitz])
      assert Alnasl.Outbox.counts([open.id]) == before
      # The old one is still in the hall for its queue and its files.
      assert open.id in Halls.tournament_ids(scope_here())
    end

    test "tournaments of two codes are never played as one", %{open: open, blitz: blitz} do
      assert {:error, :mixed} = HallPlay.play(here(), [open, blitz])
    end
  end

  describe "halls from before" do
    test "a hall playing two keeps the one its boards are on, once and without loss" do
      open = linked(17, name: "Open")
      FakeOpenPairings.add_tournament(18, name: "Blitz")
      {:ok, _link, _} = OpenPairings.add_code(FakeOpenPairings.code(18))
      blitz = by_remote(18)

      # As a box from before had it: both in play.
      Repo.update_all(Placement, set: [set_aside_at: nil, set_aside_note: nil])
      Settings.put("hall_play_tidy", nil)
      assert length(HallPlay.playing(here())) == 2

      a = board("A", 1) |> seat(blitz)
      b = board("B", 2) |> seat(open)
      _c = board("C", 3) |> seat(blitz)

      assert %{} = kept = HallPlay.tidy()
      assert ids(kept[here()]) == [blitz.id]
      assert ids(HallPlay.playing(here())) == [blitz.id]
      assert [%{tournament: %{id: aside}, note: "upgrade"}] = HallPlay.aside(here())
      assert aside == open.id
      assert Boards.get!(b.id).tournament_id == blitz.id
      assert Boards.get!(a.id).tournament_id == blitz.id

      # Once: a later start changes nothing, even if something was undone.
      assert HallPlay.tidy() == %{}
    end

    test "a game under way in the one that would go: left for the next start" do
      open = linked(17, name: "Open")
      FakeOpenPairings.add_tournament(18, name: "Blitz")
      {:ok, _link, _} = OpenPairings.add_code(FakeOpenPairings.code(18))
      blitz = by_remote(18)
      Repo.update_all(Placement, set: [set_aside_at: nil, set_aside_note: nil])
      Settings.put("hall_play_tidy", nil)

      board("A", 1) |> seat(blitz)
      board("B", 2) |> seat(blitz)
      board("C", 3) |> seat(open)
      play_moves(open, 3)

      assert HallPlay.tidy() == %{}
      assert length(HallPlay.playing(here())) == 2
      assert %{"pending" => [_]} = Settings.get("hall_play_tidy")
    end
  end

  describe "a takeover" do
    test "the hall taken over is what this box plays; its own is set aside, games kept" do
      blitz = linked(18, name: "Blitz")
      game = Games.ensure(blitz.id, 1, 1, %{})

      state = %{
        "own_tournament" => 1,
        "tournaments" => [%{"id" => 7, "kind" => "linked", "remote_id" => 17, "name" => "Open"}]
      }

      assert {:ok, _} = Alnasl.Takeover.Restore.apply(state, [])

      own = Halls.own_id()
      assert [%{name: "Open"}] = HallPlay.playing(own)
      assert Placements.aside?(again(blitz), own)
      assert Repo.get(Alnasl.Games.Game, game.id).tournament_id == blitz.id
    end

    test "what was set aside on the other box stays set aside here" do
      blitz = linked(18, name: "Blitz")
      open = linked(17, name: "Open")
      own = Halls.own_id()
      assert {:ok, _} = HallPlay.play(own, [again(open)], [])

      state = Alnasl.Takeover.Snapshot.build("box-a")
      assert {:ok, _} = Alnasl.Takeover.Restore.apply(state, [])

      assert Placements.aside?(again(blitz), own)
      assert [%{id: id}] = HallPlay.playing(own)
      assert id == open.id
    end
  end

  defp scope_here do
    hall = Halls.own()

    %Alnasl.Accounts.Scope{
      user: %Alnasl.Accounts.User{id: 1},
      roles: %{hall.id => "arbiter"},
      halls: [hall],
      hall: hall
    }
  end

  defp code_of(link), do: FakeOpenPairings.root() <> "#" <> link.secret
end
