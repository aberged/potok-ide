defmodule PotokIdeWeb.OperatorLive.NumbersTab do
  @moduledoc """
  The numbers section of `/nadzor` (`PotokIde.Operators.Stats`): tiles with
  the totals and the active profiles, and one small bar chart per measure of
  the last 30 days (accounts, groups, messages), each on its own axis. Every
  bar names its day and count on hover, and the same numbers are a table
  under the charts.
  """

  use PotokIdeWeb, :html

  import PotokIdeWeb.OperatorLive.Format

  attr :stats, :any,
    default: nil,
    doc: "`{:ok, overview}`, `{:error, :timeout}` or nil while loading"

  attr :locale, :string, required: true
  attr :zone, :string, required: true

  def numbers(%{stats: nil} = assigns) do
    ~H"""
    <div id="operator-numbers-loading" class="grid gap-3 sm:grid-cols-3" aria-busy="true">
      <div :for={_ <- 1..6} class="h-24 animate-pulse rounded-3xl bg-base-200/70"></div>
    </div>
    """
  end

  def numbers(%{stats: {:error, _reason}} = assigns) do
    ~H"""
    <p
      id="operator-numbers-timeout"
      class="rounded-3xl border border-warning/40 bg-warning/10 p-4 text-sm"
    >
      {gettext("The database took too long to count. Try again in a minute.")}
    </p>
    """
  end

  def numbers(%{stats: {:ok, stats}} = assigns) do
    assigns = assign(assigns, :s, stats)

    ~H"""
    <p id="operator-numbers-read" class="mb-3 text-sm text-base-content/60">
      {gettext("Counted at %{time}, again after 10 minutes. Sums only: nobody is named.",
        time: moment(@s.read_at, @zone)
      )}
    </p>

    <div id="operator-totals" class="grid grid-cols-2 gap-3 sm:grid-cols-3">
      <.tile
        id="operator-total-accounts"
        label={gettext("Accounts")}
        value={num(@s.totals.accounts, @locale)}
      />
      <.tile
        id="operator-total-people"
        label={gettext("People's profiles")}
        value={num(@s.totals.people, @locale)}
      />
      <.tile
        id="operator-total-groups"
        label={gettext("Groups")}
        value={num(@s.totals.public_groups + @s.totals.private_groups, @locale)}
        note={
          gettext("%{public} public, %{private} private",
            public: num(@s.totals.public_groups, @locale),
            private: num(@s.totals.private_groups, @locale)
          )
        }
      />
      <.tile
        id="operator-total-direct"
        label={gettext("Direct conversations")}
        value={num(@s.totals.direct, @locale)}
      />
      <.tile
        id="operator-total-messages"
        label={gettext("Messages")}
        value={num(@s.totals.messages, @locale)}
      />
      <.tile
        id="operator-total-files"
        label={gettext("Files, polls, events")}
        value={
          Enum.map_join(
            [@s.totals.files, @s.totals.polls, @s.totals.events],
            " · ",
            &num(&1, @locale)
          )
        }
      />
    </div>

    <h2 class="mt-6 mb-2 text-sm font-semibold">{gettext("Profiles that wrote")}</h2>
    <div id="operator-active" class="grid grid-cols-3 gap-3">
      <.tile id="operator-active-day" label={gettext("Last day")} value={num(@s.active.day, @locale)} />
      <.tile
        id="operator-active-week"
        label={gettext("Last 7 days")}
        value={num(@s.active.week, @locale)}
      />
      <.tile
        id="operator-active-month"
        label={gettext("Last 30 days")}
        value={num(@s.active.month, @locale)}
      />
    </div>

    <h2 class="mt-6 mb-2 text-sm font-semibold">{gettext("New, day by day (UTC)")}</h2>
    <div class="grid gap-3 lg:grid-cols-3">
      <.bars
        id="operator-chart-accounts"
        title={gettext("Accounts")}
        days={@s.days}
        key={:accounts}
        locale={@locale}
      />
      <.bars
        id="operator-chart-groups"
        title={gettext("Groups")}
        days={@s.days}
        key={:groups}
        locale={@locale}
      />
      <.bars
        id="operator-chart-messages"
        title={gettext("Messages")}
        days={@s.days}
        key={:messages}
        locale={@locale}
      />
    </div>

    <details id="operator-days-table" class="mt-3 rounded-3xl border border-base-300/80 p-4 text-sm">
      <summary class="cursor-pointer font-semibold">{gettext("The same as a table")}</summary>
      <table class="mt-3 w-full tabular-nums">
        <thead class="text-left text-xs text-base-content/60">
          <tr>
            <th class="py-1 font-medium">{gettext("Day")}</th>
            <th class="py-1 text-right font-medium">{gettext("Accounts")}</th>
            <th class="py-1 text-right font-medium">{gettext("Groups")}</th>
            <th class="py-1 text-right font-medium">{gettext("Messages")}</th>
          </tr>
        </thead>
        <tbody>
          <tr :for={day <- Enum.reverse(@s.days)} class="border-t border-base-200">
            <td class="py-1">{day_label(day.date)}</td>
            <td class="py-1 text-right">{num(day.accounts, @locale)}</td>
            <td class="py-1 text-right">{num(day.groups, @locale)}</td>
            <td class="py-1 text-right">{num(day.messages, @locale)}</td>
          </tr>
        </tbody>
      </table>
    </details>
    """
  end

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :value, :string, required: true
  attr :note, :string, default: nil

  defp tile(assigns) do
    ~H"""
    <div id={@id} class="rounded-3xl border border-base-300/80 bg-base-100 p-4 shadow-sm">
      <p class="text-xs text-base-content/60">{@label}</p>
      <p class="mt-1 text-2xl font-semibold tabular-nums">{@value}</p>
      <p :if={@note} class="mt-0.5 text-xs text-base-content/60">{@note}</p>
    </div>
    """
  end

  # A bar per day on a 300×120 box: thin bars with a 2-unit gap, rounded at
  # the top and standing on the baseline; the highest day sets the scale.
  # A full-height transparent column over each bar takes the hover, so a
  # zero day can be pointed at too.
  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :days, :list, required: true
  attr :key, :atom, required: true
  attr :locale, :string, required: true

  defp bars(assigns) do
    values = Enum.map(assigns.days, &Map.fetch!(&1, assigns.key))
    max = Enum.max([1 | values])
    count = length(values)
    slot = 300 / max(count, 1)

    bars =
      assigns.days
      |> Enum.zip(values)
      |> Enum.with_index()
      |> Enum.map(fn {{day, value}, index} ->
        height = if value == 0, do: 0, else: max(value / max * 100, 2)

        %{
          x: index * slot + 1,
          width: max(slot - 2, 1),
          height: height,
          label: "#{day_label(day.date)}: #{num(value, assigns.locale)}",
          slot_x: index * slot
        }
      end)

    assigns =
      assign(assigns,
        bars: bars,
        slot: slot,
        total: Enum.sum(values),
        top: Enum.max(values, fn -> 0 end)
      )

    ~H"""
    <figure id={@id} class="rounded-3xl border border-base-300/80 bg-base-100 p-4 shadow-sm">
      <figcaption class="flex items-baseline justify-between gap-2 text-sm">
        <span class="font-semibold">{@title}</span>
        <span class="text-xs text-base-content/60 tabular-nums">
          {gettext("%{count} in 30 days", count: num(@total, @locale))}
        </span>
      </figcaption>
      <svg
        viewBox="0 0 300 120"
        preserveAspectRatio="none"
        role="img"
        aria-label={gettext("%{title}, day by day", title: @title)}
        class="mt-3 h-28 w-full overflow-visible"
      >
        <line x1="0" y1="110" x2="300" y2="110" class="stroke-base-300" stroke-width="1" />
        <g :for={bar <- @bars} class="group">
          <rect
            :if={bar.height > 0}
            x={bar.x}
            y={110 - bar.height}
            width={bar.width}
            height={bar.height}
            rx="1.5"
            class="fill-primary/80 transition-colors group-hover:fill-primary"
          />
          <rect x={bar.slot_x} y="0" width={@slot} height="120" class="fill-transparent">
            <title>{bar.label}</title>
          </rect>
        </g>
      </svg>
      <p class="mt-1 flex justify-between text-[11px] text-base-content/50 tabular-nums">
        <span>{day_label(List.first(@days).date)}</span>
        <span>{gettext("highest %{count}", count: num(@top, @locale))}</span>
        <span>{day_label(List.last(@days).date)}</span>
      </p>
    </figure>
    """
  end

  defp day_label(%Date{} = date), do: Calendar.strftime(date, "%-d. %-m.")
end
