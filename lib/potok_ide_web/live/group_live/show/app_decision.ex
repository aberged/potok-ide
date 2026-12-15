defmodule PotokIdeWeb.GroupLive.Show.AppDecision do
  @moduledoc """
  A decision in a process that an app asks for (`AppApi` `complete_task`),
  for the person who makes it to confirm: one dialog of Potok's per page, over
  the app. An app runs for every viewer, its editors write its code, and a
  decision is final, stands in the process's log under the viewer's name and
  sets off what follows. So no call decides by itself: the app says what it
  would pick, and the person sees of which process and on what, and confirms.

  The host LiveView (`Show`, `Sheet`) calls `init/1` in mount, delegates every
  `"app_decision_*"` event to `handle_event/3`, and hands `moved/2` what it
  hears of the group's runs. `ask/4` gives the call a `ref`, which the hook of
  the frame (`GroupAppFrame`) waits on: the app's answer comes with it in
  `app_decision_done` once the person confirmed or gave up.

  One question at a time. A second call is refused while one is open, so an
  app cannot change what stands under a finger about to press.
  """

  use PotokIdeWeb, :html

  import Phoenix.LiveView, only: [put_flash: 3]

  alias PotokIde.Processes
  alias PotokIdeWeb.GroupLive.Show.{AppApi, AppHost, ProcessesTab}

  @max_comment 1_000

  def init(socket), do: assign(socket, :app_decision, nil)

  @doc """
  Opens the dialog for the decision `outcome` of instance `id` at `element`,
  with the app's `comment` for the person to keep or change. `alt` is the app
  whose process it is, or `:any`, as `Processes.complete_task/8` takes it.
  Returns `{:ok, ref, socket}`, or `{:error, reason}` for a decision the
  viewer could not make, or while another is open (`:busy`).
  """
  def ask(%{assigns: %{app_decision: %{}}}, _alt, _decision, _comment), do: {:error, :busy}

  def ask(socket, alt, {id, element, outcome}, comment) do
    %{current_profile: profile, group: group, access: access} = socket.assigns

    with {:ok, task} <- Processes.decision(profile, group, alt, access, id, element, outcome) do
      ref = System.unique_integer([:positive])

      {:ok, ref,
       assign(socket, :app_decision, %{
         ref: ref,
         alt: alt,
         task: task,
         outcome: outcome,
         comment: if(is_binary(comment), do: String.slice(comment, 0, @max_comment), else: "")
       })}
    end
  end

  @doc """
  What a run of the group that moved means for the dialog: an open question
  about it that nobody asks any more, as someone else decided, goes away.
  """
  def moved(%{assigns: %{app_decision: %{task: %{id: id}} = state}} = socket, %{id: id}) do
    %{current_profile: profile, group: group, access: access} = socket.assigns
    %{alt: alt, task: task, outcome: outcome} = state

    case Processes.decision(profile, group, alt, access, id, task.element, outcome) do
      {:ok, _still} -> socket
      {:error, reason} -> refused(socket, reason)
    end
  end

  def moved(socket, _payload), do: socket

  def handle_event(_event, _params, %{assigns: %{app_decision: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("app_decision_cancel", _params, socket) do
    reply = %{
      ok: false,
      error: "cancelled",
      message: gettext("The decision was not confirmed.")
    }

    {:noreply, answer(socket, reply)}
  end

  def handle_event("app_decision_confirm", params, socket) do
    %{current_profile: profile, group: group, access: access, app_decision: state} =
      socket.assigns

    case Processes.complete_task(
           profile,
           group,
           state.alt,
           access,
           state.task.id,
           state.task.element,
           state.outcome,
           params["comment"]
         ) do
      {:ok, process} -> {:noreply, answer(socket, %{ok: true, process: process})}
      {:error, reason} -> {:noreply, refused(socket, reason)}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # The page says it too: the dialog goes away under the person's eyes, and an
  # app may say nothing.
  defp refused(socket, reason) do
    text =
      if reason == :not_waiting,
        do: gettext("Someone has already decided this."),
        else: gettext("Could not record the decision.")

    socket |> answer(AppApi.refusal(reason)) |> put_flash(:error, text)
  end

  defp answer(%{assigns: %{app_decision: %{ref: ref}}} = socket, reply) do
    socket
    |> init()
    |> AppHost.push("app_decision_done", Map.put(reply, :ref, ref))
  end

  attr :state, :map, default: nil, doc: "the `@app_decision` assign"

  @doc "A modal `<dialog>`, as `ProcessForm.dialog/1`."
  def dialog(assigns) do
    assigns = assign(assigns, :max_comment, @max_comment)

    ~H"""
    <dialog
      :if={@state}
      id="app-decision-dialog"
      phx-hook=".AppDecisionDialog"
      phx-mounted={JS.ignore_attributes(["open"])}
      aria-labelledby="app-decision-title"
      class="fixed inset-0 m-0 size-full max-h-none max-w-none overflow-hidden bg-transparent p-0 backdrop:bg-transparent"
    >
      <div class="flex size-full items-end justify-center sm:items-center sm:p-4">
        <div
          id="app-decision-backdrop"
          class="absolute inset-0 bg-black/30 backdrop-blur-[2px] dark:bg-black/60"
          phx-click="app_decision_cancel"
          aria-hidden="true"
        >
        </div>
        <section
          tabindex="-1"
          autofocus
          class="relative flex max-h-[85dvh] w-full flex-col overflow-hidden rounded-t-3xl border border-b-0 border-base-300/70 bg-base-100 text-base-content shadow-2xl shadow-base-content/10 outline-none sm:max-w-lg sm:rounded-3xl sm:border-b"
        >
          <header class="flex items-start gap-3 border-b border-base-300/60 px-5 pt-5 pb-4">
            <span class="inline-flex size-10 shrink-0 items-center justify-center rounded-2xl bg-emerald-500/10 text-emerald-700 dark:text-emerald-300">
              <.icon name="hero-check-badge" class="size-5" />
            </span>
            <div class="min-w-0 flex-1 self-center">
              <h2 id="app-decision-title" class="text-base font-semibold leading-tight">
                {gettext("Is this your decision?")}
              </h2>
              <p class="truncate text-xs text-base-content/60">
                {Enum.join(Enum.uniq([@state.task.process.name, @state.task.label]), " · ")}
              </p>
            </div>
            <.icon_button
              id="app-decision-close"
              type="button"
              phx-click="app_decision_cancel"
              icon="hero-x-mark"
              label={gettext("Close")}
              class="-mr-1"
            />
          </header>

          <div class="min-h-0 flex-1 overflow-y-auto px-5 py-4">
            <p class="text-xs text-base-content/60">{gettext("The app asks you to decide:")}</p>
            <p
              id="app-decision-outcome"
              class="mt-1 break-words text-xl font-semibold leading-snug text-base-content"
            >
              {@state.outcome}
            </p>

            <%!-- Open: the person decides by what Potok shows here, not by what the app shows. --%>
            <ProcessesTab.task_subject task={@state.task} id_prefix="app-decision-task" open />

            <.form
              for={%{}}
              as={:decision}
              id="app-decision-form"
              phx-submit="app_decision_confirm"
              class="mt-3"
            >
              <.input
                type="textarea"
                id="app-decision-comment"
                name="comment"
                value={@state.comment}
                rows="2"
                maxlength={@max_comment}
                placeholder={gettext("A comment, if you like")}
                class="textarea w-full rounded-2xl bg-base-100/90 text-sm"
              />
            </.form>
            <p class="mt-2 text-xs text-base-content/55">
              {gettext("It is recorded under your name, and the process goes on from it.")}
            </p>
          </div>

          <footer class="flex items-center justify-end gap-2 border-t border-base-300/60 bg-base-200/40 px-5 pt-3 pb-[calc(0.75rem+var(--app-safe-area-bottom))] sm:pb-3">
            <.button
              id="app-decision-cancel"
              type="button"
              phx-click="app_decision_cancel"
              variant="ghost"
            >
              {gettext("Cancel")}
            </.button>
            <.button
              id="app-decision-confirm"
              type="submit"
              form="app-decision-form"
              phx-disable-with={gettext("Sending...")}
              variant="primary"
            >
              <.icon name="hero-check" class="size-4" />
              {gettext("Confirm")}
            </.button>
          </footer>
        </section>
      </div>
    </dialog>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".AppDecisionDialog">
      // The app chooses when the dialog opens, so it could open it under a
      // click already on its way: for a moment the dialog takes no "yes".
      const SETTLE_MS = 700

      export default {
        mounted() {
          const opened = performance.now()

          this.el.addEventListener("click", event => {
            if (!event.target.closest("#app-decision-confirm")) return
            if (performance.now() - opened >= SETTLE_MS) return
            event.preventDefault()
            event.stopImmediatePropagation()
          }, {capture: true})

          // Escape and Android's back button close it through the server,
          // which removes it.
          this.el.addEventListener("cancel", event => {
            event.preventDefault()
            this.pushEvent("app_decision_cancel", {})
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
end
