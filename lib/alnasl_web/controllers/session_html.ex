defmodule AlnaslWeb.SessionHTML do
  @moduledoc """
  The sign-in page. On the web edition it has the hall beside it
  (`AlnaslWeb.LoginScene`); a box in a hall keeps the plain door.
  """

  use AlnaslWeb, :html

  def qr(assigns) do
    ~H"""
    <Layouts.door flash={@flash} id="log-in-qr" title={gettext("Sign in")}>
      <div class="stack">
        <p class="note">{gettext("Sign in on this phone with the code you scanned?")}</p>

        <.form
          for={%{}}
          id="log-in-qr-form"
          action={~p"/log-in/qr/#{@token}"}
          method="post"
          class="stack"
        >
          <input type="hidden" name="to" value={@to} />
          <.button id="log-in-qr-submit" variant="primary" type="submit">
            {gettext("Sign in")}
          </.button>
        </.form>
      </div>
    </Layouts.door>
    """
  end

  def new(assigns) do
    ~H"""
    <Layouts.door flash={@flash} id="log-in" title={gettext("Sign in")}>
      <:beside :if={@server?}>
        <h1 class="door-title">{gettext("Live chess boards, from the hall to the web.")}</h1>
        <p class="door-sub">
          {gettext(
            "A piece moves on the board in the hall, and every screen has it at once. The arbiter sees which board needs a look."
          )}
        </p>
        <AlnaslWeb.LoginScene.hall />
      </:beside>

      <div class="stack">
        <p :if={@server?} id="log-in-invitation-only" class="note">
          {gettext(
            "This Alnasl is reached by invitation. An admin or a hall's owner sends you a link; a 02cloud login alone does not get you in."
          )}
        </p>

        <%!-- An address of 02cloud's own domain turns the button into "Sign in
              with 02cloud" while it is typed, in the browser (`.CloudAddress`). --%>
        <.form
          for={@form}
          id="log-in-form"
          action={if @password_only?, do: ~p"/log-in?with=password", else: ~p"/log-in"}
          class="stack"
          phx-hook={@domains != [] && inspect(__MODULE__) <> ".CloudAddress"}
          data-domains={Enum.join(@domains, " ")}
        >
          <.input
            field={@form[:email]}
            type="text"
            label={gettext("Email address")}
            autocomplete="username"
            required
          />
          <.input
            field={@form[:password]}
            type="password"
            label={gettext("Password")}
            autocomplete="current-password"
            required
          />
          <p :if={@error} id="log-in-error" class="error" role="alert">{@error}</p>
          <.button id="log-in-submit" variant="primary" type="submit">
            <span class="unless-cloud">{gettext("Sign in")}</span>
            <span :if={@domains != []} class="when-cloud">{gettext("Sign in with 02cloud")}</span>
          </.button>
          <p :if={@domains != []} class="note when-cloud">
            <.link id="log-in-without-cloud" href={~p"/log-in?with=password"}>
              {gettext("02cloud does not answer? Sign in with a password.")}
            </.link>
          </p>
        </.form>

        <p :if={@password_only?} id="log-in-password-only" class="note">
          {gettext(
            "For when 02cloud does not answer: every address signs in with its password here. An admin without one gets a temporary password from whoever runs the server."
          )}
          <.link id="log-in-with-cloud" href={~p"/log-in"}>{gettext("Back to 02cloud")}</.link>
        </p>

        <script :type={Phoenix.LiveView.ColocatedHook} name=".CloudAddress">
          // The same rule as `Alnasl.Keycloak.address?/1`. It only dresses the form:
          // the controller decides where it goes.
          export default {
            mounted() {
              this.dress = () => {
                const parts = this.el.querySelector("[autocomplete=username]").value.split("@")
                const cloud = parts.length === 2 &&
                  this.el.dataset.domains.split(" ").includes(parts[1].trim().toLowerCase())
                this.el.classList.toggle("is-cloud", cloud)
                this.el.querySelector("input[type=password]").disabled = cloud
              }
              // A browser that fills in the address does not always say "input", and
              // going back to the page says neither.
              this.el.addEventListener("input", this.dress)
              this.el.addEventListener("change", this.dress)
              window.addEventListener("pageshow", this.dress)
              this.dress()
            },

            destroyed() {
              window.removeEventListener("pageshow", this.dress)
            },
          }
        </script>

        <p class="note">
          {gettext(
            "Forgot your password? Alnasl sends no mail: an admin can give you a temporary one."
          )}
        </p>
      </div>
    </Layouts.door>
    """
  end
end
