defmodule Alnasl.LightTest do
  @moduledoc """
  What keeps the server small: rows that never change are asked once, a page
  of boards asks once and not once a board, and no engine where the machine
  is set not to analyse.
  """

  use Alnasl.DataCase, async: false

  import AlnaslWeb.AccountHelpers, only: [first_owner: 0]

  alias Alnasl.{Accounts, Boards, FairPlay, Halls, Tables, Tournaments}
  alias Alnasl.FairPlay.{Live, Setting}

  # How many queries `fun` makes, and what it returns.
  defp counted(fun) do
    me = self()
    ref = make_ref()

    :telemetry.attach(
      ref,
      [:alnasl, :repo, :query],
      fn _, _, _, _ -> if self() == me, do: send(me, ref) end,
      nil
    )

    result = fun.()
    :telemetry.detach(ref)
    {drain(ref, 0), result}
  end

  defp drain(ref, n) do
    receive do
      ^ref -> drain(ref, n + 1)
    after
      0 -> n
    end
  end

  describe "the ids of the own hall and the own tournament" do
    test "are asked once" do
      hall = Halls.own_id()
      tournament = Tournaments.default_id()

      assert {0, {^hall, ^tournament}} =
               counted(fn -> {Halls.own_id(), Tournaments.default_id()} end)

      assert Halls.own().id == hall
      assert Tournaments.default().id == tournament
    end

    test "are not kept from a transaction, which may be rolled back" do
      Alnasl.Cache.clear_all()

      Repo.transaction(fn ->
        Tournaments.default_id()
        Repo.rollback(:no)
      end)

      assert {asked, _id} = counted(&Tournaments.default_id/0)
      assert asked > 0
    end
  end

  describe "the boards that feed another board than their table's" do
    setup do
      own = Tournaments.default()

      boards =
        for n <- 1..12 do
          {:ok, board} =
            Boards.create(%{
              name: "B#{n}",
              driver: "simulator",
              enabled: false,
              tournament_id: own.id,
              round: 1,
              table_no: n,
              board_no: n
            })

          board
        end

      %{boards: boards}
    end

    test "are the ones remapped?/1 names", %{boards: [first, second, third, fourth | _]} do
      Boards.update(first, %{board_no: 20})
      Boards.update(second, %{board_no: nil})
      Boards.update(third, %{table_no: nil})
      Boards.update(fourth, %{table_no: 7})
      # One whose tournament is not there counts by its table number.
      boards = Boards.list() ++ [%{first | id: 0, tournament_id: 0, table_no: 5, board_no: 6}]

      assert Tables.remaps(boards) ==
               for(b <- boards, Tables.remapped?(b), into: %{}, do: {b.id, Tables.home_board(b)})

      assert Tables.remaps(boards)[first.id] == 1
    end

    test "cost the same however many boards there are", %{boards: boards} do
      Halls.own_id()
      {one, _} = counted(fn -> Tables.remaps(Enum.take(boards, 1)) end)
      {twelve, _} = counted(fn -> Tables.remaps(boards) end)
      assert twelve == one
    end
  end

  describe "a machine that does not analyse (ALNASL_FAIR_PLAY=off)" do
    @describetag :tmp_dir

    setup do
      Application.put_env(:alnasl, :fair_play, false)
      on_exit(fn -> Application.delete_env(:alnasl, :fair_play) end)
    end

    test "starts no queue and no engines, and still deletes what is old" do
      start_supervised!({Live, timer: false})
      assert [{Alnasl.FairPlay.Retention, _pid, _, _}] = Supervisor.which_children(Live)
      # The tracker's side of the door: nobody there, nothing happens.
      assert FairPlay.game_changed(%{id: 1}) == :ok
    end

    test "is not talked into it by a hall that has it on, with an engine", %{tmp_dir: dir} do
      path = Path.join(dir, "stockfish")
      File.write!(path, "x")
      setting = %Setting{hall_id: Halls.own_id(), enabled: true, engine_path: path}

      Application.put_env(:alnasl, :fair_play, true)
      working = FairPlay.working?(setting)
      Application.put_env(:alnasl, :fair_play, false)

      assert working
      refute FairPlay.working?(setting)
      assert FairPlay.platform_problem() == :off
    end

    test "installs no engine" do
      owner = Accounts.scope(first_owner())
      assert {:error, :not_here} = FairPlay.install(owner, Halls.own_id(), :download)
      assert FairPlay.Installer.message(:not_here) =~ "does not analyse"
    end
  end
end
