defmodule AlnaslWeb.UpdatePin do
  @moduledoc """
  The one box-only thing a browser on the hall's network may do on a box
  without accounts: start an update - and only by typing the PIN again at
  the moment it is applied.

  Being past the PIN says that somebody, some time, typed it into this
  browser. That is enough to renumber boards; it is not enough to stop the
  box for a minute and swap its program, which is the one thing a phone
  left on a table should not be able to do for whoever picks it up. So the
  PIN is asked once more, on every apply, here on the server: never a flag
  the page sends, never something the session remembers. A hand-made
  `update_apply` without it is refused like a wrong one.

  The PIN goes through `Alnasl.DoorGuard.verify/2`, the door's own count,
  so the update form is not a second place to guess at: wrong PINs here
  make the same address wait as wrong PINs at the door, and the box-wide
  cap covers both. It is compared and dropped - it is not assigned, not
  logged (the `pin` parameter is in `:filter_parameters`), not flashed. The
  page that asked is told to apply by a message of its own, which carries
  no PIN, so that whatever goes wrong while applying cannot print the PIN
  in a crash report along with the event.

  Everything else that is the box's own (`AlnaslWeb.Permit.box_only?/2`) stays
  the box's own browser's: the tracker's reset, the cloud pairing, the
  off-site backup, the PIN and the network, and the update settings.
  """

  use Gettext, backend: AlnaslWeb.Gettext

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [put_flash: 3]

  alias Alnasl.{AccessPin, DoorGuard, Log}
  alias Alnasl.Accounts.Scope

  # "Download and install..." asks nothing yet and "Not now" takes nothing
  # back; only the apply is the update.
  @steps ~w(update_start update_cancel)
  @apply "update_apply"

  @doc "The Setup events this door is for."
  def events, do: [@apply | @steps]

  @doc """
  How this page may update the box:

    * `:box` - as before: the box's own browser, or a box with accounts,
      where the role decides (`AlnaslWeb.Permit`)
    * `:pin` - a browser on the hall's network of a box without accounts,
      which has a PIN: with the PIN again
    * `:none` - the same browser on a box with no PIN in its file: not at all
  """
  def access(%Scope{open?: true}, assigns) do
    cond do
      assigns[:local?] == true -> :box
      AccessPin.set?() -> :pin
      true -> :none
    end
  end

  def access(_scope, _assigns), do: :box

  @doc "Whether this event, on this page, goes through here rather than through the levels."
  def door?(%Scope{open?: true} = scope, AlnaslWeb.SetupLive, event, assigns),
    do: event in events() and access(scope, assigns) != :box

  def door?(_scope, _view, _event, _assigns), do: false

  @doc """
  The `AlnaslWeb.Permit.check/3` of an event `door?/4` said is ours. Only
  `{:halt, socket}` for the apply: a right PIN sends the page
  `{:update_apply, force?, from}`.
  """
  def check(event, params, socket) do
    case access(socket.assigns[:current_scope], socket.assigns) do
      :none ->
        {:halt, put_flash(socket, :error, no_pin_refusal())}

      :pin when event in @steps ->
        {:cont, assign(socket, :update_pin_error, nil)}

      :pin ->
        apply_with_pin(params, socket)
    end
  end

  defp apply_with_pin(params, socket) do
    ip = socket.assigns[:peer_ip] || :unknown
    from = words_for(ip)

    case params do
      %{"pin" => pin} when is_binary(pin) and pin != "" ->
        case DoorGuard.verify(ip, pin) do
          :ok ->
            send(self(), {:update_apply, params["force"] == "yes", from})
            {:halt, assign(socket, :update_pin_error, nil)}

          :wrong ->
            Log.add(:warn, "door.refused", %{from: from})
            {:halt, assign(socket, :update_pin_error, gettext("That is not the PIN."))}

          {:wait, seconds} ->
            Log.add(:warn, "door.throttled", %{from: from})

            {:halt,
             assign(
               socket,
               :update_pin_error,
               ngettext(
                 "Too many wrong PINs. Try again in %{count} second.",
                 "Too many wrong PINs. Try again in %{count} seconds.",
                 seconds
               )
             )}
        end

      # No guess, nothing to count: but nothing installed either.
      _no_pin ->
        {:halt,
         assign(
           socket,
           :update_pin_error,
           gettext("Type the PIN: from another machine it is asked again before installing.")
         )}
    end
  end

  defp words_for(ip) when is_tuple(ip), do: ip |> :inet.ntoa() |> to_string()
  defp words_for(_unknown), do: "?"

  @doc "Why a browser on the network of a box with no PIN may not update it, and what to do instead."
  def no_pin_refusal,
    do:
      gettext(
        "This box has no PIN, so only its own browser may update it. Update from the box itself, or set a PIN there first (Setup, Access)."
      )
end
