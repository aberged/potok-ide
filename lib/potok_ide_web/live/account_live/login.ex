defmodule PotokIdeWeb.AccountLive.Login do
  use PotokIdeWeb, :live_view

  alias PotokIde.Accounts.AccountToken

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.guest
      flash={@flash}
      current_locale={@current_locale}
      available_locales={@available_locales}
      about_link={!@current_scope}
      centered
    >
      <Layouts.guest_card
        id="login-magic-card"
        title={if @sent_to, do: gettext("Check your email"), else: gettext("Log in")}
        subtitle={
          cond do
            @sent_to ->
              gettext(
                "If there is a Potok account for %{email}, a sign-in link is on the way.",
                email: @sent_to
              )

            @current_scope ->
              gettext("You need to reauthenticate to perform sensitive actions on your account.")

            true ->
              gettext("Enter your email and we'll send you a sign-in link.")
          end
        }
        invitation_note={!@current_scope}
        terms_note={!@current_scope}
      >
        <div :if={@sent_to} id="login-magic-sent">
          <div class="lp-note">
            <.icon name="hero-envelope" class="lp-accent size-5 shrink-0" />
            <div>
              <p class="font-medium text-base-content">
                {gettext("Open your email and follow the link to log in.")}
              </p>
              <p class="mt-1">
                {ngettext(
                  "The link works for %{count} minute, and only once.",
                  "The link works for %{count} minutes, and only once.",
                  @magic_link_minutes
                )}
              </p>
            </div>
          </div>

          <%!-- A plain POST again, so the rate limit still sees the IP. --%>
          <.form
            for={%{}}
            as={:account}
            id="login_form_magic_resend"
            action={~p"/accounts/log-in/magic-link"}
          >
            <input type="hidden" name="account[email]" value={@sent_to} />
            <.button variant="landing_quiet" class="mt-4 w-full">
              {gettext("Send me another link")}
            </.button>
          </.form>

          <p class="mt-6 text-center text-sm">
            <.link :if={@current_scope} navigate={~p"/groups"} class="lp-link">
              {gettext("Back to Potok")}
            </.link>
            <%!-- Without scripts the link reloads the page and the form waits there. --%>
            <.link
              :if={!@current_scope}
              id="login-magic-another-address"
              href={~p"/accounts/log-in/magic-link"}
              phx-click="edit_address"
              class="lp-link"
            >
              {gettext("Use another address")}
            </.link>
          </p>
        </div>

        <div :if={!@sent_to && @local_mail_note?} class="lp-note mb-6">
          <.icon name="hero-information-circle" class="lp-accent size-5 shrink-0" />
          <div>
            <p>{gettext("You are running the local mail adapter.")}</p>

            <p>
              {gettext("To see sent emails, visit")} <.link href="/dev/mailbox" class="underline">{gettext("the mailbox page")}</.link>.
            </p>
          </div>
        </div>

        <.form
          :if={!@sent_to}
          for={@form}
          id="login_form_magic"
          action={~p"/accounts/log-in/magic-link"}
        >
          <.input
            readonly={!!@current_scope}
            field={@form[:email]}
            id="login_form_magic_email"
            type="email"
            label={gettext("Email")}
            autocomplete="username"
            spellcheck="false"
            required
            phx-mounted={JS.focus()}
          />
          <.button variant="landing" class="group mt-4 w-full">
            {gettext("Log in with email")}
            <.icon
              name="hero-arrow-right"
              class="size-4 transition-transform duration-200 group-hover:translate-x-0.5"
            />
          </.button>
        </.form>

        <p :if={!@sent_to} class="mt-6 text-center text-sm">
          <.link navigate={~p"/accounts/log-in"} class="lp-link">
            {gettext("Use email and password instead")}
          </.link>
        </p>
      </Layouts.guest_card>
    </Layouts.guest>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    sent_to = Phoenix.Flash.get(socket.assigns.flash, :magic_link_sent)

    email =
      sent_to ||
        Phoenix.Flash.get(socket.assigns.flash, :email) ||
        get_in(socket.assigns, [:current_scope, Access.key(:account), Access.key(:email)])

    form = to_form(%{"email" => email}, as: "account")

    # The note about the local mail adapter is switched off for now.
    {:ok,
     assign(socket,
       form: form,
       sent_to: sent_to,
       magic_link_minutes: AccountToken.magic_link_validity_in_minutes(),
       local_mail_note?: local_mail_adapter?() and false
     )}
  end

  # The way back from the "check your email" state: the form, with the address
  # that was sent to already in it.
  @impl true
  def handle_event("edit_address", _params, socket) do
    form = to_form(%{"email" => socket.assigns.sent_to}, as: "account")
    {:noreply, assign(socket, sent_to: nil, form: form)}
  end

  # The form posts to `AccountSessionController.magic_link/2`, which sends the link.

  # defp create_account_from_login_request(email) do
  #   case Accounts.register_account(%{email: email}) do
  #     {:ok, account} ->
  #       account

  #     {:error, _changeset} ->
  #       # In case of race conditions (or invalid email), just fall back.
  #       Accounts.get_account_by_email(email)
  #   end
  # end

  defp local_mail_adapter? do
    Application.get_env(:potok_ide, PotokIde.Mailer)[:adapter] == Swoosh.Adapters.Local
  end
end
