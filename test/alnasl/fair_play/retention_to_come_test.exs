defmodule Alnasl.FairPlay.RetentionToComeTest do
  @moduledoc "What the fair-play clean-up deletes, and when."
  use Alnasl.DataCase, async: false
  @moduletag :capture_log
  @moduletag :tmp_dir

  import AlnaslWeb.AccountHelpers
  import Alnasl.FairPlayFixtures

  alias Alnasl.{Accounts, Halls, Tournaments}
  alias Alnasl.FairPlay.{Analysis, Grant, Move, Retention, Upload, Uploads}
  alias Alnasl.Games.Game
  alias Alnasl.Tournaments.Tournament

  @now ~U[2026-11-20 12:00:00Z]
  defp linked(attrs),
    do: Repo.insert!(struct!(%Tournament{kind: "linked", name: "Club championship"}, attrs))

  defp day(n), do: DateTime.add(@now, -n * 86_400, :second)

  test "a club event with five weeks between rounds keeps round 1's analysis while round 2 is still to come" do
    t = rated_tournament()
    # The pairing program says: 7 rounds.
    seven = t.document |> Jason.decode!() |> Map.put("tournament", %{"rounds" => 7})
    t = linked(%{document: Jason.encode!(seven)})
    game = game(t, random_sans(24, 5), round: 1, board: 1)
    :ok = Analysis.run(game.id, engine(), setting())

    Repo.update_all(from(g in Game, where: g.id == ^game.id),
      set: [status: "finished", result: "1-0", finished_at: day(35), updated_at: day(35)]
    )

    before = Repo.aggregate(Move, :count)
    assert before > 0
    Retention.purge(@now, 30)

    assert Repo.aggregate(Move, :count) == before,
           "the analysis of round 1 is gone, with rounds still to play"

    # Finished there: the thirty days count from the last game, as ever.
    Tournaments.update!(Tournaments.get!(t.id), %{state: "finished"})
    assert %{tournaments: 1} = Retention.purge(@now, 30)
    assert Repo.aggregate(Move, :count) == 0
  end

  test "a tournament nobody ever finishes does not keep its analysis for ever" do
    t = linked(%{document: rated_tournament().document, remote_round: 5})
    game = game(t, random_sans(24, 5), round: 1, board: 1)
    :ok = Analysis.run(game.id, engine(), setting())

    last_played = fn at ->
      Repo.update_all(from(g in Game, where: g.id == ^game.id),
        set: [status: "finished", result: "1-0", finished_at: at, updated_at: at]
      )
    end

    last_played.(day(364))
    assert %{tournaments: 0} = Retention.purge(@now, 30)
    last_played.(day(366))
    assert %{tournaments: 1} = Retention.purge(@now, 30)
  end

  describe "a tournament the boards did not play" do
    setup %{tmp_dir: dir} do
      owner = first_owner()
      hall = Halls.own_id()
      engine = Path.join(dir, "engine")
      File.write!(engine, "")
      switch_on(hall, engine)
      %{scope: Accounts.scope(owner, hall), hall: hall}
    end

    test "a PGN uploaded a minute ago for it is still there after the clean-up", ctx do
      t =
        Repo.insert!(%Tournament{
          kind: "linked",
          name: "Played without boards",
          hall_id: ctx.hall
        })

      moves =
        random_sans(20, 1)
        |> Enum.chunk_every(2)
        |> Enum.with_index(1)
        |> Enum.map_join(" ", fn {pair, n} -> "#{n}. " <> Enum.join(pair, " ") end)

      pgn =
        ~s([Event "Open"]\n[Round "1"]\n[White "A, Ann"]\n[Black "B, Bo"]\n[WhiteElo "2100"]\n[BlackElo "1900"]\n\n#{moves} *\n)

      assert {:ok, upload} =
               Uploads.create(ctx.scope, ctx.hall, %{
                 bytes: pgn,
                 filename: "a.pgn",
                 name: nil,
                 tournament_id: t.id
               })

      assert upload.accepted == 1
      # What runs a minute after the start and once a day.
      Retention.purge()

      assert Repo.get(Upload, upload.id) != nil,
             "the upload was deleted by the first clean-up after it"

      Retention.purge(DateTime.add(DateTime.utc_now(), 31 * 86_400, :second), 30)
      assert Repo.get(Upload, upload.id) == nil
    end

    test "a share of its report given before round 1 survives the clean-up", ctx do
      t = Repo.insert!(%Tournament{kind: "linked", name: "Starts tomorrow", hall_id: ctx.hall})

      officer =
        member(
          Repo.get!(Alnasl.Halls.Hall, ctx.hall),
          user_fixture("officer@example.org"),
          "viewer"
        )

      grant =
        Repo.insert!(
          %Grant{}
          |> Ecto.Changeset.change(%{
            tournament_id: t.id,
            hall_id: ctx.hall,
            user_id: officer.id,
            expires_at: DateTime.add(DateTime.utc_now(:second), 10 * 86_400, :second)
          })
        )

      Retention.purge()
      assert Repo.get(Grant, grant.id) != nil, "the share is gone before the tournament began"
      Retention.purge(DateTime.add(DateTime.utc_now(), 31 * 86_400, :second), 30)
      assert Repo.get(Grant, grant.id) == nil
    end
  end
end
