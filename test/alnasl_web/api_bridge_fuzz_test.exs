defmodule AlnaslWeb.ApiBridgeFuzzTest do
  @moduledoc """
  Fuzzes the JSON bodies and frames accepted by Alnasl's machine interfaces:
  the bridge WebSocket (`AlnaslWeb.BridgeSocket`), `/join/:code`,
  `/api/phone/v1/*`, `/takeover/*` and `/support/upload`. No malformed body
  or out-of-range integer may crash a socket or return a 5xx.
  """

  use AlnaslWeb.SiteCase, async: false

  @moduletag :capture_log

  import Phoenix.ConnTest
  import Plug.Conn

  alias Alnasl.{AccessPin, Bridges, DoorGuard, Halls, Support}
  alias Alnasl.Takeover.Cloud
  alias AlnaslWeb.BridgeSocket

  @endpoint AlnaslWeb.Endpoint
  @huge 99_999_999_999_999_999_999_999
  @junk [nil, true, false, 0, -1, @huge, 1.5, "", "bad", [], %{}, %{"a" => [1]}]

  describe "BridgeSocket frames" do
    test "ignores malformed JSON, wrong types and out-of-range sequence numbers" do
      {:ok, join} = Bridges.create_join()

      {:ok, %{bridge: bridge, key: key}} =
        Bridges.redeem(join.code, %{
          "v" => 1,
          "bridge" => "fuzz-uid",
          "name" => "Fuzz",
          "software" => "arkab 0.7"
        })

      {:ok, state} = BridgeSocket.connect(%{})
      {:ok, state} = BridgeSocket.init(state)

      # Garbage before hello never crashes.
      for raw <- ["not json", "[]", "123", ~s({"type": 1}), ~s({"type":"events","events":[]})] do
        assert {:ok, _} = BridgeSocket.handle_in({raw, [opcode: :text]}, state)
      end

      # Bad hello payloads.
      for bad <- [
            %{"type" => "hello", "v" => 1, "bridge" => 123, "key" => "x"},
            %{"type" => "hello", "v" => 1, "bridge" => "fuzz-uid", "key" => %{"a" => 1}},
            %{"type" => "hello", "v" => "1", "bridge" => "fuzz-uid", "key" => key}
          ] do
        assert {:reply, :ok, {:text, _}, _} =
                 BridgeSocket.handle_in({Jason.encode!(bad), [opcode: :text]}, state)
      end

      # Authenticate properly.
      hello = Jason.encode!(%{"type" => "hello", "v" => 1, "bridge" => "fuzz-uid", "key" => key})

      {:reply, :ok, {:text, _welcome}, state} =
        BridgeSocket.handle_in({hello, [opcode: :text]}, state)

      # Malformed authenticated frames never crash.
      frames = [
        %{
          "type" => "boards",
          "boards" => %{"id" => "COM3"},
          "ports" => "bad",
          "recording" => "yes"
        },
        %{"type" => "boards", "boards" => [123, nil, %{"id" => 99}], "ports" => [nil]},
        %{"type" => "reply", "id" => 123, "ok" => "yes", "error" => %{"nested" => 1}},
        %{"type" => "reply", "id" => "c1", "ok" => false, "error" => [1, 2]},
        %{"type" => "events", "events" => "not-a-list"},
        %{
          "type" => "events",
          "events" => [
            123,
            nil,
            %{"s" => @huge, "t" => 1, "id" => "COM3", "e" => %{"k" => "st", "v" => "connected"}}
          ]
        },
        %{
          "type" => "events",
          "events" => [
            %{
              "s" => -5,
              "t" => @huge,
              "id" => "COM3",
              "e" => %{"k" => "clk", "w" => "bad", "b" => nil}
            }
          ]
        },
        %{
          "type" => "events",
          "events" => [%{"s" => 1, "t" => 1, "id" => "COM3", "e" => %{"k" => "rx", "h" => 999}}]
        },
        %{"type" => "unknown_frame", "payload" => @junk}
      ]

      Enum.reduce(frames, state, fn frame, st ->
        case BridgeSocket.handle_in({Jason.encode!(frame), [opcode: :text]}, st) do
          {:ok, next} -> next
          {:reply, :ok, {:text, _}, next} -> next
        end
      end)

      # Valid s: 1 was acked after dropping the undecodable event; @huge was ignored.
      assert Bridges.get(bridge.id).seen_seq == 1
    end
  end

  describe "POST /join/:code" do
    test "never returns 5xx on malformed identity fields" do
      {:ok, join} = Bridges.create_join()

      # Map in software used to raise Protocol.UndefinedError via to_string/1.
      conn =
        build_conn()
        |> put_req_header("content-type", "application/json")
        |> post("/join/#{join.code}", %{
          "v" => 1,
          "bridge" => "uid-join-fuzz",
          "name" => "Hall",
          "software" => %{"nested" => 1}
        })

      assert conn.status == 200

      for val <- @junk do
        conn =
          build_conn()
          |> put_req_header("content-type", "application/json")
          |> post("/join/NO-CODE", %{
            "v" => val,
            "bridge" => val,
            "name" => val,
            "software" => val
          })

        assert conn.status < 500
      end
    end
  end

  describe "/api/phone/v1/*" do
    test "never returns 5xx on malformed JSON bodies across actions" do
      DoorGuard.reset()
      :ok = AccessPin.set("4820 1597")
      on_exit(&DoorGuard.reset/0)

      %{"token" => token} =
        build_conn()
        |> put_req_header("content-type", "application/json")
        |> post("/api/phone/v1/session", %{"pin" => "4820 1597"})
        |> json_response(201)

      {:ok, board} = Boards.create(%{name: "FuzzBoard", port: "FAKE-FUZZ", driver: "simulator"})
      t = Alnasl.Tournaments.default()

      post_json = fn path, body ->
        build_conn()
        |> put_req_header("content-type", "application/json")
        |> put_req_header("authorization", "Bearer " <> token)
        |> post("/api/phone/v1" <> path, body)
      end

      # Non-binary session credentials.
      for bad <- [%{"pin" => %{"a" => 1}}, %{"code" => [1, 2]}, %{}] do
        conn =
          build_conn()
          |> put_req_header("content-type", "application/json")
          |> post("/api/phone/v1/session", bad)

        assert conn.status < 500
      end

      # Board actions with junk / >64-bit integers.
      board_cases = [
        {"link", %{"board_no" => @huge, "round" => @huge}},
        {"table", %{"table_no" => @huge}},
        {"rename", %{"name" => %{"a" => 1}}},
        {"enable", %{"on" => "yes"}},
        {"type_moves", %{"moves" => [1, 2]}},
        {"edit_move", %{"ply" => @huge, "san" => "e4"}},
        {"set_fen", %{"fen" => 123}},
        {"draft", %{"do" => "accept", "draft" => @huge}},
        {"choose", %{"ply" => @huge, "moves" => ["e4"]}},
        {"choose", %{"ply" => 1, "moves" => [123]}},
        {"result", %{"result" => 123}},
        {"end_here", %{"keep" => @huge}},
        {"put_back", %{"undo" => %{"a" => 1}}},
        {"send_this", %{"game" => @huge}}
      ]

      for {action, body} <- board_cases do
        conn = post_json.("/boards/#{board.id}/#{action}", body)
        assert conn.status < 500, "board action #{action} returned #{conn.status}"
      end

      # Tournament actions.
      for {action, body} <- [
            {"start_round", %{"round" => @huge}},
            {"no_clock", %{"on" => 1}},
            {"assign_tables", %{"from" => @huge, "to" => @huge}},
            {"assign_tables", %{"from" => "1", "to" => %{"a" => 1}}}
          ] do
        conn = post_json.("/tournaments/#{t.id}/#{action}", body)
        assert conn.status < 500, "tournament action #{action} returned #{conn.status}"
      end

      # Hall actions (add_board with map name previously crashed via to_string/1).
      for {action, body} <- [
            {"number_in_order", %{"first" => @huge}},
            {"swap", %{"a" => %{"x" => 1}, "b" => [2]}},
            {"walk", %{"do" => "start", "first" => @huge}},
            {"add_board", %{"port" => "", "name" => %{"nested" => 1}}},
            {"add_board", %{"port" => 123, "name" => [1, 2]}},
            {"add_code", %{"code" => %{"a" => 1}}}
          ] do
        conn = post_json.("/hall/#{action}", body)
        assert conn.status < 500, "hall action #{action} returned #{conn.status}"
      end
    end
  end

  describe "/takeover/*" do
    test "never returns 5xx on malformed JSON bodies or nested query params" do
      prev = Application.get_env(:alnasl, :cloud_takeover)
      Application.put_env(:alnasl, :cloud_takeover, true)
      on_exit(fn -> Application.put_env(:alnasl, :cloud_takeover, prev) end)

      hall = Halls.get(Halls.own_id())
      {:ok, join} = Cloud.create_join(hall.id)

      {:ok, %{box: box, key: key}} =
        Cloud.redeem(join.code, %{"uid" => "fuzz-box-1", "name" => "Box", "software" => "alnasl"})

      {:granted, lease, _} = Cloud.claim(box, nil)
      auth = "Bearer " <> key

      # Query params as maps/lists used to crash via to_string/1; huge integers
      # are caught either by SaneNumbers (404) or TakeoverController (422).
      for qs <- [
            "?epoch[a]=1",
            "?epoch=1&after[b]=2",
            "?epoch=#{@huge}",
            "?epoch=1&after=#{@huge}"
          ] do
        status =
          try do
            build_conn()
            |> put_req_header("authorization", auth)
            |> get("/takeover/restore" <> qs)
            |> Map.get(:status)
          rescue
            e -> Plug.Exception.status(e)
          end

        assert status in [404, 422], "restore #{qs} returned #{status}"
      end

      # Malformed lease / events / state bodies.
      bodies = [
        {:post, "/takeover/lease", %{"action" => "claim", "epoch" => @huge, "queued" => @huge}},
        {:post, "/takeover/lease", %{"action" => %{"a" => 1}, "epoch" => "bad"}},
        {:post, "/takeover/events",
         %{
           "epoch" => lease.epoch,
           "events" => [
             %{
               "id" => "fuzz-box-1-#{@huge}",
               "seq" => @huge,
               "kind" => "ply",
               "at" => @huge,
               "data" => %{"san" => "e4"}
             }
           ]
         }},
        {:post, "/takeover/events", %{"epoch" => @huge, "events" => [%{"id" => 1}]}},
        {:put, "/takeover/state", %{"epoch" => @huge, "state" => %{}}},
        {:put, "/takeover/state", %{"epoch" => lease.epoch, "state" => "not-a-map"}}
      ]

      for {method, path, body} <- bodies do
        conn =
          build_conn()
          |> put_req_header("content-type", "application/json")
          |> put_req_header("authorization", auth)
          |> dispatch(@endpoint, method, path, Jason.encode!(body))

        assert conn.status < 500, "#{method} #{path} returned #{conn.status}"
      end
    end
  end

  describe "POST /support/upload" do
    test "handles weird content-types and invalid UTF-8 without 5xx" do
      prev = Application.get_env(:alnasl, :support_uploads)
      Application.put_env(:alnasl, :support_uploads, true)
      on_exit(fn -> Application.put_env(:alnasl, :support_uploads, prev) end)

      for {ct, payload} <- [
            {"application/json", ~s({"a":1})},
            {"text/plain", <<0xFF, 0xFE, 0x00, 0x80>>},
            {"text/plain", ""},
            {"multipart/form-data", ""}
          ] do
        conn =
          build_conn()
          |> put_req_header("content-type", ct)
          |> dispatch(@endpoint, :post, "/support/upload", payload)

        assert conn.status < 500
      end

      assert is_integer(Support.max_bytes())
    end
  end
end
