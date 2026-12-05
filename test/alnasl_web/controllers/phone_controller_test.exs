defmodule AlnaslWeb.PhoneControllerTest do
  @moduledoc """
  The phone API, end to end: a fake pairing program, an emulated DGT board,
  and requests as the phone app sends them (JSON, a bearer token, no cookie).
  """

  use Alnasl.HallCase

  import Alnasl.LinkHelpers
  import Phoenix.ConnTest
  import Plug.Conn
  import AlnaslWeb.AccountHelpers, only: [first_owner: 0, user_fixture: 1, member: 3]

  alias Alnasl.{AccessPin, Accounts, DoorGuard, Finder, Halls, Tables, Tournaments}

  @endpoint AlnaslWeb.Endpoint
  @pin "4820 1597"
  @base "/api/phone/v1"

  setup do
    DoorGuard.reset()
    :ok = AccessPin.set(@pin)
    Finder.reset()
    on_exit(&DoorGuard.reset/0)

    pairing_program()
    open = linked(17, name: "Open", boards: 2)
    board = fake_dgt("FAKE1")
    {:ok, board} = Tables.set_table(board, 1)
    {:ok, _} = Tournaments.assign_tables(open, 1, 2)
    eventually(fn -> Boards.snapshot(board.id).connected? end)
    eventually(fn -> Boards.snapshot(board.id).white == "IM Open Player 1" end)

    {:ok, open: open, board: Boards.get!(board.id)}
  end

  defp request(method, path, body, token) do
    conn = build_conn() |> put_req_header("accept-language", "en")
    conn = if token, do: put_req_header(conn, "authorization", "Bearer " <> token), else: conn

    case method do
      :get ->
        get(conn, @base <> path)

      _post ->
        conn
        |> put_req_header("content-type", "application/json")
        |> dispatch(@endpoint, method, @base <> path, Jason.encode!(body))
    end
  end

  defp sign_in do
    %{"token" => token} =
      request(:post, "/session", %{pin: @pin}, nil) |> json_response(201)

    token
  end

  defp state(token), do: request(:get, "/state", nil, token) |> json_response(200)

  defp act(token, board, action, body \\ %{}),
    do: request(:post, "/boards/#{board.id}/#{action}", body, token)

  describe "getting in" do
    test "what the box is can be asked without anything" do
      info = request(:get, "", nil, nil) |> json_response(200)
      assert %{"app" => "alnasl", "api" => 1, "sign_in" => "pin"} = info
    end

    test "the PIN gives a token, a wrong one does not, and a new PIN ends it" do
      assert %{"error" => "wrong_pin"} =
               request(:post, "/session", %{pin: "0000"}, nil) |> json_response(401)

      token = sign_in()
      assert %{"boards" => [_]} = state(token)

      :ok = AccessPin.set("9999 1111")
      assert request(:get, "/state", nil, token).status == 401
    end

    test "guessing is slowed, as at the door" do
      for _ <- 1..30, do: request(:post, "/session", %{pin: "1"}, nil)
      conn = request(:post, "/session", %{pin: @pin}, nil)
      assert %{"error" => "wait"} = json_response(conn, 429)
      assert [seconds] = get_resp_header(conn, "retry-after")
      assert String.to_integer(seconds) > 0
    end

    test "nothing without a token, and nothing sent as a form", %{board: board} do
      assert request(:get, "/state", nil, nil).status == 401
      assert request(:get, "/state", nil, "rubbish").status == 401

      conn =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> sign_in())
        |> put_req_header("content-type", "application/x-www-form-urlencoded")
        |> post(@base <> "/boards/#{board.id}/flip", "")

      assert conn.status == 415
      refute Boards.get!(board.id).flipped
    end
  end

  describe "what the hall shows" do
    test "boards, tournaments and what may be done", %{board: board} do
      assert %{"boards" => [b], "tournaments" => [t], "walk" => nil, "may" => may} =
               state(sign_in())

      assert b["id"] == board.id
      assert b["connected"]
      assert b["table"] == 1
      assert b["white"] == "IM Open Player 1"
      assert t["name"] =~ "Open"
      assert Enum.any?(t["pairings"], &(&1["board_id"] == board.id))
      assert is_list(t["checks"])
      assert may["change"]
    end

    test "one board, with its moves", %{board: board} do
      play_on("FAKE1", board.id, ["e4", "e5"])
      answer = request(:get, "/boards/#{board.id}", nil, sign_in()) |> json_response(200)
      assert Enum.map(answer["plies"], & &1["san"]) == ["e4", "e5"]
      assert [%{"game_no" => 1}] = answer["games"]
    end

    test "a board that is not there", %{board: board} do
      token = sign_in()
      assert request(:get, "/boards/#{board.id + 100}", nil, token).status == 404
      assert request(:post, "/boards/x/flip", %{}, token).status == 404
      assert request(:post, "/boards/#{board.id}/explode", %{}, token).status == 404
    end
  end

  describe "numbering and linking" do
    test "a table number, a name, and numbering by touch", %{board: board} do
      token = sign_in()

      assert act(token, board, "table", %{table_no: 2}).status == 200
      assert Boards.get!(board.id).table_no == 2

      assert act(token, board, "rename", %{name: "Window"}).status == 200
      assert Boards.get!(board.id).name == "Window"

      # A second board, so the run does not end with the first number.
      _spare = fake_dgt("FAKE9")

      assert request(:post, "/hall/walk", %{do: "start", first: 7}, token).status == 200
      Finder.touch(board.id)
      eventually(fn -> Boards.get!(board.id).table_no == 7 end)
      assert %{"walk" => %{"next" => 8, "done" => [%{"table" => 7}]}} = state(token)

      assert request(:post, "/hall/walk", %{do: "undo"}, token).status == 200
      assert Boards.get!(board.id).table_no == 2
      assert request(:post, "/hall/walk", %{do: "stop"}, token).status == 200
      assert %{"walk" => nil, "last_touch" => %{"board_id" => id}} = state(token)
      assert id == board.id
    end

    test "a pairing another table plays is not taken without saying so", %{board: board} do
      other = fake_dgt("FAKE2")
      token = sign_in()
      no = board.board_no

      assert %{"error" => "occupied", "by" => by} =
               act(token, other, "link", %{board_no: no}) |> json_response(409)

      assert by == board.name
      assert Boards.get!(board.id).board_no == no

      assert act(token, other, "link", %{board_no: no, move: true}).status == 200
      assert Boards.get!(other.id).board_no == no
      assert Boards.get!(board.id).board_no == nil

      assert act(token, other, "unlink").status == 200
      assert Boards.get!(other.id).board_no == nil
    end

    test "nonsense is refused", %{board: board} do
      token = sign_in()
      assert act(token, board, "table", %{table_no: "7"}).status == 422
      assert act(token, board, "link", %{board_no: 0}).status == 422
      assert request(:post, "/hall/number_in_order", %{first: -1}, token).status == 422
    end
  end

  describe "repairs" do
    test "taking back, typing, and a result", %{board: board} do
      play_on("FAKE1", board.id, ["e4", "e5"])
      token = sign_in()

      assert act(token, board, "undo").status == 200
      assert sans(board.id) == ["e4"]

      assert %{"message" => message} =
               act(token, board, "type_moves", %{moves: "1... c5 2. Nf3"}) |> json_response(200)

      assert message =~ "2"
      assert sans(board.id) == ["e4", "c5", "Nf3"]

      assert %{"error" => "refused"} =
               act(token, board, "type_moves", %{moves: "Ke7 Qh9"}) |> json_response(409)

      assert act(token, board, "result", %{result: "1-0"}).status == 200
      eventually(fn -> Boards.snapshot(board.id).result == "1-0" end)
    end

    test "the game ended here, and put back", %{board: board} do
      play_on("FAKE1", board.id, ["e4", "e5", "Nf3"])
      token = sign_in()

      assert %{"removed" => 2, "undo" => undo} =
               act(token, board, "end_here", %{keep: 1}) |> json_response(200)

      assert sans(board.id) == ["e4"]
      assert act(token, board, "put_back", %{undo: undo}).status == 200
      assert sans(board.id) == ["e4", "e5", "Nf3"]

      assert %{"error" => "changed"} =
               act(token, board, "put_back", %{undo: "made up"}) |> json_response(409)
    end

    test "a repair meant for a game that is over is not applied to the next", %{board: board} do
      play_on("FAKE1", board.id, ["e4"])
      token = sign_in()

      assert %{"error" => "changed"} =
               act(token, board, "undo", %{game_no: 9}) |> json_response(409)

      assert sans(board.id) == ["e4"]
    end

    test "a board that is switched off says so", %{board: board} do
      token = sign_in()
      assert act(token, board, "enable", %{on: false}).status == 200

      assert %{"error" => "not_running"} =
               act(token, board, "turn_clock") |> json_response(409)

      assert act(token, board, "enable", %{on: true}).status == 200
    end

    test "playing without a clock, and the round", %{open: open} do
      token = sign_in()

      assert request(:post, "/tournaments/#{open.id}/no_clock", %{on: true}, token).status ==
               200

      assert Tournaments.no_clock?(open.id)

      assert request(:post, "/tournaments/#{open.id}/start_round", %{round: 2}, token).status ==
               200

      assert Tournaments.get(open.id).round == 2
      assert request(:post, "/tournaments/999/follow", %{}, token).status == 404
    end
  end

  describe "with accounts" do
    test "the QR's sign-in code works once; a viewer may look and not touch", %{board: board} do
      _owner = first_owner()
      viewer = user_fixture("viewer@example.org")
      member(Halls.own(), viewer, "viewer")

      assert %{"sign_in" => "code"} = request(:get, "", nil, nil) |> json_response(200)
      assert request(:post, "/session", %{pin: @pin}, nil).status == 401

      code = Accounts.create_qr_token(viewer)

      assert %{"token" => token} =
               request(:post, "/session", %{code: code}, nil) |> json_response(201)

      assert %{"error" => "bad_code"} =
               request(:post, "/session", %{code: code}, nil) |> json_response(401)

      assert %{"boards" => [_], "may" => %{"change" => false}} = state(token)
      assert act(token, board, "flip").status == 403
      assert request(:post, "/hall/walk", %{do: "start"}, token).status == 403
      refute Boards.get!(board.id).flipped

      assert request(:delete, "/session", %{}, token).status == 204
      assert request(:get, "/state", nil, token).status == 401
    end

    test "a token from before there were accounts opens nothing" do
      token = sign_in()
      _owner = first_owner()
      assert request(:get, "/state", nil, token).status == 401
    end
  end
end
