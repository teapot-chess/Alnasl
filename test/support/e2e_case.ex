defmodule AlnaslWeb.E2ECase do
  @moduledoc """
  The browser tests (test/e2e): PhoenixTest's pipeline API, driving a real
  Chromium through Playwright against a real listener, with the database in
  the SQL Sandbox exactly as in any other test.

  Tagged `:e2e` and excluded from a plain `mix test`; `mix test.e2e` runs
  them and nothing else. See docs/e2e.md.

  Never `async: true`: the sandbox is shared with every process the browser
  wakes - the LiveViews, the controllers - and shared mode only works when
  nothing else is running beside it.
  """
  use ExUnit.CaseTemplate

  using do
    quote do
      use PhoenixTest.Playwright.Case, async: false

      use AlnaslWeb, :verified_routes

      @moduletag :e2e

      # Here and not in the `setup` below, which comes before Playwright's:
      # what is set up last is undone first, so the boards stop while the
      # test's database is still there.
      setup {AlnaslWeb.E2ECase, :stop_boards_after}
    end
  end

  setup do
    Alnasl.Cache.clear_all()
    on_exit(fn -> Alnasl.Cache.clear_all() end)
    :ok
  end

  @doc """
  A board started in a test runs on after it. The next test would find it on
  its own round 1, board 1: a game being played where it expects an empty one.
  """
  def stop_boards_after(_context), do: on_exit(&Alnasl.HallCase.stop_boards/0)

  setup_all do
    if Application.get_env(:phoenix_test, :base_url) do
      :ok
    else
      raise """
      The browser tests need a listening endpoint and Playwright, which only
      `mix test.e2e` starts (it sets E2E=1 for test/test_helper.exs). See docs/e2e.md.
      """
    end
  end
end
