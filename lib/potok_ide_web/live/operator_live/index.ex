defmodule PotokIdeWeb.OperatorLive.Index do
  @moduledoc """
  `/nadzor`: supervising Potok, for its system administrators only
  (`PotokIde.Operators`; the router and `PotokIdeWeb.OperatorAuth` keep anyone
  else out with 404). The section is in the address (`?tab=`):

    * health: how the machines, the background work, pushes, emails and
      storage are doing;
    * numbers: how many accounts, groups and messages there are and how they
      grow, as sums only;
    * reports: those that reach no group's admin, and those their reporters
      sent to the system administrators too;
    * measures: what the Terms let them do, and the log of what they did,
      which every account reads at `/mere`.

  Nothing here opens a private group: one is seen only through a report from
  it.
  """

  use PotokIdeWeb, :live_view

  alias PotokIdeWeb.ProfileAuth

  @tabs ~w(health numbers reports measures)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      current_profile={@current_profile}
      current_locale={@current_locale}
      available_locales={@available_locales}
      pending_invitations_count={@pending_invitations_count}
      pending_group_join_requests_count={@pending_group_join_requests_count}
      root_group_unread_count={@root_group_unread_count}
      unread_notices_count={@unread_notices_count}
      full_width
    >
      <.page_container id="operator-page">
        <.page_header id="operator-header" icon="hero-shield-check">
          {gettext("Supervision")}
          <:subtitle>
            {gettext(
              "Only system administrators see this page. They act as the profile %{name}, and every measure they take is public.",
              name: @current_profile.username
            )}
          </:subtitle>
        </.page_header>

        <nav
          id="operator-tabs"
          aria-label={gettext("Sections")}
          class="-mx-4 mb-4 flex gap-1.5 overflow-x-auto px-4 pb-1 [scrollbar-width:none] sm:mx-0 sm:flex-wrap sm:px-0"
        >
          <.link
            :for={tab <- tabs()}
            id={"operator-tab-#{tab}"}
            patch={~p"/nadzor?#{[tab: tab]}"}
            aria-current={@tab == tab && "page"}
            class={[
              "inline-flex h-9 shrink-0 items-center gap-1.5 rounded-full border px-3.5 text-sm font-semibold transition duration-150 ease-out active:scale-95 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40",
              if(@tab == tab,
                do: "border-base-content bg-base-content text-base-100 shadow-sm",
                else:
                  "border-base-300 bg-base-100/80 text-base-content/70 hover:border-base-content/25 hover:text-base-content"
              )
            ]}
          >
            <.icon :if={tab == "health"} name="hero-heart" class="size-4" />
            <.icon :if={tab == "numbers"} name="hero-chart-bar" class="size-4" />
            <.icon :if={tab == "reports"} name="hero-flag" class="size-4" />
            <.icon :if={tab == "measures"} name="hero-scale" class="size-4" />
            {tab_label(tab)}
          </.link>
        </nav>

        <section id={"operator-#{@tab}"} aria-labelledby={"operator-tab-#{@tab}"}>
          <p class="rounded-2xl border border-dashed border-base-300 p-6 text-sm text-base-content/60">
            {tab_label(@tab)}
          </p>
        </section>
      </.page_container>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> put_private(:previous_current_profile, socket.assigns.current_profile)
     |> assign(:page_title, gettext("Supervision"))
     |> ProfileAuth.sync_profile_subscription()}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    tab = if params["tab"] in @tabs, do: params["tab"], else: "health"
    {:noreply, assign(socket, :tab, tab)}
  end

  # Being a system administrator goes with the account, so another profile
  # keeps the page; it only acts under the new name.
  @impl true
  def handle_info({:account_profiles_updated, account_id}, socket)
      when socket.assigns.current_scope.account.id == account_id do
    previous_profile = socket.private[:previous_current_profile]

    ProfileAuth.handle_current_profile_change(
      socket,
      fn socket, current_profile ->
        {:noreply,
         socket
         |> put_private(:previous_current_profile, current_profile)
         |> ProfileAuth.sync_profile_subscription(previous_profile)}
      end,
      fn socket ->
        {:noreply,
         socket
         |> put_private(:previous_current_profile, nil)
         |> ProfileAuth.sync_profile_subscription(previous_profile)
         |> push_navigate(to: ~p"/profiles")}
      end
    )
  end

  # The profile's other messages concern the header, which `ProfileAuth` keeps.
  def handle_info(_message, socket), do: {:noreply, socket}

  defp tabs, do: @tabs

  defp tab_label("health"), do: gettext("Health")
  defp tab_label("numbers"), do: gettext("Numbers")
  defp tab_label("reports"), do: gettext("Reports")
  defp tab_label("measures"), do: gettext("Measures")
end
