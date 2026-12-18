defmodule PotokIdeWeb.OperatorLive.HealthTab do
  @moduledoc """
  The health section of `/nadzor` (`PotokIde.Operators.Health`): a card for
  the machines, the background work, pushes, emails, storage and costs. The
  page reads it again every ten seconds while it is open.
  """

  use PotokIdeWeb, :html

  import PotokIdeWeb.OperatorLive.Format

  attr :health, :map, default: nil, doc: "`Health.snapshot/0`, nil until the page is connected"
  attr :locale, :string, required: true
  attr :zone, :string, required: true

  def health(%{health: nil} = assigns) do
    ~H"""
    <div id="operator-health-loading" class="grid gap-3 sm:grid-cols-2" aria-busy="true">
      <div :for={_ <- 1..6} class="h-36 animate-pulse rounded-3xl bg-base-200/70"></div>
    </div>
    """
  end

  def health(assigns) do
    ~H"""
    <div class="mb-3 flex flex-wrap items-center justify-between gap-2 text-sm text-base-content/60">
      <p id="operator-health-taken">
        {gettext("Read at %{time}, again every 10 seconds.", time: moment(@health.taken_at, @zone))}
      </p>
      <a
        id="operator-dashboard-link"
        href={~p"/nadzor/dashboard"}
        class="inline-flex items-center gap-1.5 rounded-full border border-base-300 px-3 py-1.5 font-semibold text-base-content/75 transition hover:border-base-content/30 hover:text-base-content"
      >
        <.icon name="hero-cpu-chip" class="size-4" /> LiveDashboard
      </a>
    </div>

    <div class="grid gap-3 sm:grid-cols-2">
      <.card id="operator-health-nodes" icon="hero-server-stack" title={gettext("Servers")}>
        <div
          :for={node <- @health.nodes}
          class="space-y-1.5 border-b border-base-200 pb-2 last:border-0 last:pb-0"
        >
          <p class="truncate font-mono text-xs text-base-content/60">{node.node}</p>
          <%= if node[:unreachable?] do %>
            <p class="font-semibold text-error">{gettext("Does not answer")}</p>
          <% else %>
            <%!-- A machine still on the older code during a rolling deploy has
                 no `version` in its answer; its rows stay as they were. --%>
            <.row :if={node[:version]} label={gettext("Version")} value={node[:version]} />
            <.row :if={node[:deploy]} label={gettext("Deployment")} value={node[:deploy]} />
            <.row label={gettext("Running for")} value={duration(node.uptime_seconds)} />
            <.row label={gettext("Memory")} value={bytes(node.memory.total)} />
            <.row label={gettext("Processes")} value={num(node.processes, @locale)} />
            <.row
              label={gettext("Run queue")}
              value={num(node.run_queue, @locale)}
              warn={node.run_queue > node.schedulers}
            />
            <.row label={gettext("On group pages now")} value={num(node.online, @locale)} />
          <% end %>
        </div>
      </.card>

      <.card id="operator-health-jobs" icon="hero-queue-list" title={gettext("Background work")}>
        <%= if @health.jobs do %>
          <div :for={{queue, states} <- @health.jobs.by_queue} class="space-y-1.5">
            <p class="font-mono text-xs text-base-content/60">{queue}</p>
            <.row
              label={gettext("Waiting")}
              value={num(Map.get(states, "available", 0) + Map.get(states, "scheduled", 0), @locale)}
            />
            <.row label={gettext("Running")} value={num(Map.get(states, "executing", 0), @locale)} />
            <.row
              label={gettext("To try again")}
              value={num(Map.get(states, "retryable", 0), @locale)}
              warn={Map.get(states, "retryable", 0) > 0}
            />
            <.row
              label={gettext("Given up")}
              value={num(Map.get(states, "discarded", 0), @locale)}
              warn={Map.get(states, "discarded", 0) > 0}
            />
          </div>
          <p :if={@health.jobs.by_queue == []} class="text-base-content/60">
            {gettext("No jobs in the last day.")}
          </p>
          <.row
            :if={@health.jobs.oldest_waiting_seconds}
            label={gettext("The oldest waits for")}
            value={duration(@health.jobs.oldest_waiting_seconds)}
            warn={@health.jobs.oldest_waiting_seconds > 60}
          />
        <% else %>
          <.unknown />
        <% end %>
        <.row
          :if={@health.process_lag}
          label={gettext("Steps of processes late by")}
          value={duration(@health.process_lag)}
          warn={@health.process_lag > 60}
        />
      </.card>

      <.card id="operator-health-push" icon="hero-bell-alert" title={gettext("Push notifications")}>
        <%= if @health.push do %>
          <.row label={gettext("Devices")} value={num(@health.push.devices, @locale)} />
          <.row
            :for={{platform, count} <- @health.push.by_platform}
            label={platform_label(platform)}
            value={num(count, @locale)}
            sub
          />
          <.row
            label={gettext("Failed in the last day")}
            value={num(@health.push.failed_today, @locale)}
            warn={@health.push.failed_today > 0}
          />
          <ul :if={@health.push.failures != []} class="space-y-1 text-xs text-base-content/65">
            <li :for={{reason, count} <- @health.push.failures} class="flex justify-between gap-3">
              <span class="min-w-0 wrap-break-word">{reason || gettext("no reason given")}</span>
              <span class="shrink-0 tabular-nums">{num(count, @locale)}</span>
            </li>
          </ul>
          <.row
            label={gettext("Last one arrived")}
            value={ago(@health.push.last_success_at, @health.taken_at)}
          />
        <% else %>
          <.unknown />
        <% end %>
      </.card>

      <.card id="operator-health-emails" icon="hero-envelope" title={gettext("Emails")}>
        <p class="text-xs text-base-content/60">
          {gettext("Since each server started.")}
        </p>
        <.row label={gettext("Sent")} value={num(@health.emails.sent, @locale)} />
        <.row
          label={gettext("Failed")}
          value={num(@health.emails.failed, @locale)}
          warn={@health.emails.failed > 0}
        />
        <.row
          :if={@health.emails.last_failure_at}
          label={gettext("Last failure")}
          value={ago(@health.emails.last_failure_at, @health.taken_at)}
        />
      </.card>

      <.card id="operator-health-storage" icon="hero-circle-stack" title={gettext("Storage")}>
        <%= if @health.storage do %>
          <.row label={gettext("Files")} value={num(@health.storage.files, @locale)} />
          <.row label={gettext("Their size")} value={bytes(@health.storage.file_bytes)} />
          <.row label={gettext("Database")} value={bytes(@health.storage.database_bytes)} />
        <% else %>
          <.unknown />
        <% end %>
      </.card>

      <.card id="operator-health-costs" icon="hero-banknotes" title={gettext("Costs this month")}>
        <%= if @health.costs do %>
          <.row
            label={gettext("So far")}
            value={PotokIdeWeb.HostingCostHTML.usd(@health.costs.so_far, @locale)}
          />
          <.row
            label={gettext("Heading for")}
            value={PotokIdeWeb.HostingCostHTML.usd(@health.costs.projected, @locale)}
          />
          <p :if={!@health.costs.estimating?} class="text-xs text-base-content/60">
            {gettext("Potok does not estimate its costs on this server.")}
          </p>
        <% else %>
          <.unknown />
        <% end %>
        <.link
          id="operator-costs-link"
          href={~p"/troskovi"}
          class="inline-flex items-center gap-1 text-sm font-semibold text-primary hover:underline"
        >
          {gettext("All costs")} <.icon name="hero-arrow-right" class="size-4" />
        </.link>
      </.card>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :icon, :string, required: true
  attr :title, :string, required: true
  slot :inner_block, required: true

  defp card(assigns) do
    ~H"""
    <article
      id={@id}
      class="flex flex-col gap-2 rounded-3xl border border-base-300/80 bg-base-100 p-4 text-sm shadow-sm"
    >
      <h2 class="mb-1 flex items-center gap-2 font-semibold">
        <span class="inline-flex size-8 items-center justify-center rounded-xl bg-primary/10 text-primary">
          <.icon name={@icon} class="size-4.5" />
        </span>
        {@title}
      </h2>
      {render_slot(@inner_block)}
    </article>
    """
  end

  attr :label, :string, required: true
  attr :value, :string, required: true
  attr :warn, :boolean, default: false
  attr :sub, :boolean, default: false

  defp row(assigns) do
    ~H"""
    <p class={["flex items-baseline justify-between gap-3", @sub && "pl-3 text-base-content/70"]}>
      <span class="min-w-0 text-base-content/70">{@label}</span>
      <span class={[
        "shrink-0 font-semibold tabular-nums",
        @warn && "text-warning"
      ]}>
        {@value}
      </span>
    </p>
    """
  end

  defp unknown(assigns) do
    ~H"""
    <p class="text-base-content/60">{gettext("Could not be read just now.")}</p>
    """
  end

  defp platform_label(:android), do: "Android"
  defp platform_label(:ios), do: "iOS"
  defp platform_label(:web), do: gettext("Browsers")
  defp platform_label(nil), do: gettext("Unknown")
end
