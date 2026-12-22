defmodule Alnasl.TakeoverSettledTest do
  @moduledoc "A spare that took over, and what the arbiter does next."
  use Alnasl.DataCase, async: false
  @moduletag :capture_log

  # What a table has and the state for the spare box leaves out, with why. A
  # field added to one of these tables belongs in `Alnasl.Takeover.Snapshot`,
  # or here.
  @left_out %{
    boards: %{
      hall_id: "the boards of the own hall go across, to the spare's own hall"
    },
    games: %{
      id: "the spare numbers its rows itself"
    },
    tournaments: %{
      relay_key: "a secret: goes across only where that is switched on",
      link_id: "the connect code is a secret; the spare gets its own",
      listed_version: "what the code last listed, asked again",
      lichess_round_id: "goes with the token",
      lichess_token: "a secret: the spare does not broadcast until it is given one",
      lichess_round: "goes with the token",
      lichess_off: "goes with the token",
      hall_id: "the own hall's, on both"
    }
  }

  test "every field of a board, a game and a tournament goes across, or it says why not" do
    schemas = %{
      boards: Alnasl.Boards.Board,
      games: Alnasl.Games.Game,
      tournaments: Alnasl.Tournaments.Tournament
    }

    for {table, schema} <- schemas do
      sent = Alnasl.Takeover.Snapshot.fields()[table]
      known = sent ++ Map.keys(@left_out[table]) ++ [:inserted_at, :updated_at]
      assert schema.__schema__(:fields) -- known == [], "#{table}: say what happens to these"
      assert sent -- schema.__schema__(:fields) == []
    end
  end

  import Alnasl.LinkHelpers

  alias Alnasl.{FakeOpenPairings, Games, OpenPairings, Repo, Tournaments}
  alias Alnasl.Takeover.{Restore, Snapshot}
  alias Alnasl.Tournaments.{Link, Tournament}

  setup do
    pairing_program()
    :ok
  end

  # The spare of a box with a linked tournament and a game under way, after
  # it took over: the restored tournament.
  defp taken_over do
    open = linked(17, name: "Open", boards: 2)
    game = Games.ensure(open.id, 1, 1, Games.pairing_attrs(Tournaments.board(open.id, 1, 1)))
    {_game, _} = Games.apply_event(game, {:moves, [%{san: "e4", flags: [], clock: nil}]}, 1_000)
    state = Snapshot.build("box-a") |> Jason.encode!() |> Jason.decode!()

    # The spare: nothing of it yet.
    Repo.delete_all(Alnasl.Destination.Cursor)
    Repo.delete_all(Alnasl.Outbox.Entry)
    Repo.delete_all(Games.Game)
    Repo.delete_all(Alnasl.Tournaments.Placement)
    Repo.delete_all(from t in Tournament, where: t.kind == "linked")
    Repo.delete_all(Link)
    Alnasl.Cache.clear_all()

    assert {:ok, %{games: 1}} = Restore.apply(state, [])
    [restored] = Repo.all(from t in Tournament, where: t.kind == "linked")
    assert Games.sans(Games.current(restored.id, 1, 1)) == ["e4"]
    restored
  end

  # docs/takeover.md: the spare needs a connect code of its own.
  defp give_code do
    assert {:ok, link, _found} = OpenPairings.add_code(FakeOpenPairings.code(17))
    {link, Repo.all(from t in Tournament, where: t.kind == "linked", order_by: t.id)}
  end

  test "the connect code given to the spare brings the restored tournament back to life, not a second one" do
    restored = taken_over()
    {link, rows} = give_code()

    assert [%{id: id, link_id: link_id}] = rows
    assert {id, link_id} == {restored.id, link.id}
    assert Games.sans(Games.current(id, 1, 1)) == ["e4"]
  end

  test "renamed since the takeover, it is still that tournament: its games say so" do
    restored = taken_over()

    restored
    |> Ecto.Changeset.change(%{name: "Another name", version: "old", listed_version: "old"})
    |> Repo.update!()

    {link, _rows} = give_code()
    # The document is what tells them apart, and it may come a moment later.
    poll()

    rows = Repo.all(from t in Tournament, where: t.kind == "linked", order_by: t.id)
    assert [%{id: id, link_id: link_id, name: "Open"}] = rows
    assert {id, link_id} == {restored.id, link.id}
    assert Games.sans(Games.current(id, 1, 1)) == ["e4"]
  end

  test "a linked tournament without a name in the state does not stop the takeover" do
    state = %{
      "own_tournament" => 1,
      "tournaments" => [
        %{"id" => 1, "kind" => "local", "name" => "Club", "round" => 1},
        %{"id" => 2, "kind" => "linked", "remote_id" => 99, "name" => nil, "round" => 1}
      ]
    }

    assert {:ok, _} = Restore.apply(state, [])
  end

  test "what the arbiter settled about a game and a board goes along to the spare" do
    own = Tournaments.default()
    game = Games.ensure(own.id, 1, 1, %{})

    game
    |> Ecto.Changeset.change(%{
      result: "1-0",
      official: "1-0",
      status: "finished",
      start_chosen: true,
      missing: ~s([{"square":0,"piece":"R","ack":true}])
    })
    |> Repo.update!()

    {:ok, board} =
      Alnasl.Boards.create(%{name: "B1", driver: "dgt_serial", port: "/dev/none", enabled: false})

    board |> Ecto.Changeset.change(%{serial: "50001", clock_turned: true}) |> Repo.update!()

    state = Snapshot.build("box-a") |> Jason.encode!() |> Jason.decode!()
    Repo.delete_all(Games.Game)
    Repo.delete_all(Alnasl.Boards.Board)
    assert {:ok, _} = Restore.apply(state, [])

    now = Games.current(own.id, 1, 1)
    [row] = Repo.all(Alnasl.Boards.Board)

    lost =
      for {name, false} <- [
            {"the official result", now.official == "1-0"},
            {"the chosen start", now.start_chosen == true},
            {"the missing piece already seen to", now.missing != nil},
            {"the clock standing the other way round", row.clock_turned == true}
          ],
          do: name

    assert lost == [], "lost in the takeover: " <> Enum.join(lost, ", ")
  end
end
