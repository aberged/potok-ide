defmodule PotokIdeWeb.GroupLive.Show.GroupDeletionDialog do
  @moduledoc """
  The dialog of Uredi grupu that deletes the group
  (`PotokIde.Social.GroupDeletion`): what goes with it and, for a group with
  sub-groups, the sub-groups, what that changes outside them and the group's
  name typed again, or the sub-groups where the admin is none, which keep it.

  The deletion runs in a task of its own, so it goes on when the page closes,
  and the page hears how far it came (`handle_info/2`); its end sends every
  page of those groups to the parent of the group (`{:group_deleted, ...}`).
  The page handles the events `group_deletion_*`.
  """

  use PotokIdeWeb, :html

  import Phoenix.LiveView, only: [put_flash: 3]

  require Logger

  alias PotokIde.Social.GroupDeletion
  alias PotokIdeWeb.GroupLive.Show.Components

  # Sub-groups named in the dialog; the rest are only counted.
  @listed 30

  attr :state, :map,
    default: nil,
    doc: "`%{preview: preview, form: form, status: status}` while open, else nil"

  def dialog(assigns) do
    assigns =
      case assigns.state do
        %{preview: preview} = state ->
          assign(assigns,
            preview: preview,
            form: state.form,
            status: state.status,
            blocked?: preview.blocking != [] or preview.hidden_blocking > 0,
            listed: Enum.take(preview.subgroups, @listed),
            unlisted: max(length(preview.subgroups) - @listed, 0)
          )

        nil ->
          assigns
      end

    ~H"""
    <dialog
      :if={@state}
      id="group-deletion-dialog"
      phx-hook=".GroupDeletionDialog"
      phx-mounted={JS.ignore_attributes(["open"])}
      aria-labelledby="group-deletion-title"
      class="fixed inset-0 m-0 size-full max-h-none max-w-none overflow-hidden bg-transparent p-0 backdrop:bg-transparent"
    >
      <div class="flex size-full items-end justify-center sm:items-center sm:p-4">
        <div
          id="group-deletion-backdrop"
          class="absolute inset-0 bg-black/30 backdrop-blur-[2px] dark:bg-black/60"
          phx-click="group_deletion_close"
          aria-hidden="true"
        >
        </div>
        <section class="relative flex max-h-[92dvh] w-full flex-col overflow-hidden rounded-t-3xl border border-b-0 border-base-300/70 bg-base-100 text-base-content shadow-2xl shadow-base-content/10 sm:max-w-lg sm:rounded-3xl sm:border-b">
          <header class="flex items-start gap-3 px-5 pt-5">
            <span class="inline-flex size-10 shrink-0 items-center justify-center rounded-2xl bg-error/10 text-error">
              <.icon name="hero-trash" class="size-5" />
            </span>
            <div class="min-w-0 flex-1">
              <h2 id="group-deletion-title" class="text-base font-semibold">
                {gettext("Delete the group")}
              </h2>
              <p class="mt-0.5 text-sm wrap-break-word text-base-content/65">
                {gettext("“%{name}” goes for good, with everything in it.",
                  name: @preview.group.name
                )}
              </p>
            </div>
            <.icon_button
              id="group-deletion-close"
              type="button"
              phx-click="group_deletion_close"
              icon="hero-x-mark"
              label={gettext("Close")}
            />
          </header>

          <div class="min-h-0 flex-1 space-y-4 overflow-y-auto px-5 pt-4 pb-[calc(1.25rem+var(--app-safe-area-bottom))] sm:pb-5">
            <p
              :if={match?({:failed, _message}, @status)}
              id="group-deletion-error"
              role="alert"
              class="rounded-2xl border border-error/30 bg-error/10 px-3 py-2 text-sm text-error"
            >
              {elem(@status, 1)}
            </p>

            <div id="group-deletion-goes">
              <p class="text-sm font-medium">{gettext("Goes with it:")}</p>
              <ul class="mt-1.5 space-y-1 text-sm text-base-content/80">
                <li id="group-deletion-messages" class="flex items-center gap-2">
                  <.icon name="hero-chat-bubble-left-right" class="size-4 text-base-content/50" />
                  {ngettext("%{count} message", "%{count} messages", @preview.counts.messages)}
                </li>
                <li
                  :if={@preview.counts.data > 0}
                  id="group-deletion-data"
                  class="flex items-center gap-2"
                >
                  <.icon name="hero-circle-stack" class="size-4 text-base-content/50" />
                  {ngettext(
                    "%{count} entry of its apps",
                    "%{count} entries of its apps",
                    @preview.counts.data
                  )}
                </li>
                <li
                  :if={@preview.counts.files > 0}
                  id="group-deletion-files"
                  class="flex items-center gap-2"
                >
                  <.icon name="hero-paper-clip" class="size-4 text-base-content/50" />
                  {ngettext(
                    "%{count} file (%{size})",
                    "%{count} files (%{size})",
                    @preview.counts.files,
                    size: Components.format_bytes(@preview.counts.bytes)
                  )}
                </li>
                <li
                  :if={@preview.parts.threads > 0}
                  id="group-deletion-threads"
                  class="flex items-center gap-2"
                >
                  <.icon
                    name="hero-chat-bubble-bottom-center-text"
                    class="size-4 text-base-content/50"
                  />
                  {ngettext("%{count} thread", "%{count} threads", @preview.parts.threads)}
                </li>
                <li
                  :if={@preview.parts.records > 0}
                  id="group-deletion-records"
                  class="flex items-center gap-2"
                >
                  <.icon name="hero-rectangle-stack" class="size-4 text-base-content/50" />
                  {ngettext(
                    "%{count} record of its apps",
                    "%{count} records of its apps",
                    @preview.parts.records
                  )}
                </li>
                <li
                  :if={@preview.parts.files > 0}
                  id="group-deletion-file-groups"
                  class="flex items-center gap-2"
                >
                  <.icon name="hero-folder" class="size-4 text-base-content/50" />
                  {ngettext(
                    "%{count} group of its apps' files",
                    "%{count} groups of its apps' files",
                    @preview.parts.files
                  )}
                </li>
              </ul>
            </div>

            <div
              :if={@preview.subgroups != [] and @blocked?}
              id="group-deletion-blocked"
              class="space-y-2 rounded-2xl border border-warning/40 bg-warning/10 px-3 py-3 text-sm"
            >
              <p class="font-semibold">{gettext("You are not an admin in every sub-group")}</p>
              <p class="text-base-content/75">
                {gettext(
                  "The group goes only with all its sub-groups, and you delete only those where you are an admin. Ask their admins to delete them, or to make you an admin there."
                )}
              </p>
              <ul class="space-y-1">
                <li :for={group <- @preview.blocking} id={"group-deletion-blocking-#{group.id}"}>
                  <.link
                    navigate={~p"/groups/#{group.id}"}
                    class="inline-flex items-center gap-1.5 font-medium underline-offset-2 hover:underline"
                  >
                    <.icon name="hero-arrow-top-right-on-square" class="size-4" />
                    <span class="wrap-break-word">{group.name}</span>
                  </.link>
                </li>
                <li
                  :if={@preview.hidden_blocking > 0}
                  id="group-deletion-hidden-blocking"
                  class="text-base-content/70"
                >
                  {ngettext(
                    "and %{count} sub-group you do not see",
                    "and %{count} sub-groups you do not see",
                    @preview.hidden_blocking
                  )}
                </li>
              </ul>
            </div>

            <div
              :if={@preview.subgroups != [] and not @blocked?}
              id="group-deletion-subgroups"
              class="space-y-3 rounded-2xl border border-error/30 bg-error/5 px-3 py-3 text-sm"
            >
              <p class="font-semibold text-error">
                {ngettext(
                  "Its %{count} sub-group goes too",
                  "All its %{count} sub-groups go too, at every level",
                  length(@preview.subgroups)
                )}
              </p>
              <ul
                id="group-deletion-subgroup-list"
                class="max-h-48 space-y-0.5 overflow-y-auto rounded-xl bg-base-100/70 px-2 py-1.5"
              >
                <li
                  :for={%{group: group, depth: depth} <- @listed}
                  id={"group-deletion-subgroup-#{group.id}"}
                  class="flex min-w-0 items-center gap-1.5"
                  style={"padding-left: #{(depth - 1) * 0.875}rem"}
                >
                  <.icon name="hero-folder" class="size-4 shrink-0 text-base-content/45" />
                  <span class="truncate">{group.name}</span>
                </li>
                <li :if={@unlisted > 0} class="text-base-content/60">
                  {ngettext("and %{count} more", "and %{count} more", @unlisted)}
                </li>
              </ul>
              <ul class="list-disc space-y-1 pl-5 text-base-content/80">
                <li :if={@preview.counts.people > 0} id="group-deletion-people">
                  {ngettext(
                    "%{count} person besides you loses what is in them.",
                    "%{count} people besides you lose what is in them.",
                    @preview.counts.people
                  )}
                </li>
                <li :if={@preview.outside.shortcuts > 0} id="group-deletion-shortcuts">
                  {ngettext(
                    "%{count} shortcut to them in other groups goes away.",
                    "%{count} shortcuts to them in other groups go away.",
                    @preview.outside.shortcuts
                  )}
                </li>
                <li :if={@preview.outside.event_places > 0} id="group-deletion-event-places">
                  {ngettext(
                    "%{count} event of another group loses its place; the place's name stays.",
                    "%{count} events of other groups lose their place; the place's name stays.",
                    @preview.outside.event_places
                  )}
                </li>
                <li :if={@preview.outside.public_processes > 0} id="group-deletion-processes">
                  {ngettext(
                    "%{count} public process goes, and processes of other groups that call it fail.",
                    "%{count} public processes go, and processes of other groups that call them fail.",
                    @preview.outside.public_processes
                  )}
                </li>
                <li>{gettext("Their history goes with them.")}</li>
              </ul>
            </div>

            <p class="text-sm font-medium text-error">{gettext("None of this can be undone.")}</p>

            <div :if={match?({:deleting, _done, _total}, @status)} id="group-deletion-progress">
              <div class="h-2 overflow-hidden rounded-full bg-base-200">
                <div
                  class="h-full rounded-full bg-error transition-[width] duration-300"
                  style={"width: #{progress(@status)}%"}
                >
                </div>
              </div>
              <p class="mt-1.5 text-sm text-base-content/70">
                {gettext("Deleting… %{done} of %{total} groups",
                  done: elem(@status, 1),
                  total: elem(@status, 2)
                )}
              </p>
              <p class="text-xs text-base-content/55">
                {gettext("It goes on if you close the page.")}
              </p>
            </div>

            <.form
              :if={not (@preview.subgroups != [] and @blocked?)}
              for={@form}
              id="group-deletion-form"
              phx-change="group_deletion_confirm"
              phx-submit="group_deletion_start"
              class="space-y-3"
            >
              <.input
                :if={@preview.subgroups != []}
                field={@form[:name]}
                id="group-deletion-name"
                type="text"
                autocomplete="off"
                label={
                  gettext("Type the group's name to confirm: %{name}", name: @preview.group.name)
                }
                disabled={deleting?(@status)}
              />
              <div class="flex flex-col-reverse gap-2 sm:flex-row sm:justify-end">
                <.button
                  id="group-deletion-cancel"
                  type="button"
                  phx-click="group_deletion_close"
                  variant="ghost"
                >
                  {gettext("Cancel")}
                </.button>
                <.button
                  id="group-deletion-submit"
                  type="submit"
                  variant="danger"
                  disabled={deleting?(@status) or not confirmed?(@preview, @form)}
                >
                  <.icon name="hero-trash" class="size-4" />
                  <span :if={@preview.subgroups == []}>{gettext("Delete group")}</span>
                  <span :if={@preview.subgroups != []}>
                    {ngettext(
                      "Delete the group and %{count} sub-group",
                      "Delete the group and %{count} sub-groups",
                      length(@preview.subgroups)
                    )}
                  </span>
                </.button>
              </div>
            </.form>

            <div
              :if={@preview.subgroups != [] and @blocked?}
              class="flex justify-end"
            >
              <.button
                id="group-deletion-cancel"
                type="button"
                phx-click="group_deletion_close"
                variant="ghost"
              >
                {gettext("Close")}
              </.button>
            </div>
          </div>
        </section>
      </div>
    </dialog>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".GroupDeletionDialog">
      export default {
        mounted() {
          // Escape closes the dialog through the server, which removes it.
          this.el.addEventListener("cancel", event => {
            event.preventDefault()
            this.pushEvent("group_deletion_close", {})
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

  defp deleting?(status), do: match?({:deleting, _done, _total}, status)

  defp progress({:deleting, done, total}) when total > 0, do: min(round(done * 100 / total), 100)
  defp progress(_status), do: 0

  # A group with sub-groups asks for its name again.
  defp confirmed?(%{subgroups: []}, _form), do: true
  defp confirmed?(%{group: group}, form), do: same_name?(form[:name].value, group.name)

  defp same_name?(typed, name) when is_binary(typed),
    do: String.downcase(String.trim(typed)) == String.downcase(String.trim(name))

  defp same_name?(_typed, _name), do: false

  @doc false
  def init(socket), do: assign(socket, :group_deletion, nil)

  @doc false
  def handle_event("group_deletion_open", _params, socket) do
    %{current_profile: profile, group: group, access: access} = socket.assigns

    if profile && access.admin? && !group.is_root do
      {:noreply, open(socket, nil)}
    else
      {:noreply,
       put_flash(socket, :error, gettext("Your roles in this group do not allow that."))}
    end
  end

  def handle_event("group_deletion_close", _params, socket),
    do: {:noreply, assign(socket, :group_deletion, nil)}

  def handle_event("group_deletion_confirm", params, socket) do
    case socket.assigns.group_deletion do
      %{status: {:deleting, _done, _total}} ->
        {:noreply, socket}

      %{} = state ->
        form = to_form(Map.take(params["group_deletion"] || %{}, ["name"]), as: :group_deletion)
        {:noreply, assign(socket, :group_deletion, %{state | form: form})}

      nil ->
        {:noreply, socket}
    end
  end

  def handle_event("group_deletion_start", params, socket) do
    case socket.assigns.group_deletion do
      %{status: {:deleting, _done, _total}} ->
        {:noreply, socket}

      %{preview: preview} = state ->
        form = to_form(Map.take(params["group_deletion"] || %{}, ["name"]), as: :group_deletion)

        if confirmed?(preview, form) do
          {:noreply, start(socket, %{state | form: form})}
        else
          status = {:failed, gettext("The name does not match.")}
          {:noreply, assign(socket, :group_deletion, %{state | form: form, status: status})}
        end

      nil ->
        {:noreply, socket}
    end
  end

  @doc """
  The messages of the task that deletes: how far it came, and how it ended.
  An end that went well says nothing: the group's pages hear that it is gone.
  """
  def handle_info({:group_deletion, :progress, done, total}, socket) do
    case socket.assigns.group_deletion do
      %{} = state -> assign(socket, :group_deletion, %{state | status: {:deleting, done, total}})
      nil -> socket
    end
  end

  def handle_info({:group_deletion, :finished, {:ok, _result}}, socket), do: socket

  # Someone else deleted it meanwhile; its pages heard of it.
  def handle_info({:group_deletion, :finished, {:error, :not_found}}, socket),
    do: assign(socket, :group_deletion, nil)

  def handle_info({:group_deletion, :finished, {:error, reason}}, socket) do
    done =
      case socket.assigns.group_deletion do
        %{status: {:deleting, done, _total}} -> done
        _other -> 0
      end

    message = Enum.join(Enum.reject([error_message(reason), gone_message(done)], &is_nil/1), " ")
    open(socket, {:failed, message})
  end

  # Opens the dialog, or reads again what deleting takes once it stopped.
  defp open(socket, status) do
    %{current_profile: profile, group: group} = socket.assigns

    assign(socket, :group_deletion, %{
      preview: GroupDeletion.preview(profile, group),
      form: to_form(%{"name" => ""}, as: :group_deletion),
      status: status
    })
  end

  defp start(socket, state) do
    page = self()
    profile = socket.assigns.current_profile
    %{group: group, subgroups: subgroups, parts: parts} = state.preview

    work = fn ->
      result =
        try do
          GroupDeletion.delete(profile, group,
            with_subgroups: subgroups != [],
            on_progress: fn done, total ->
              send(page, {:group_deletion, :progress, done, total})
            end
          )
        rescue
          error ->
            Logger.error(
              "Deleting group #{group.id} failed: " <>
                Exception.format(:error, error, __STACKTRACE__)
            )

            {:error, :failed}
        end

      send(page, {:group_deletion, :finished, result})
    end

    total = 1 + length(subgroups) + parts.threads + parts.records + parts.files
    socket = assign(socket, :group_deletion, %{state | status: {:deleting, 0, total}})

    # Off the page, so closing it does not stop the deletion halfway; inline in
    # tests, whose database the task would not reach.
    if Application.get_env(:potok_ide, :async_group_deletion, true) do
      {:ok, _pid} = Task.Supervisor.start_child(PotokIde.TaskSupervisor, work)
    else
      work.()
    end

    socket
  end

  defp error_message(:group_has_children),
    do: gettext("Someone made a sub-group meanwhile: look again at what goes with the group.")

  defp error_message({:blocked, _groups}),
    do:
      gettext(
        "You are not an admin in every group any more, so the deletion stopped there: look again at what goes with the group."
      )

  defp error_message(reason) when reason in [:not_permitted, :not_a_group_member],
    do: gettext("Your roles in this group do not allow that.")

  defp error_message(_reason), do: gettext("Could not delete group.")

  defp gone_message(0), do: nil

  defp gone_message(done),
    do:
      ngettext(
        "%{count} group went before it stopped.",
        "%{count} groups went before it stopped.",
        done
      )
end
