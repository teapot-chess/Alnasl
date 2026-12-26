defmodule Alnasl.AnnounceBoardTest do
  @moduledoc """
  A board linked to a game of a tournament with a results page is reported
  there at once, as an empty game, so the results site lists the hall's
  boards and not every board of the round. Once a game; never for a game
  that stays on the box, is paused, or belongs to the box's own tournament.
  """

  use Alnasl.HallCase

  import Alnasl.LinkHelpers

  alias Alnasl.{Outbox, Tables, Tournaments}
  alias Alnasl.Outbox.Entry

  setup do
    pairing_program()
    open = linked(17, name: "Open", boards: 2)
    {:ok, open: open}
  end

  defp queued(game) do
    Repo.all(from e in Entry, where: e.game_id == ^game.id, order_by: e.id)
  end

  defp on_table_one(open) do
    board = fake_dgt("FAKE1")
    {:ok, board} = Tables.set_table(board, 1)
    {:ok, _} = Tournaments.assign_tables(open, 1, 2)
    eventually(fn -> Boards.snapshot(board.id).white == "IM Open Player 1" end)
    board
  end

  test "a linked board is announced with an empty game, once", %{open: open} do
    board = on_table_one(open)
    game = Games.current(open.id, 1, 1)

    assert [entry] = queued(game)
    assert entry.plies == 0 and not entry.replace
    body = Jason.decode!(entry.body)
    assert body["moves"] == [] and body["start_fen"] == Alnasl.Chess.start_fen()
    assert {body["round"], body["board"]} == {1, 1}

    # A restart of the board's process links the same game again: no second word.
    Boards.restart(Boards.get!(board.id))
    eventually(fn -> Boards.snapshot(board.id).white == "IM Open Player 1" end)
    assert length(queued(game)) == 1

    # The first move goes as it always did.
    play_on("FAKE1", board.id, ~w(e4))
    eventually(fn -> length(queued(game)) == 2 end)
    assert List.last(queued(game)).plies == 1
  end

  test "not for a paused game, a game that stays on the box, or one already begun", %{open: open} do
    game = Games.ensure(open.id, 1, 2, %{})
    Outbox.announce(Games.pause(game, true))
    assert queued(game) == []

    local = game |> Ecto.Changeset.change(local: true) |> Repo.update!()
    Outbox.announce(local)
    assert queued(game) == []

    {begun, false} =
      Games.apply_event(game, {:moves, [%{san: "d4", flags: [], clock: nil}]}, 1_000)

    Outbox.announce(begun)
    assert queued(game) == []
  end

  test "not for the box's own tournament" do
    game = Games.ensure(Tournaments.default_id(), 1, 1, %{})
    Outbox.announce(game)
    assert queued(game) == []
  end

  test "an announcement for a round not yet published does not hold up the queue", %{open: open} do
    game = Games.ensure(open.id, 1, 2, %{})
    Outbox.announce(game)
    assert [_entry] = queued(game)

    Application.put_env(:alnasl, :req_options,
      plug: fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(409, ~s({"error":"board_not_published"}))
      end
    )

    on_exit(fn -> Application.delete_env(:alnasl, :req_options) end)

    assert {:superseded, entry} = Outbox.step(Tournaments.get(open.id))
    assert entry.state == "superseded" and entry.error == "board_not_published"
    assert Outbox.step(Tournaments.get(open.id)) == :empty
  end

  describe "an announcement for a round that is not online yet" do
    setup %{open: open} do
      test = self()
      online = start_supervised!({Agent, fn -> false end})

      Application.put_env(:alnasl, :req_options,
        plug: fn conn ->
          {:ok, body, conn} = Plug.Conn.read_body(conn)
          said = Jason.decode!(body)
          send(test, {:said, said["board"], said["moves"]})

          {status, answer} =
            if Agent.get(online, & &1),
              do: {200, ~s({"applied":true,"ply":0})},
              else: {409, ~s({"error":"board_not_published"})}

          conn
          |> Plug.Conn.put_resp_content_type("application/json")
          |> Plug.Conn.send_resp(status, answer)
        end
      )

      on_exit(fn -> Application.delete_env(:alnasl, :req_options) end)

      games = for no <- 1..2, do: Games.ensure(open.id, 1, no, %{})
      Enum.each(games, &Outbox.announce/1)
      {:ok, online: online, games: games, now: System.os_time(:millisecond)}
    end

    defp said(acc \\ []) do
      receive do
        {:said, board, _moves} -> said([board | acc])
      after
        0 -> Enum.sort(acc)
      end
    end

    test "is said again until the round is there, a board at a time",
         %{online: online, games: games, now: now} do
      assert {{:delay, 1_000}, 0} = Outbox.deliver_batch(100, now)
      # Both, and one of them again.
      assert length(said()) == 3
      # Nobody has to do anything about it: it is not counted as waiting.
      assert Outbox.pending_count() == 0

      # Not before its time, and then one request for the round; the wait grows.
      assert {{:delay, 500}, 0} = Outbox.deliver_batch(100, now + 500)
      assert said() == []
      assert {{:delay, 2_000}, 0} = Outbox.deliver_batch(100, now + 1_000)
      assert length(said()) == 1

      Agent.update(online, fn _ -> true end)
      assert {:empty, 2} = Outbox.deliver_batch(100, now + 3_000)
      assert said() == [1, 2]
      assert Enum.map(games, &hd(queued(&1)).state) == ["sent", "sent"]

      assert {:empty, 0} = Outbox.deliver_batch(100, now + 100_000)
      assert said() == []
    end

    test "is over when the game begins, or is not to be sent",
         %{online: online, games: [first, second], now: now} do
      Outbox.deliver_batch(100, now)
      said()

      {begun, false} =
        Games.apply_event(first, {:moves, [%{san: "d4", flags: [], clock: nil}]}, 1_000)

      Outbox.enqueue(begun, nil, false)
      Games.pause(second, true)
      Agent.update(online, fn _ -> true end)

      assert {:empty, 1} = Outbox.deliver_batch(100, now + 60_000)
      assert_received {:said, 1, ["d4"]}
      assert said() == []
    end
  end
end
