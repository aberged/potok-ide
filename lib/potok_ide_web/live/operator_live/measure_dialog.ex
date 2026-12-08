defmodule PotokIdeWeb.OperatorLive.MeasureDialog do
  @moduledoc """
  The dialog of `/nadzor` that takes a measure (`PotokIde.Operators.Measures`):
  what it concerns, the rule of the Terms it names, how long a suspension
  holds, and a note for the people it concerns. It says that the measure
  goes into the public log. The page handles `measure_open`,
  `measure_close` and `measure_submit`; an error stays in the dialog, which
  covers the page's flash.
  """

  use PotokIdeWeb, :html

  alias PotokIde.Social.{Profile, Value}
  alias PotokIdeWeb.OperatorRules

  attr :measure, :map,
    default: nil,
    doc: "`%{kind: kind, target: target, form: form, error: message | nil}` while open"

  def dialog(assigns) do
    ~H"""
    <dialog
      :if={@measure}
      id="measure-dialog"
      phx-hook=".MeasureDialog"
      phx-mounted={JS.ignore_attributes(["open"])}
      aria-labelledby="measure-title"
      class="fixed inset-0 m-0 size-full max-h-none max-w-none overflow-hidden bg-transparent p-0 backdrop:bg-transparent"
    >
      <div class="flex size-full items-end justify-center sm:items-center sm:p-4">
        <div
          id="measure-backdrop"
          class="absolute inset-0 bg-black/30 backdrop-blur-[2px] dark:bg-black/60"
          phx-click="measure_close"
          aria-hidden="true"
        >
        </div>
        <section class="relative flex max-h-[92dvh] w-full flex-col overflow-hidden rounded-t-3xl border border-b-0 border-base-300/70 bg-base-100 text-base-content shadow-2xl shadow-base-content/10 sm:max-w-md sm:rounded-3xl sm:border-b">
          <header class="flex items-start gap-3 px-5 pt-5">
            <span class={[
              "inline-flex size-10 shrink-0 items-center justify-center rounded-2xl",
              if(@measure.kind == "lift",
                do: "bg-success/10 text-success",
                else: "bg-error/10 text-error"
              )
            ]}>
              <.icon name={icon_name(@measure.kind)} class="size-5" />
            </span>
            <div class="min-w-0 flex-1">
              <h2 id="measure-title" class="text-base font-semibold">{title(@measure.kind)}</h2>
              <p class="mt-0.5 text-sm text-base-content/65">
                {gettext(
                  "It goes into the public log with the date, the rule and your profile. The people it concerns get the note by email."
                )}
              </p>
            </div>
            <.icon_button
              id="measure-close"
              type="button"
              phx-click="measure_close"
              icon="hero-x-mark"
              label={gettext("Close")}
            />
          </header>

          <.form
            for={@measure.form}
            id="measure-form"
            phx-submit="measure_submit"
            class="min-h-0 flex-1 space-y-4 overflow-y-auto px-5 pt-4 pb-[calc(1.25rem+var(--app-safe-area-bottom))] sm:pb-5"
          >
            <.target kind={@measure.kind} target={@measure.target} />

            <.input
              :if={@measure.kind != "lift"}
              field={@measure.form[:rule]}
              id="measure-rule"
              type="select"
              label={gettext("Which rule of the Terms it breaks")}
              prompt={gettext("Pick a rule")}
              options={OperatorRules.rule_options()}
            />

            <fieldset :if={@measure.kind == "suspend"} id="measure-duration">
              <legend class="mb-2 text-sm font-medium">{gettext("For how long")}</legend>
              <div class="flex flex-wrap gap-1.5">
                <label
                  :for={{label, value} <- OperatorRules.suspension_options()}
                  id={"measure-duration-#{value}"}
                  class="inline-flex cursor-pointer items-center rounded-full border border-base-300/80 px-3 py-1.5 text-sm transition hover:border-base-content/30 has-[:checked]:border-error/50 has-[:checked]:bg-error/5 has-[:checked]:font-semibold"
                >
                  <input
                    type="radio"
                    name={@measure.form[:duration].name}
                    value={value}
                    checked={to_string(@measure.form[:duration].value) == value}
                    class="sr-only"
                  />
                  {label}
                </label>
              </div>
            </fieldset>

            <.input
              field={@measure.form[:note]}
              id="measure-note"
              type="textarea"
              label={gettext("Note for the people it concerns (optional)")}
              maxlength="2000"
              rows="3"
            />

            <p
              :if={@measure.error}
              id="measure-error"
              role="alert"
              class="rounded-2xl bg-error/10 px-3 py-2 text-sm text-error"
            >
              {@measure.error}
            </p>

            <div class="flex flex-col-reverse gap-2 sm:flex-row sm:justify-end">
              <.button
                id="measure-cancel"
                type="button"
                phx-click="measure_close"
                variant="ghost"
              >
                {gettext("Cancel")}
              </.button>
              <.button
                id="measure-submit"
                type="submit"
                variant={if(@measure.kind == "lift", do: "primary", else: "danger")}
                phx-disable-with={gettext("Saving...")}
              >
                <.icon name={icon_name(@measure.kind)} class="size-4" />
                <span>{title(@measure.kind)}</span>
              </.button>
            </div>
          </.form>
        </section>
      </div>
    </dialog>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".MeasureDialog">
      export default {
        mounted() {
          // Escape closes the dialog through the server, which removes it.
          this.el.addEventListener("cancel", event => {
            event.preventDefault()
            this.pushEvent("measure_close", {})
          })
          this.el.showModal()
        },
        updated() {
          if (!this.el.open) this.el.showModal()
        },
      }
    </script>
    """
  end

  attr :kind, :string, required: true
  attr :target, :map, required: true

  defp target(%{kind: "remove_value"} = assigns) do
    ~H"""
    <blockquote
      id="measure-target"
      class="rounded-2xl border-l-4 border-base-300 bg-base-200/60 px-3 py-2 text-sm"
    >
      <span class="block text-xs font-semibold text-base-content/70">
        {Profile.display_name(@target.value.creator)} · {@target.value.group.name}
      </span>
      <span class="line-clamp-4 wrap-break-word text-base-content/80">
        {Value.excerpt(@target.value, 400) || gettext("A message")}
      </span>
    </blockquote>
    """
  end

  defp target(%{kind: "remove_group"} = assigns) do
    ~H"""
    <div id="measure-target" class="rounded-2xl bg-base-200/60 px-3 py-2.5 text-sm">
      <p class="font-semibold">{@target.group.name}</p>
      <p class="text-base-content/65">
        {if(@target.group.is_public, do: gettext("public group"), else: gettext("private group"))}
        <span :if={@target.subgroups > 0}>
          · {ngettext(
            "with %{count} sub-group below it, which goes too",
            "with %{count} sub-groups below it, which go too",
            @target.subgroups
          )}
        </span>
      </p>
    </div>
    """
  end

  defp target(assigns) do
    ~H"""
    <div id="measure-target" class="rounded-2xl bg-base-200/60 px-3 py-2.5 text-sm">
      <p class="font-semibold">@{@target.profile.username}</p>
      <p class="text-base-content/65">
        {ngettext(
          "%{count} account holds this profile.",
          "%{count} accounts hold this profile.",
          @target.accounts
        )}
        <span :if={@kind == "suspend"}>
          {gettext("Each is signed out and cannot sign in.")}
        </span>
      </p>
    </div>
    """
  end

  defp title("remove_value"), do: gettext("Remove message")
  defp title("remove_group"), do: gettext("Remove group")
  defp title("suspend"), do: gettext("Suspend account")
  defp title("lift"), do: gettext("Lift suspension")

  defp icon_name("remove_value"), do: "hero-trash"
  defp icon_name("remove_group"), do: "hero-trash"
  defp icon_name("suspend"), do: "hero-no-symbol"
  defp icon_name("lift"), do: "hero-arrow-uturn-left"
end
