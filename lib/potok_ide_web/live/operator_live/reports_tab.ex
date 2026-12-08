defmodule PotokIdeWeb.OperatorLive.ReportsTab do
  @moduledoc """
  The reports section of `/nadzor` (`PotokIde.Social.ValueReports`): those
  sent to the system administrators, newest first, each with its message,
  the group it was written in, the reason and the note, never with who
  reported it. A public group leads to the message; a private one is only
  named. The page handles
  `operator_report_dismiss` and the measures each report offers.
  """

  use PotokIdeWeb, :html

  alias PotokIde.Operators.Measures
  alias PotokIde.Social.{Profile, Value, ValueReports}
  alias PotokIdeWeb.GroupLive.Show.Components

  attr :reports, :list, default: nil, doc: "nil until the page is connected"

  def reports(%{reports: nil} = assigns) do
    ~H"""
    <div id="operator-reports-loading" class="space-y-3" aria-busy="true">
      <div :for={_ <- 1..3} class="h-32 animate-pulse rounded-3xl bg-base-200/70"></div>
    </div>
    """
  end

  def reports(assigns) do
    ~H"""
    <p class="mb-3 text-sm text-base-content/60">
      {gettext(
        "Reports their reporters sent to you too, and those from groups with no admin above them. Who reported is not shown."
      )}
    </p>

    <p
      :if={@reports == []}
      id="operator-reports-empty"
      class="rounded-3xl border border-base-300/60 bg-base-100/70 px-4 py-3 text-sm text-base-content/70"
    >
      {gettext("No reports wait for the system administrators.")}
    </p>

    <ul :if={@reports != []} id="operator-report-list" class="space-y-3">
      <li
        :for={report <- @reports}
        id={"operator-report-#{report.id}"}
        class="space-y-2.5 rounded-3xl border border-error/25 bg-gradient-to-br from-error/5 to-base-100 p-4"
      >
        <div class="flex flex-wrap items-center gap-x-2 gap-y-1 text-xs">
          <span class="inline-flex items-center gap-1 rounded-full bg-error/10 px-2 py-0.5 font-semibold text-error">
            <.icon name="hero-flag-micro" class="size-3.5" />
            {ValueReports.reason_label(report.reason)}
          </span>
          <span class="font-semibold text-base-content/75">
            {report.value.group.name}
          </span>
          <span class="text-base-content/60">
            {if(report.value.group.is_public,
              do: gettext("public group"),
              else: gettext("private group")
            )}
          </span>
          <span class="text-base-content/45">·</span>
          <Components.local_time
            id={"operator-report-#{report.id}-time"}
            datetime={report.inserted_at}
          />
        </div>

        <blockquote class="rounded-xl border-l-4 border-base-300 bg-base-200/60 px-3 py-2 text-sm">
          <span class="block text-xs font-semibold text-base-content/70">
            {Profile.display_name(report.value.creator)}
          </span>
          <span class="line-clamp-6 wrap-break-word text-base-content/85">
            {Value.excerpt(report.value, 1000) || gettext("A message")}
          </span>
          <span
            :if={report.value.attachments != []}
            class="mt-1 block text-xs text-base-content/60"
          >
            {ngettext("With %{count} file.", "With %{count} files.", length(report.value.attachments))}
          </span>
        </blockquote>

        <p
          :if={report.note != ""}
          id={"operator-report-#{report.id}-note"}
          class="wrap-break-word text-sm text-base-content/75"
        >
          „{report.note}“
        </p>

        <div class="flex flex-wrap items-center gap-2">
          <.button
            :if={report.value.group.is_public}
            id={"operator-report-#{report.id}-open"}
            navigate={~p"/groups/#{report.value.group_id}/values?#{[value: report.value_id]}"}
            variant="secondary"
            size="sm"
          >
            <.icon name="hero-arrow-top-right-on-square" class="size-4" />
            <span>{gettext("Open")}</span>
          </.button>
          <.button
            id={"operator-report-#{report.id}-remove-value"}
            type="button"
            phx-click="measure_open"
            phx-value-kind="remove_value"
            phx-value-id={report.value_id}
            variant="danger"
            size="sm"
          >
            <.icon name="hero-trash" class="size-4" />
            <span>{gettext("Remove message")}</span>
          </.button>
          <.button
            :if={match?(%Profile{kind: :person}, report.value.creator)}
            id={"operator-report-#{report.id}-suspend"}
            type="button"
            phx-click="measure_open"
            phx-value-kind="suspend"
            phx-value-id={report.value.creator_id}
            variant="secondary"
            size="sm"
          >
            <.icon name="hero-no-symbol" class="size-4" />
            <span>{gettext("Suspend the author's account")}</span>
          </.button>
          <.button
            :if={Measures.group_removable?(report.value.group)}
            id={"operator-report-#{report.id}-remove-group"}
            type="button"
            phx-click="measure_open"
            phx-value-kind="remove_group"
            phx-value-id={report.value.group_id}
            variant="secondary"
            size="sm"
          >
            <.icon name="hero-trash" class="size-4" />
            <span>{gettext("Remove group")}</span>
          </.button>
          <.button
            id={"operator-report-#{report.id}-dismiss"}
            type="button"
            phx-click="operator_report_dismiss"
            phx-value-id={report.id}
            variant="ghost"
            size="sm"
          >
            {gettext("Dismiss")}
          </.button>
        </div>
      </li>
    </ul>
    """
  end
end
