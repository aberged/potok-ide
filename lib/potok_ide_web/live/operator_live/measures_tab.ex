defmodule PotokIdeWeb.OperatorLive.MeasuresTab do
  @moduledoc """
  The measures section of `/nadzor` (`PotokIde.Operators.Measures`): finding
  a target (a public group by its link, a person by their page or exact
  username), the accounts suspended now, and the whole log with the notes,
  which every account reads without them at `/mere`. A private group is
  reached only from a report. The page handles `measure_find` and
  `measure_open`.
  """

  use PotokIdeWeb, :html

  alias PotokIde.Social.Profile
  alias PotokIdeWeb.OperatorLive.Format
  alias PotokIdeWeb.OperatorRules

  attr :data, :map,
    default: nil,
    doc: "`%{log: actions, suspensions: actions}`, nil until connected"

  attr :find, :map, default: nil, doc: "`%{query: text, result: {:ok, target} | :not_found}`"
  attr :zone, :string, required: true

  def measures(%{data: nil} = assigns) do
    ~H"""
    <div id="operator-measures-loading" class="space-y-3" aria-busy="true">
      <div :for={_ <- 1..3} class="h-24 animate-pulse rounded-3xl bg-base-200/70"></div>
    </div>
    """
  end

  def measures(assigns) do
    ~H"""
    <div class="space-y-6">
      <section id="operator-find" class="space-y-3">
        <p class="text-sm text-base-content/60">
          {gettext(
            "Find a public group by its link, or a person by the link to their page or their username. A private group is reached only from a report."
          )}
        </p>
        <.form
          for={%{}}
          as={:find}
          id="operator-find-form"
          phx-submit="measure_find"
          class="flex gap-2"
        >
          <input
            type="text"
            id="operator-find-input"
            name="query"
            value={@find && @find.query}
            placeholder={gettext("Link or username")}
            autocomplete="off"
            class="input min-w-0 flex-1 rounded-full"
            required
          />
          <.button id="operator-find-submit" type="submit" variant="secondary">
            <.icon name="hero-magnifying-glass" class="size-4" />
            <span>{gettext("Find")}</span>
          </.button>
        </.form>

        <%= case @find && @find.result do %>
          <% nil -> %>
          <% :not_found -> %>
            <p
              id="operator-find-empty"
              class="rounded-3xl border border-base-300/60 bg-base-100/70 px-4 py-3 text-sm text-base-content/70"
            >
              {gettext("Nothing found: a public group, or a person by their exact username.")}
            </p>
          <% {:ok, %{group: group}} -> %>
            <div
              id="operator-find-result"
              class="flex flex-wrap items-center gap-3 rounded-3xl border border-base-300/70 bg-base-100 p-4"
            >
              <div class="min-w-0 flex-1">
                <p class="truncate font-semibold">{group.name}</p>
                <p class="text-sm text-base-content/60">{gettext("public group")}</p>
              </div>
              <.button
                id="operator-find-remove-group"
                type="button"
                phx-click="measure_open"
                phx-value-kind="remove_group"
                phx-value-id={group.id}
                variant="danger"
                size="sm"
              >
                <.icon name="hero-trash" class="size-4" />
                <span>{gettext("Remove group")}</span>
              </.button>
            </div>
          <% {:ok, %{profile: profile} = target} -> %>
            <div
              id="operator-find-result"
              class="flex flex-wrap items-center gap-3 rounded-3xl border border-base-300/70 bg-base-100 p-4"
            >
              <div class="min-w-0 flex-1">
                <p class="truncate font-semibold">@{profile.username}</p>
                <p class="text-sm text-base-content/60">
                  {ngettext(
                    "%{count} account holds this profile.",
                    "%{count} accounts hold this profile.",
                    target.accounts
                  )}
                  <span :if={target.suspended?} class="font-semibold text-error">
                    {gettext("Suspended now.")}
                  </span>
                </p>
              </div>
              <.button
                :if={not target.suspended? and target.accounts > 0}
                id="operator-find-suspend"
                type="button"
                phx-click="measure_open"
                phx-value-kind="suspend"
                phx-value-id={profile.id}
                variant="danger"
                size="sm"
              >
                <.icon name="hero-no-symbol" class="size-4" />
                <span>{gettext("Suspend account")}</span>
              </.button>
              <.button
                :if={target.suspended?}
                id="operator-find-lift"
                type="button"
                phx-click="measure_open"
                phx-value-kind="lift"
                phx-value-id={profile.id}
                variant="secondary"
                size="sm"
              >
                <.icon name="hero-arrow-uturn-left" class="size-4" />
                <span>{gettext("Lift suspension")}</span>
              </.button>
            </div>
        <% end %>
      </section>

      <section id="operator-suspensions" class="space-y-2">
        <h3 class="text-sm font-semibold">{gettext("Suspended accounts")}</h3>
        <p
          :if={@data.suspensions == []}
          id="operator-suspensions-empty"
          class="text-sm text-base-content/60"
        >
          {gettext("No account is suspended now.")}
        </p>
        <ul :if={@data.suspensions != []} class="space-y-2">
          <li
            :for={action <- @data.suspensions}
            id={"operator-suspension-#{action.id}"}
            class="flex flex-wrap items-center gap-3 rounded-2xl border border-base-300/70 bg-base-100 px-4 py-3"
          >
            <div class="min-w-0 flex-1 text-sm">
              <p class="truncate font-semibold">{name(action.target_profile)}</p>
              <p class="text-base-content/60">
                {until_words(action.suspended_until)} · {OperatorRules.rule(action.rule)}
              </p>
            </div>
            <.button
              :if={action.target_profile}
              id={"operator-suspension-#{action.id}-lift"}
              type="button"
              phx-click="measure_open"
              phx-value-kind="lift"
              phx-value-id={action.target_profile_id}
              variant="secondary"
              size="sm"
            >
              <.icon name="hero-arrow-uturn-left" class="size-4" />
              <span>{gettext("Lift suspension")}</span>
            </.button>
          </li>
        </ul>
      </section>

      <section id="operator-log" class="space-y-2">
        <div class="flex flex-wrap items-baseline justify-between gap-2">
          <h3 class="text-sm font-semibold">{gettext("Log of measures")}</h3>
          <.link
            id="operator-public-log-link"
            navigate={~p"/mere"}
            class="text-sm font-medium text-primary hover:underline"
          >
            {gettext("As everyone sees it")} →
          </.link>
        </div>
        <p :if={@data.log == []} id="operator-log-empty" class="text-sm text-base-content/60">
          {gettext("No measure has been taken yet.")}
        </p>
        <ol
          :if={@data.log != []}
          class="divide-y divide-base-300/60 rounded-3xl border border-base-300/70 bg-base-100"
        >
          <li
            :for={action <- @data.log}
            id={"operator-action-#{action.id}"}
            class="space-y-1 px-4 py-3 text-sm"
          >
            <div class="flex flex-wrap items-baseline gap-x-2 gap-y-0.5">
              <span class="font-semibold">{OperatorRules.kind(action.kind)}</span>
              <span :if={action.rule} class="text-base-content/70">
                · {OperatorRules.rule(action.rule)}
              </span>
              <span class="ml-auto text-xs text-base-content/55">
                {Format.moment(action.inserted_at, @zone)}
              </span>
            </div>
            <p class="text-base-content/70">
              {target_words(action)} · {gettext("by %{name}", name: name(action.actor_profile))}
            </p>
            <p :if={action.note} class="wrap-break-word text-base-content/60">„{action.note}“</p>
          </li>
        </ol>
      </section>
    </div>
    """
  end

  defp name(%Profile{} = profile), do: Profile.display_name(profile)
  defp name(nil), do: gettext("a deleted profile")

  defp until_words(nil), do: gettext("for good")
  defp until_words(until), do: gettext("until %{until}", until: OperatorRules.until(until))

  defp target_words(%{kind: kind} = action) when kind in ["remove_value", "remove_group"] do
    privacy = if(action.group_public, do: gettext("public group"), else: gettext("private group"))
    "#{action.group_name} (#{privacy})"
  end

  defp target_words(%{kind: "suspend"} = action),
    do: "#{name(action.target_profile)}, #{until_words(action.suspended_until)}"

  defp target_words(action), do: name(action.target_profile)
end
