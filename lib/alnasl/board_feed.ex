defmodule Alnasl.BoardFeed do
  @moduledoc """
  What passes through a board's process, as it passes: every event of its
  driver, and everything the session made of it. For the Debug page
  (`AlnaslWeb.DebugLive`), which turns it into rows (`Alnasl.DebugRows`).

  Only with Full debug on (`Alnasl.BoardLog.enabled?/0`). Off, a board's
  process looks the setting up in memory and goes on; nothing is made, kept
  or sent. On, it is one message to whoever has the page open: nothing is
  kept here either. What has to be kept is the recording's
  (`Alnasl.Recorder`), which runs whether anybody is looking or not.

  A message is `{:board_feed, board_id, t, item}`, `t` in wall-clock
  milliseconds, as in a recording.
  """

  alias Alnasl.{BoardLog, Position}

  def topic(board_id), do: "board_feed:#{board_id}"
  def subscribe(board_id), do: Phoenix.PubSub.subscribe(Alnasl.PubSub, topic(board_id))
  def unsubscribe(board_id), do: Phoenix.PubSub.unsubscribe(Alnasl.PubSub, topic(board_id))

  @doc "The driver of `board` said something. A loop's sixty \"nothing new\" a second are not news."
  def heard(_board, {:poll, :ok}), do: :ok
  def heard(_board, {:poll, :ok, _n}), do: :ok
  def heard(board, event), do: send_on(board.id, fn -> {:heard, board.flipped, event} end)

  @doc "The session made `events` of it, and `tracker` stands after them."
  def made(board, events, tracker) do
    send_on(board.id, fn -> {:made, events, Position.to_text(tracker.pos.board)} end)
  end

  @doc "How the board is set up from here on: the `cfg` line of its recording."
  def configured(board, cfg), do: send_on(board.id, fn -> {:cfg, cfg} end)

  # Whoever is watching is on this machine, and a board goes on if nobody is.
  defp send_on(board_id, item) do
    if BoardLog.enabled?() do
      message = {:board_feed, board_id, System.os_time(:millisecond), item.()}
      Phoenix.PubSub.local_broadcast(Alnasl.PubSub, topic(board_id), message)
    end

    :ok
  end
end
