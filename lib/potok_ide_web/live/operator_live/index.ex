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

  alias PotokIde.Operators.{Health, Measures, Stats}
  alias PotokIdeWeb.GroupLive.Show.CalendarState
  alias PotokIde.Social.ValueReports
  alias PotokIdeWeb.OperatorLive.{HealthTab, MeasureDialog, MeasuresTab, NumbersTab, ReportsTab}
  alias PotokIdeWeb.ProfileAuth

  @tabs ~w(health numbers reports measures)

  # How often the health section reads itself again while it is open.
  @health_every :timer.seconds(10)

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
      operator_reports_count={@reports_count}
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
            <span
              :if={tab == "reports" and @reports_count > 0}
              id="operator-reports-count"
              class="inline-flex min-w-5 items-center justify-center rounded-full bg-error px-1.5 text-xs font-bold text-error-content"
            >
              {@reports_count}
            </span>
          </.link>
        </nav>

        <section id={"operator-#{@tab}"} aria-labelledby={"operator-tab-#{@tab}"}>
          <%= case @tab do %>
            <% "health" -> %>
              <HealthTab.health health={@health} locale={@current_locale} zone={@time_zone} />
            <% "numbers" -> %>
              <NumbersTab.numbers stats={@stats} locale={@current_locale} zone={@time_zone} />
            <% "reports" -> %>
              <ReportsTab.reports reports={@reports} />
            <% "measures" -> %>
              <MeasuresTab.measures data={@measures} find={@find} zone={@time_zone} />
          <% end %>
        </section>
      </.page_container>

      <MeasureDialog.dialog measure={@measure} />
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> put_private(:previous_current_profile, socket.assigns.current_profile)
     |> assign(:page_title, gettext("Supervision"))
     |> assign(:time_zone, CalendarState.connect_time_zone(socket))
     |> assign(health: nil, stats: nil, reports: nil, measures: nil, tab: nil)
     |> assign(find: nil, measure: nil)
     |> assign(:reports_count, ValueReports.operator_open_count())
     |> subscribe()
     |> ProfileAuth.sync_profile_subscription()}
  end

  defp subscribe(socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(PotokIde.PubSub, ValueReports.operators_topic())
      Phoenix.PubSub.subscribe(PotokIde.PubSub, Measures.topic())
    end

    socket
  end

  @impl true
  def handle_params(params, _uri, socket) do
    tab = if params["tab"] in @tabs, do: params["tab"], else: "health"
    {:noreply, socket |> assign(:tab, tab) |> load(tab)}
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

  def handle_info(:health, %{assigns: %{tab: "health"}} = socket),
    do: {:noreply, load(socket, "health")}

  # A report came, went, or another system administrator dismissed one.
  def handle_info(:operator_reports_changed, socket) do
    socket = assign(socket, :reports_count, ValueReports.operator_open_count())
    {:noreply, if(socket.assigns.tab == "reports", do: load(socket, "reports"), else: socket)}
  end

  # A system administrator took a measure, here or on another page.
  def handle_info(:operator_measures_changed, socket),
    do:
      {:noreply, if(socket.assigns.tab == "measures", do: load(socket, "measures"), else: socket)}

  # The profile's other messages concern the header, which `ProfileAuth` keeps;
  # a late `:health` finds another section open and stops.
  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def handle_event("operator_report_dismiss", %{"id" => id}, socket) do
    %{current_scope: scope, current_profile: profile} = socket.assigns

    case parse_id(id) &&
           ValueReports.operator_dismiss(scope, profile, parse_id(id)) do
      :ok ->
        {:noreply,
         socket
         |> load("reports")
         |> assign(:reports_count, ValueReports.operator_open_count())
         |> put_flash(:info, gettext("The report is dismissed. The message stays."))}

      _gone ->
        {:noreply, load(socket, "reports")}
    end
  end

  def handle_event("measure_find", %{"query" => query}, socket) when is_binary(query) do
    query = String.slice(query, 0, 500)

    result =
      case Measures.find(query) do
        {:ok, target} -> {:ok, target}
        {:error, :not_found} -> :not_found
      end

    {:noreply, assign(socket, :find, %{query: query, result: result})}
  end

  def handle_event("measure_open", %{"kind" => kind, "id" => id}, socket) do
    case parse_id(id) && Measures.target(kind, parse_id(id)) do
      {:ok, target} ->
        form = to_form(%{"rule" => "", "duration" => "7", "note" => ""}, as: :measure)

        {:noreply,
         assign(socket, :measure, %{kind: kind, target: target, form: form, error: nil})}

      _gone ->
        {:noreply,
         socket
         |> reload()
         |> put_flash(:error, gettext("It is gone already."))}
    end
  end

  def handle_event("measure_close", _params, socket),
    do: {:noreply, assign(socket, :measure, nil)}

  def handle_event("measure_submit", %{"measure" => params}, %{assigns: %{measure: %{}}} = socket) do
    %{measure: measure, current_scope: scope, current_profile: actor} = socket.assigns
    rule = params["rule"]
    note = params["note"]

    result =
      case measure do
        %{kind: "remove_value", target: %{value: value}} ->
          Measures.remove_value(scope, actor, value.id, rule, note)

        %{kind: "remove_group", target: %{group: group}} ->
          Measures.remove_group(scope, actor, group.id, rule, note)

        %{kind: "suspend", target: %{profile: profile}} ->
          Measures.suspend(scope, actor, profile.id, params["duration"], rule, note)

        %{kind: "lift", target: %{profile: profile}} ->
          Measures.lift(scope, actor, profile.id, note)
      end

    case result do
      {:ok, _action} ->
        {:noreply,
         socket
         |> assign(measure: nil, find: nil)
         |> reload()
         |> put_flash(:info, done(measure.kind))}

      {:error, reason} ->
        form = to_form(params, as: :measure)
        {:noreply, assign(socket, :measure, %{measure | form: form, error: refusal(reason)})}
    end
  end

  def handle_event("measure_submit", _params, socket), do: {:noreply, socket}

  # What a section shows is read once the page is connected; the health
  # section again every ten seconds while it stays open.
  defp load(socket, tab) do
    if connected?(socket), do: read(socket, tab), else: socket
  end

  defp read(socket, "health") do
    if timer = socket.private[:health_timer], do: Process.cancel_timer(timer)

    socket
    |> assign(:health, Health.snapshot())
    |> put_private(:health_timer, Process.send_after(self(), :health, @health_every))
  end

  defp read(socket, "numbers"), do: assign(socket, :stats, Stats.overview())

  defp read(socket, "reports"), do: assign(socket, :reports, ValueReports.list_for_operators())

  defp read(socket, "measures"),
    do: assign(socket, :measures, %{log: Measures.log(), suspensions: Measures.suspensions()})

  # After a measure: the open section and the count of reports, which one
  # may have taken with its message.
  defp reload(socket) do
    socket
    |> assign(:reports_count, ValueReports.operator_open_count())
    |> load(socket.assigns.tab)
  end

  defp done("remove_value"), do: gettext("The message is removed, and the measure is in the log.")
  defp done("remove_group"), do: gettext("The group is removed, and the measure is in the log.")
  defp done("suspend"), do: gettext("The account is suspended, and the measure is in the log.")
  defp done("lift"), do: gettext("The suspension is lifted, and the measure is in the log.")

  defp refusal(:rule), do: gettext("Pick the rule of the Terms it breaks.")
  defp refusal(:duration), do: gettext("Pick how long the suspension holds.")
  defp refusal(:not_found), do: gettext("It is gone already.")
  defp refusal(:not_permitted), do: gettext("Only a system administrator may do this.")

  defp refusal(:not_reachable),
    do: gettext("A private group is reached only through a report sent to you from it.")

  defp refusal(:decision),
    do: gettext("This message carries the decision of a poll, so it stays.")

  defp refusal(:cannot_delete_root_group), do: gettext("The root group is never removed.")

  defp refusal(:not_removable),
    do: gettext("A direct conversation, a thread or an app's record is not removed as a group.")

  defp refusal(:no_accounts), do: gettext("No account holds this profile.")
  defp refusal(:operator), do: gettext("A system administrator's account is never suspended.")
  defp refusal(:not_suspended), do: gettext("The account is not suspended.")
  defp refusal(_other), do: gettext("It could not be done. Try again.")

  defp parse_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {id, ""} -> id
      _other -> nil
    end
  end

  defp parse_id(_id), do: nil

  defp tabs, do: @tabs

  defp tab_label("health"), do: gettext("Health")
  defp tab_label("numbers"), do: gettext("Numbers")
  defp tab_label("reports"), do: gettext("Reports")
  defp tab_label("measures"), do: gettext("Measures")
end
