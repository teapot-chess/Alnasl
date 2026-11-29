defmodule AlnaslWeb.UpdateFromNetworkTest do
  @moduledoc """
  On a box without accounts, a browser on the hall's network that gave the
  PIN may start an update, by typing the PIN once more at the moment it is
  applied - through the door's own count. Nothing else that is the box's
  own opens up. And a page that asked for an update looks at what became of
  it, instead of saying "Downloading and installing" until the end of time.
  """

  use AlnaslWeb.SiteCase

  alias Alnasl.{AccessPin, DoorGuard, FakeReleases, Log, Updates}
  alias Alnasl.Accounts.Scope
  alias Alnasl.Updates.Checker
  alias AlnaslWeb.{Permit, SetupLive, UpdatePin}

  @pin "zq-7731 pin"
  @far_ip {192, 168, 1, 77}

  setup do
    DoorGuard.reset()
    :ok = AccessPin.set(@pin)
    start_supervised!(FakeReleases)
    FakeReleases.install()
    Checker.forget()
    test = self()
    Application.put_env(:alnasl, :updates_stop_fun, &send(test, {:stopped, &1}))
    Application.put_env(:alnasl, :updates_stop_delay, 0)

    on_exit(fn ->
      DoorGuard.reset()
      FakeReleases.uninstall()
      Checker.forget()
      Application.put_env(:alnasl, :install_kind, :manual)
      Application.delete_env(:alnasl, :updates_stop_fun)
      Application.delete_env(:alnasl, :updates_stop_delay)
      Application.delete_env(:alnasl, :update_status_file)
      Application.delete_env(:alnasl, :update_wait)
      File.rm_rf!(Updates.request_dir())
    end)

    :ok
  end

  defp far(conn) do
    %{conn | remote_ip: @far_ip}
    |> Plug.Test.put_peer_data(%{address: @far_ip, port: 50_000, ssl_cert: nil})
  end

  defp unlocked(conn) do
    conn
    |> far()
    |> post(~p"/unlock", %{"pin" => @pin})
    |> recycle()
    |> far()
  end

  defp newer do
    version = Version.parse!(Updates.current_version())
    "#{version.major}.#{version.minor + 1}.0"
  end

  defp heard_of_one(kind \\ :velopack) do
    Application.put_env(:alnasl, :install_kind, kind)
    FakeReleases.publish(newer())
    {:ok, _info} = Checker.check_now()
    :ok
  end

  defp at_the_question(conn) do
    {:ok, view, _html} = live(unlocked(conn), ~p"/setup/updates")
    view |> element("#update-start") |> render_click()
    view
  end

  describe "from a browser that gave the PIN" do
    test "the button is there, and the PIN is asked again before installing", %{conn: conn} do
      heard_of_one()
      {:ok, view, _html} = live(unlocked(conn), ~p"/setup/updates")

      assert has_element?(view, "#update-from-network")
      assert has_element?(view, "#update-start")
      # The settings stay the box's.
      refute has_element?(view, "#update-mode-form")
      refute has_element?(view, "#check-update")

      view |> element("#update-start") |> render_click()
      assert has_element?(view, "#update-pin-form #update-pin[type=password]")
      refute has_element?(view, "#update-yes[phx-click]")
      refute render(view) =~ @pin
    end

    test "the right PIN installs, and the log says from where", %{conn: conn} do
      heard_of_one()
      view = at_the_question(conn)

      view |> form("#update-pin-form", %{pin: @pin}) |> render_submit()

      assert_receive {:stopped, 90}
      assert has_element?(view, "#update-going")
      refute render(view) =~ @pin

      assert %{"from" => "192.168.1.77", "version" => version} =
               Log.list()
               |> Enum.find(&(&1.kind == "update.requested"))
               |> Map.fetch!(:data)
               |> Jason.decode!()

      assert version == newer()
    end

    test "a wrong PIN installs nothing, says so, and is the door's wrong PIN", %{conn: conn} do
      heard_of_one()
      view = at_the_question(conn)

      view |> form("#update-pin-form", %{pin: "not-it-123"}) |> render_submit()

      assert has_element?(view, "#update-pin-error")
      assert has_element?(view, "#update-pin-form")
      refute has_element?(view, "#update-going")
      refute_receive {:stopped, _code}, 100

      kinds = Enum.map(Log.list(), & &1.kind)
      assert "door.refused" in kinds
      refute "update.requested" in kinds

      text = Log.list() |> Enum.map_join(" ", &(&1.data || ""))
      refute text =~ "not-it-123"
      refute text =~ @pin
    end

    test "a hand-made event without the PIN is refused, forced or not", %{conn: conn} do
      heard_of_one()
      {:ok, view, _html} = live(unlocked(conn), ~p"/setup/updates")

      for params <- [%{}, %{"force" => "yes"}, %{"pin" => ""}, %{"pin" => ["x"]}] do
        render_hook(view, "update_apply", params)
        refute has_element?(view, "#update-going")
      end

      refute_receive {:stopped, _code}, 100
      refute "update.requested" in Enum.map(Log.list(), & &1.kind)
    end

    test "wrong PINs here make the address wait, here and at the door", %{conn: conn} do
      heard_of_one()
      view = at_the_question(conn)

      for _ <- 1..5, do: view |> form("#update-pin-form", %{pin: "wrong!"}) |> render_submit()

      # The right one, while the address waits, is not even compared.
      view |> form("#update-pin-form", %{pin: @pin}) |> render_submit()
      assert has_element?(view, "#update-pin-error", "Too many")
      refute_receive {:stopped, _code}, 100

      assert conn |> far() |> post(~p"/unlock", %{"pin" => @pin}) |> response(429) =~ "Too many"
      assert "door.throttled" in Enum.map(Log.list(), & &1.kind)
    end

    test "\"Install anyway\" during a game asks for the PIN too, and keeps the warning", %{
      conn: conn
    } do
      heard_of_one()
      board = fake_dgt("FAKE1", %{round: 1, board_no: 3})
      eventually(fn -> Boards.snapshot(board.id).connected? end)
      play_on("FAKE1", board.id, ~w(e4 e5))

      view = at_the_question(conn)
      assert has_element?(view, "#update-games", "board 3")
      assert has_element?(view, "#update-force-form #update-force[data-confirm]")

      view |> form("#update-force-form", %{pin: "nope-nope"}) |> render_submit()
      assert has_element?(view, "#update-force-pin-error")
      refute_receive {:stopped, _code}, 100

      view |> form("#update-force-form", %{pin: @pin}) |> render_submit()
      assert_receive {:stopped, 90}
      assert has_element?(view, "#update-going")
    end

    test "the PIN is filtered from what LiveView logs" do
      assert Phoenix.Logger.filter_values(%{"pin" => @pin, "force" => "yes"}) ==
               %{"pin" => "[FILTERED]", "force" => "yes"}
    end

    test "the rest of the box's own is still the box's own", %{conn: conn} do
      heard_of_one()
      Updates.put_mode("ask")
      {:ok, view, _html} = live(unlocked(conn), ~p"/setup/updates")

      render_hook(view, "save_update_mode", %{"mode" => "never"})
      assert Updates.mode() == "ask"
      render_hook(view, "update_never", %{})
      assert Updates.mode() == "ask"

      tracker = Alnasl.Settings.get("tracker")
      render_hook(view, "reset_tracker", %{})
      assert Alnasl.Settings.get("tracker") == tracker

      render_hook(view, "save_pin", %{"door" => %{"pin" => "taken over"}})
      assert AccessPin.current() == @pin
      refute_receive {:stopped, _code}, 100
    end
  end

  describe "the door, as the rules have it" do
    @open %Scope{open?: true}

    test "only the update's three events go through the PIN, and only on Setup" do
      for event <- ~w(update_start update_cancel update_apply) do
        assert UpdatePin.door?(@open, SetupLive, event, %{local?: false})
        refute UpdatePin.door?(@open, SetupLive, event, %{local?: true})
        refute UpdatePin.door?(%Scope{admin?: true}, SetupLive, event, %{local?: false})
      end

      for event <-
            ~w(save_update_mode check_update reset_tracker update_later update_never save_pin) do
        refute UpdatePin.door?(@open, SetupLive, event, %{local?: false}), event
      end

      refute UpdatePin.door?(@open, AlnaslWeb.SpareLive, "pair", %{local?: false})
      refute UpdatePin.door?(@open, AlnaslWeb.SystemLive, "send_now", %{local?: false})
      # The predicate itself still says no: the PIN is the only way past it.
      refute Permit.allowed?(@open, SetupLive, "update_apply", %{}, %{local?: false})
    end
  end

  describe "a box with no PIN" do
    test "says why there is no button, and refuses the events", %{conn: conn} do
      heard_of_one(:systemd)
      {:ok, view, _html} = live(unlocked(conn), ~p"/setup/updates")
      assert has_element?(view, "#update-start")

      # A PIN file that went missing behind the box's back.
      File.rm!(AccessPin.path())
      AccessPin.forget()
      send(view.pid, :update_changed)

      assert has_element?(view, "#update-box-only", "sudo /opt/alnasl/update.sh")
      refute has_element?(view, "#update-start")
      refute has_element?(view, "#update-from-network")

      render_hook(view, "update_start", %{})
      refute has_element?(view, "#update-confirm")
      render_hook(view, "update_apply", %{"pin" => @pin})
      refute has_element?(view, "#update-going")
      refute File.exists?(Path.join(Updates.request_dir(), "request"))
    after
      AccessPin.set(@pin)
    end
  end

  describe "after the yes" do
    defp fast_polls(more \\ []),
      do: Application.put_env(:alnasl, :update_wait, Keyword.merge([poll_ms: 20], more))

    defp asked_on_the_box(conn) do
      {:ok, view, _html} = live(conn, ~p"/setup/updates")
      view |> element("#update-start") |> render_click()
      view |> element("#update-yes") |> render_click()
      assert has_element?(view, "#update-going")
      view
    end

    # As update.sh writes it: a new file, renamed over the old.
    defp updater_says(file, line) do
      File.write!(file <> ".new", line <> "\n")
      File.rename!(file <> ".new", file)
    end

    @tag :tmp_dir
    test "a failure of this update is shown, and the waiting ends", %{conn: conn, tmp_dir: dir} do
      file = Path.join(dir, "status")
      Application.put_env(:alnasl, :update_status_file, file)
      fast_polls()
      heard_of_one(:systemd)

      view = asked_on_the_box(conn)
      updater_says(file, "failed #{newer()} the download did not succeed; nothing was changed")

      eventually_html(view, &(&1 =~ ~s(id="update-failed-now")))
      assert has_element?(view, "#update-failed", "the download did not succeed")
      refute has_element?(view, "#update-going")
      assert has_element?(view, "#update-start")
    end

    @tag :tmp_dir
    test "an earlier run's failure is not taken for this one's", %{conn: conn, tmp_dir: dir} do
      file = Path.join(dir, "status")
      updater_says(file, "failed #{newer()} an old story from yesterday")
      Application.put_env(:alnasl, :update_status_file, file)
      fast_polls()
      heard_of_one(:systemd)

      {:ok, view, _html} = live(conn, ~p"/setup/updates")
      assert has_element?(view, "#update-failed", "an old story")
      view |> element("#update-start") |> render_click()
      view |> element("#update-yes") |> render_click()

      # Several looks later, still waiting: the file is the same file.
      for _ <- 1..5 do
        send(view.pid, :update_poll)
        _ = render(view)
      end

      assert has_element?(view, "#update-going")
      refute has_element?(view, "#update-failed-now")

      updater_says(file, "failed #{newer()} the new version did not answer within 90 seconds")
      eventually_html(view, &(&1 =~ ~s(id="update-failed-now")))
      assert has_element?(view, "#update-failed", "did not answer")
    end

    test "a request nothing picks up is said, with what to check, and can be taken back", %{
      conn: conn
    } do
      fast_polls(unpicked_s: 0)
      heard_of_one(:systemd)

      view = asked_on_the_box(conn)
      eventually_html(view, &(&1 =~ ~s(id="update-stuck-unpicked")))
      assert has_element?(view, "#update-stuck-unpicked", "systemctl status alnasl-update.path")

      view |> element("#update-stop-waiting") |> render_click()
      refute has_element?(view, "#update-going")
      refute Updates.request_pending?()
    end

    test "still this version after the updater's own time is said plainly", %{conn: conn} do
      fast_polls(silent_s: 0, unpicked_s: 3_600)
      heard_of_one(:systemd)

      view = asked_on_the_box(conn)
      eventually_html(view, &(&1 =~ ~s(id="update-stuck-silent")))
      assert has_element?(view, "#update-stuck-silent", "journalctl -u alnasl-update")
    end
  end
end
