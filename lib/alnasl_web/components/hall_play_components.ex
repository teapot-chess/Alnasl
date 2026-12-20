defmodule AlnaslWeb.HallPlayComponents do
  @moduledoc """
  Setup's half of "one hall, one tournament or one group"
  (`Alnasl.HallPlay`): the question when something arrives that the hall
  does not play, the one when a replacement would move a game under way,
  and the list of what is set aside here, with the way back. The events are
  `AlnaslWeb.SetupLive`'s.
  """

  use AlnaslWeb, :html

  alias Alnasl.Tournaments
  alias AlnaslWeb.SeatingComponents

  @doc "Names, joined: \"Open, U12\"; at most three and a count."
  def names(tournaments),
    do: tournaments |> Enum.map(&(Tournaments.title(&1) || "")) |> SeatingComponents.few_names()

  defp ids(tournaments), do: Enum.map_join(tournaments, ",", & &1.id)

  @doc "What arrived and waits for an answer, a connection at a time."
  attr :waiting, :list, required: true
  attr :may, :boolean, default: false

  def waiting(assigns) do
    ~H"""
    <div
      :for={w <- @waiting}
      id={"hall-waiting-#{w.link && w.link.id}"}
      class="callout"
      role="status"
    >
      <%= cond do %>
        <% w.choose? -> %>
          <b>
            {if w.playing == [],
              do: gettext("Which tournament does this hall play?"),
              else: gettext("This hall is playing %{x}. Replace it?", x: names(w.playing))}
          </b>
          <p class="note">
            {gettext(
              "This connection brings several tournaments, and nothing in it says which belong together. Tick what this hall plays: more than one only when they are one event, like an Open and its under-twelves. The rest stay set aside, and can be played later from here."
            )}
          </p>
          <.form
            :if={@may}
            for={to_form(%{}, as: :choose)}
            id={"hall-choose-#{w.link && w.link.id}"}
            phx-submit="hp_choose"
          >
            <input type="hidden" name="choose[from]" value={ids(w.tournaments)} />
            <label :for={t <- w.tournaments} class="check">
              <input
                type="checkbox"
                name="choose[ids][]"
                value={t.id}
                id={"hall-choose-#{t.id}"}
              />
              {Tournaments.title(t)}
            </label>
            <div class="row">
              <.button id={"hall-choose-play-#{w.link && w.link.id}"} type="submit" small>
                {if w.playing == [],
                  do: gettext("Play these here"),
                  else: gettext("Replace it with these")}
              </.button>
              <.button
                id={"hall-decline-#{w.link && w.link.id}"}
                type="button"
                small
                variant="ghost"
                phx-click="hp_decline"
                phx-value-ids={ids(w.tournaments)}
              >
                {gettext("Not now")}
              </.button>
            </div>
          </.form>
        <% w.playing == [] -> %>
          <b>
            {gettext("%{y} arrived. Play it in this hall?", y: names(w.tournaments))}
          </b>
          <p class="note">
            {gettext(
              "It came through a connection that does not say which tournaments belong together, so it was not put on the boards by itself."
            )}
          </p>
          <div :if={@may} class="row">
            <.button
              id={"hall-play-#{w.link && w.link.id}"}
              small
              phx-click="hp_play"
              phx-value-ids={ids(w.tournaments)}
              phx-value-how="replace"
            >
              {gettext("Play it here")}
            </.button>
            <.button
              id={"hall-decline-#{w.link && w.link.id}"}
              small
              variant="ghost"
              phx-click="hp_decline"
              phx-value-ids={ids(w.tournaments)}
            >
              {gettext("Not now")}
            </.button>
          </div>
        <% true -> %>
          <b>
            {gettext("This hall is playing %{x}. Replace it with %{y}?",
              x: names(w.playing),
              y: names(w.tournaments)
            )}
          </b>
          <p class="note">
            {gettext(
              "A hall plays one tournament, or one group of them. Replacing moves the hall's boards to %{y}; %{x} is set aside here. Its games, PGN and recordings stay, and what waits to be sent still goes. Nothing changes until you say so, and Setup can switch back.",
              x: names(w.playing),
              y: names(w.tournaments)
            )}
          </p>
          <div :if={@may} class="row">
            <.button
              id={"hall-replace-#{w.link && w.link.id}"}
              small
              phx-click="hp_play"
              phx-value-ids={ids(w.tournaments)}
              phx-value-how="replace"
            >
              {gettext("Replace it")}
            </.button>
            <.button
              :if={
                not Alnasl.HallPlay.group_link?(w.link) and
                  Enum.any?(w.playing, &(&1.link_id == w.link.id))
              }
              id={"hall-alongside-#{w.link && w.link.id}"}
              small
              variant="ghost"
              phx-click="hp_play"
              phx-value-ids={ids(w.tournaments)}
              phx-value-how="alongside"
            >
              {gettext("Play both: they are one event")}
            </.button>
            <.button
              id={"hall-decline-#{w.link && w.link.id}"}
              small
              variant="ghost"
              phx-click="hp_decline"
              phx-value-ids={ids(w.tournaments)}
            >
              {gettext("Not now")}
            </.button>
          </div>
      <% end %>
    </div>
    """
  end

  @doc """
  A replacement that waits for one more answer: playing a tournament in
  another hall, which plays something else, or boards that would move with
  a game under way.
  """
  attr :pending, :map, default: nil

  def pending(assigns) do
    ~H"""
    <div :if={@pending} id="hall-pending" class="callout" role="alert">
      <%= if @pending.busy == [] do %>
        <b>
          {gettext("%{hall} is playing %{x}. Replace it with %{y} there?",
            hall: @pending.hall_name,
            x: names(@pending.playing),
            y: names(@pending.chosen)
          )}
        </b>
        <p class="note">
          {gettext(
            "The boards of that hall move to %{y}; %{x} is set aside there, games and all.",
            x: names(@pending.playing),
            y: names(@pending.chosen)
          )}
        </p>
        <div class="row">
          <.button id="hall-pending-yes" small phx-click="hp_confirm">
            {gettext("Replace it")}
          </.button>
          <.button id="hall-pending-no" small variant="ghost" phx-click="hp_cancel">
            {gettext("Cancel")}
          </.button>
        </div>
      <% else %>
        <b>
          {ngettext(
            "A game is under way on a board that would move to %{y}. What are its moves?",
            "Games are under way on %{count} boards that would move to %{y}. What are their moves?",
            length(@pending.busy),
            y: names(@pending.chosen)
          )}
        </b>
        <ul class="note">
          <li :for={b <- @pending.busy} id={"hall-busy-#{b.board.id}"}>
            {gettext("%{board}: %{n} moves, board %{no} of round %{r} in %{t}",
              board: b.board.name || "",
              n: length(Alnasl.Games.plies(b.game)),
              no: b.board.board_no,
              r: b.board.round,
              t: (b.tournament && Tournaments.title(b.tournament)) || ""
            )}
          </li>
        </ul>
        <div class="row">
          <.button id="hall-carry-adopt" small phx-click="hp_carry" phx-value-carry="adopt">
            {gettext("They are the new tournament's games on those tables")}
          </.button>
          <.button
            id="hall-carry-fresh"
            small
            variant="ghost"
            phx-click="hp_carry"
            phx-value-carry="fresh"
          >
            {gettext("Close them without a result and start fresh")}
          </.button>
          <.button id="hall-pending-no" small variant="ghost" phx-click="hp_cancel">
            {gettext("Cancel")}
          </.button>
        </div>
      <% end %>
    </div>
    """
  end

  @doc "What is set aside in this hall, why, and the way back."
  attr :aside, :list, required: true
  attr :playing, :list, default: []
  attr :may, :boolean, default: false

  def aside_list(assigns) do
    ~H"""
    <div :if={@aside != []} id="hall-aside" class="tfold">
      <b>{gettext("Set aside in this hall")}</b>
      <p class="note">
        {gettext(
          "Not played here, nothing deleted: their games, PGN and recordings stay, and what waited to be sent still goes."
        )}
      </p>
      <ul class="trows">
        <li :for={a <- @aside} id={"aside-#{a.tournament.id}"} class="trow">
          <div class="trow-head">
            <b class="trow-name">{Tournaments.title(a.tournament)}</b>
            <span id={"aside-note-#{a.tournament.id}"} class="trow-meta">
              {note(a.note)}
            </span>
            <.link
              id={"aside-pgn-#{a.tournament.id}"}
              href={~p"/files/t/#{a.tournament.id}/tournament"}
              class="linkish"
            >
              {gettext("Its games (PGN)")}
            </.link>
            <.button
              :if={@may and not a.tournament.gone}
              id={"aside-play-#{a.tournament.id}"}
              small
              variant="ghost"
              phx-click="hp_play"
              phx-value-ids={a.tournament.id}
              phx-value-how={if same_group?(a.tournament, @playing), do: "alongside", else: "replace"}
            >
              {if @playing == [] or same_group?(a.tournament, @playing),
                do: gettext("Play it here"),
                else: gettext("Play it instead of %{x}", x: names(@playing))}
            </.button>
          </div>
        </li>
      </ul>
    </div>
    """
  end

  # Of the group the hall plays: brought back beside it, not in its place.
  defp same_group?(t, playing) do
    group? = Alnasl.HallPlay.group_link?(Tournaments.link_of(t))
    group? and Enum.any?(playing, &(Alnasl.HallPlay.unit(&1) == Alnasl.HallPlay.unit(t)))
  end

  @doc """
  After a connection was added: " " and what of it waits for an answer
  below, or "" when it brought nothing the hall does not play.
  """
  def waiting_words(%Alnasl.Tournaments.Link{} = link) do
    hall_id = link.hall_id || Alnasl.Halls.own_id()

    case Enum.find(Alnasl.HallPlay.waiting(hall_id), &(&1.link && &1.link.id == link.id)) do
      nil ->
        ""

      %{choose?: true} ->
        " " <>
          gettext(
            "It brings several tournaments: say in Setup, Tournaments, which one this hall plays. Nothing is on the boards until then."
          )

      %{playing: []} ->
        " " <> gettext("Say in Setup, Tournaments, whether this hall plays it.")

      %{playing: playing} ->
        " " <>
          gettext(
            "This hall is playing %{x}: say in Setup, Tournaments, whether this replaces it. Nothing changes until then.",
            x: names(playing)
          )
    end
  end

  def waiting_words(_none), do: ""

  defp note("new"), do: gettext("Arrived while the hall played something else.")
  defp note("declined"), do: gettext("Arrived while the hall played something else; not now.")
  defp note("replaced"), do: gettext("Replaced by another tournament.")
  defp note("stopped"), do: gettext("Stopped in this hall.")

  defp note("upgrade"),
    do:
      gettext(
        "Set aside when Alnasl was updated: the hall played more than one tournament that had nothing to do with the others, and kept the one its boards were on."
      )

  defp note(_other), do: gettext("Set aside.")
end
