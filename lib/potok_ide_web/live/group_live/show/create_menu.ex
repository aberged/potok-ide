defmodule PotokIdeWeb.GroupLive.Show.CreateMenu do
  @moduledoc """
  What opens on "Create sub-group": first the presets of `GroupPresets`, each
  said in a line, then the name and what is left to pick. The full form stays a
  link away, for everything a preset does not ask. Below the presets, a
  shortcut (`PotokIde.Social.GroupShortcut`) puts a group that stands
  elsewhere among the sub-groups, found by its name.

  One dialog per page, as it opens from the menu of any row as well. The host
  LiveView calls `init/1` in mount and delegates every `"group_create_menu_*"`
  event to `handle_event/3`.
  """

  use PotokIdeWeb, :html

  import Phoenix.LiveView, only: [push_navigate: 2, put_flash: 3]

  alias PotokIde.Social
  alias PotokIde.Social.{Access, Group, GroupPresets, Profile}
  alias PotokIdeWeb.GroupLive.Show.Components

  @preset_keys GroupPresets.keys()

  def init(socket), do: assign(socket, :group_create_menu, nil)

  # The id comes from the page, so the group has to be one the viewer sees, and
  # their rights are those in that group, which a row need not be the open one.
  def handle_event("group_create_menu_open", %{"id" => id}, socket) do
    profile = socket.assigns.current_profile

    with %Profile{} <- profile,
         {group_id, ""} <- Integer.parse(to_string(id)),
         %Group{} = parent <- Social.get_visible_group(profile, group_id),
         true <- Access.can?(Social.get_group_access(profile, parent), :create_subgroups) do
      menu = %{
        parent: parent,
        roles: Access.inheritable_roles(parent),
        preset: nil,
        form: nil,
        error: nil,
        shortcut: nil
      }

      {:noreply, assign(socket, :group_create_menu, menu)}
    else
      _not_allowed -> {:noreply, socket}
    end
  end

  def handle_event("group_create_menu_close", _params, socket), do: {:noreply, init(socket)}

  def handle_event(_event, _params, %{assigns: %{group_create_menu: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("group_create_menu_pick", %{"preset" => preset}, socket)
      when preset in @preset_keys do
    menu = socket.assigns.group_create_menu

    if GroupPresets.allowed?(preset, menu.parent) do
      {:noreply,
       assign(socket, :group_create_menu, %{
         menu
         | preset: preset,
           form: form(socket, preset, %{}),
           error: nil
       })}
    else
      {:noreply, socket}
    end
  end

  def handle_event("group_create_menu_pick", _params, socket), do: {:noreply, socket}

  def handle_event("group_create_menu_back", _params, socket) do
    menu = socket.assigns.group_create_menu

    {:noreply,
     assign(socket, :group_create_menu, %{
       menu
       | preset: nil,
         form: nil,
         error: nil,
         shortcut: nil
     })}
  end

  # The shortcut's step starts on the viewer's own groups that this one does
  # not hold yet, and a name looks among every group the viewer sees.
  def handle_event("group_create_menu_shortcut", _params, socket),
    do: {:noreply, search_shortcut_targets(socket, "")}

  def handle_event("group_create_menu_shortcut_search", %{"shortcut" => params}, socket),
    do: {:noreply, search_shortcut_targets(socket, params["search"] || "")}

  def handle_event("group_create_menu_shortcut_pick", %{"id" => id}, socket) do
    profile = socket.assigns.current_profile
    menu = socket.assigns.group_create_menu

    with %{} <- menu.shortcut,
         {target_id, ""} <- Integer.parse(to_string(id)),
         {:ok, _shortcut} <- Social.create_group_shortcut(profile, menu.parent, target_id) do
      socket =
        socket
        |> init()
        |> put_flash(
          :info,
          gettext("The shortcut is in place. It opens the group where it stands.")
        )

      # Opened from a row, the shortcut stands in that row's group.
      if match?(%Group{id: id} when id == menu.parent.id, socket.assigns[:group]),
        do: {:noreply, socket},
        else: {:noreply, push_navigate(socket, to: ~p"/groups/#{menu.parent.id}/sub_groups")}
    else
      {:error, :already_listed} ->
        {:noreply, shortcut_error(socket, gettext("This group already has that shortcut."))}

      {:error, _reason} ->
        {:noreply, shortcut_error(socket, gettext("Could not place the shortcut."))}

      _not_a_step ->
        {:noreply, socket}
    end
  end

  def handle_event("group_create_menu_validate", %{"group_preset" => attrs}, socket) do
    menu = socket.assigns.group_create_menu

    {:noreply,
     assign(socket, :group_create_menu, %{
       menu
       | form: form(socket, menu.preset, attrs, :validate)
     })}
  end

  def handle_event("group_create_menu_save", %{"group_preset" => attrs}, socket) do
    profile = socket.assigns.current_profile
    menu = socket.assigns.group_create_menu

    case Social.create_group_from_preset(profile, menu.parent, menu.preset, attrs) do
      {:ok, created} ->
        {:noreply,
         socket
         |> put_flash(:info, created_message(menu.preset))
         |> push_navigate(to: next_path(menu.preset, created))}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         assign(socket, :group_create_menu, %{
           menu
           | form: to_form(changeset, as: :group_preset),
             error: nil
         })}

      {:error, _reason} ->
        # Here: the dialog covers the page's flash messages.
        {:noreply,
         assign(socket, :group_create_menu, %{menu | error: gettext("Could not create group.")})}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp search_shortcut_targets(socket, search) do
    menu = socket.assigns.group_create_menu

    results =
      Social.search_shortcut_targets(socket.assigns.current_profile, menu.parent, search)

    assign(socket, :group_create_menu, %{
      menu
      | preset: nil,
        form: nil,
        error: nil,
        shortcut: %{form: to_form(%{"search" => search}, as: :shortcut), results: results}
    })
  end

  defp shortcut_error(socket, message) do
    update(socket, :group_create_menu, &%{&1 | error: message})
  end

  defp form(socket, preset, attrs, action \\ nil) do
    parent = socket.assigns.group_create_menu.parent

    changeset =
      %Group{}
      |> Group.changeset(
        preset
        |> GroupPresets.defaults(parent)
        |> Map.merge(attrs)
        |> Map.merge(%{
          "creator_id" => socket.assigns.current_profile.id,
          "parent_id" => parent.id
        })
      )
      |> Map.put(:action, action)

    to_form(changeset, as: :group_preset)
  end

  defp created_message("feed"),
    do: gettext("The feed is ready. This is where you write its posts.")

  defp created_message("questionnaire"),
    do: gettext("The form is ready. Write its questions, then publish it.")

  defp created_message("map"),
    do:
      gettext(
        "The map is ready. Add its first place, or give a sub-group a place in its settings."
      )

  defp created_message("orders"),
    do:
      gettext(
        "Ordering is ready. Fill in the producer and the products, then open the first round."
      )

  defp created_message("budget"),
    do: gettext("The budget is ready. Pick what kind it is, and its categories come with it.")

  defp created_message("site"),
    do: gettext("The site is ready. Give it a name and a theme, and write its first article.")

  defp created_message("projekti"),
    do: gettext("The board is ready. Add the columns you work with, then the first task.")

  defp created_message("flajeri"),
    do:
      gettext(
        "The flyers app is ready. Enter the streets and house numbers, then what was left at each address."
      )

  defp created_message(_preset), do: gettext("Group created.")

  # Where the work goes on. An empty feed has nowhere to write from.
  defp next_path("feed", %{feed: feed}), do: ~p"/groups/#{feed.id}"

  defp next_path("page", %{group: group}),
    do: ~p"/groups/#{group.id}/edit_group?#{[section: "description"]}"

  defp next_path(_preset, %{group: group}), do: ~p"/groups/#{group.id}"

  defp presets do
    [
      %{
        key: "chat",
        icon: "hero-chat-bubble-left-right",
        mark: "hero-chat-bubble-left-right-micro",
        title: gettext("Chat"),
        hint: gettext("For talking. It opens on the messages."),
        summary: gettext("It opens on the messages, and every member can write.")
      },
      %{
        key: "folder",
        icon: "hero-folder",
        mark: "hero-folder-micro",
        title: gettext("Folder"),
        hint: gettext("Keeps sub-groups together."),
        summary: gettext("It opens on the list of its sub-groups, which you add next.")
      },
      %{
        key: "feed",
        icon: "hero-newspaper",
        mark: "hero-newspaper-micro",
        title: gettext("Feed"),
        hint: gettext("News to swipe through."),
        summary:
          gettext(
            "You get a group with the Feed app and a sub-group %{name} with the FeedCreator app, where you write the posts.",
            name: ".feed"
          )
      },
      %{
        key: "polls",
        icon: "hero-chart-bar",
        mark: "hero-chart-bar-micro",
        title: dgettext("polls", "Polls"),
        hint: dgettext("polls", "Votes and decisions, in one place."),
        summary:
          dgettext(
            "polls",
            "It opens on the Polls app, a board of the group's polls, where members vote and start new ones."
          )
      },
      %{
        key: "questionnaire",
        icon: "hero-clipboard-document-list",
        mark: "hero-clipboard-document-list-micro",
        title: gettext("Form"),
        hint: gettext("Questions, answers and a summary of them."),
        summary:
          gettext(
            "It opens on the Form app: you write the questions and choose who fills it in and who sees the answers."
          )
      },
      %{
        key: "map",
        icon: "hero-map",
        mark: "hero-map-micro",
        title: gettext("Map"),
        hint: gettext("Its sub-groups as pins on a map."),
        summary:
          gettext(
            "It opens on the Map app: its sub-groups that have a place show as pins, a tap opens one, and members add new places on the map."
          )
      },
      %{
        key: "orders",
        icon: "hero-shopping-bag",
        mark: "hero-shopping-bag-micro",
        title: gettext("Ordering"),
        hint: gettext("Order together from a producer."),
        summary:
          gettext(
            "It opens on the Ordering app: you fill in the producer and the products, open a round, members order, and one of them picks it all up and hands it out."
          )
      },
      %{
        key: "budget",
        icon: "hero-wallet",
        mark: "hero-wallet-micro",
        title: gettext("Budget"),
        hint: gettext("Income, expenses and a plan."),
        summary:
          gettext(
            "It opens on the Budget app: you pick a household, a club, a project, a building or a firm, and members write down income and expenses, with a plan, accounts, savings goals and bank statements."
          )
      },
      %{
        key: "site",
        icon: "hero-window",
        mark: "hero-window-micro",
        title: gettext("Site"),
        hint: gettext("Pages, articles, menus and a theme."),
        summary:
          gettext(
            "It opens on the Site app: you pick a theme and who writes, it makes its sections in a sub-group %{name}, and articles and pages go under them, with menus, a home page and colors of your own.",
            name: GroupPresets.site_group_name()
          )
      },
      %{
        key: "projekti",
        icon: "hero-clipboard-document-check",
        mark: "hero-clipboard-document-check-micro",
        title: gettext("Projects"),
        hint: gettext("Tasks on a board, with due dates and people."),
        summary:
          gettext(
            "It opens on the Projects app: a board with a column per status, tasks with due dates, checklists and comments, and the projects they add up to."
          )
      },
      %{
        key: "flajeri",
        icon: "hero-envelope-open",
        mark: "hero-envelope-open-micro",
        title: gettext("Flyers"),
        hint: gettext("Who left how many flyers, per street and address."),
        summary:
          gettext(
            "It opens on the Flyers app: you enter the streets and house numbers with their mailboxes, members write down how many flyers they left at each address, and the totals add up live per address, per street and in all."
          )
      },
      %{
        key: "page",
        icon: "hero-document-text",
        mark: "hero-document-text-micro",
        title: gettext("Page"),
        hint: gettext("Text that shows first, from a template."),
        summary: gettext("It opens on its text, which you write right after, from a template.")
      }
    ]
  end

  defp preset(key), do: Enum.find(presets(), &(&1.key == key))

  @doc """
  What the menu offers under `parent`, in its order: the root has a map of
  its own. Each is `%{key, icon, mark, title, hint, summary}`.
  """
  def presets_for(parent) do
    keys = GroupPresets.keys_for(parent)

    Enum.filter(presets(), &(&1.key in keys))
  end

  @doc """
  The presets as kinds of group, in the order of this menu, for the kind
  filter of the sub-groups tab: `%{key, icon, title}`.
  """
  def kinds, do: Enum.map(presets(), &Map.take(&1, [:key, :icon, :title]))

  @doc """
  The icon and name of a preset (a `Group.preset` value) for the mark on the
  avatar of a group made from it: the same as in this menu, in the small size.
  Each `mark` is written out, as Tailwind makes the CSS only of icon names it
  finds in the source.
  """
  def mark(preset) when is_atom(preset) do
    %{mark: icon, title: title} = preset(Atom.to_string(preset))

    %{icon: icon, title: title}
  end

  attr :menu, :map, default: nil, doc: "the `@group_create_menu` assign"

  @doc """
  A modal `<dialog>`, for what `<main>` would cover: on a phone a sheet from
  the bottom edge, which keeps its footer above the home bar on its own.
  """
  def menu(assigns) do
    ~H"""
    <dialog
      :if={@menu}
      id="group-create-menu"
      phx-hook=".GroupCreateMenu"
      phx-mounted={JS.ignore_attributes(["open"])}
      aria-labelledby="group-create-menu-title"
      class="fixed inset-0 m-0 size-full max-h-none max-w-none overflow-hidden bg-transparent p-0 backdrop:bg-transparent"
    >
      <div class="flex size-full items-end justify-center sm:items-center sm:p-4">
        <div
          id="group-create-menu-backdrop"
          class="absolute inset-0 bg-black/30 backdrop-blur-[2px] dark:bg-black/60"
          phx-click="group_create_menu_close"
          aria-hidden="true"
        >
        </div>
        <section
          tabindex="-1"
          autofocus
          class="relative flex max-h-[85dvh] w-full flex-col overflow-hidden rounded-t-3xl border border-b-0 border-base-300/70 bg-base-100 text-base-content shadow-2xl shadow-base-content/10 outline-none sm:max-w-md sm:rounded-3xl sm:border-b"
        >
          <.choices :if={!@menu.preset and !@menu.shortcut} parent={@menu.parent} />
          <.details :if={@menu.preset} menu={@menu} preset={preset(@menu.preset)} />
          <.shortcut_step :if={@menu.shortcut} menu={@menu} />
        </section>
      </div>
    </dialog>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".GroupCreateMenu">
      export default {
        mounted() {
          // Escape and Android's back button close it through the server, which
          // removes it.
          this.el.addEventListener("cancel", event => {
            event.preventDefault()
            this.pushEvent("group_create_menu_close", {})
          })

          this.el.showModal()
        },

        // The name is the only thing the second step needs, so the cursor waits
        // there, once: a check of the form must not take it back from a switch.
        updated() {
          if (!this.el.open) this.el.showModal()

          const name = this.el.querySelector("input[type=text]")

          if (name && !this.nameFocused) name.focus()

          this.nameFocused = Boolean(name)
        },
      }
    </script>
    """
  end

  attr :parent, :map, required: true

  defp choices(assigns) do
    ~H"""
    <.menu_header icon="hero-folder-plus">
      {gettext("What kind of group do you need?")}
      <:subtitle :if={!@parent.is_root}>
        {gettext("A new group in %{name}.", name: @parent.name)}
      </:subtitle>
    </.menu_header>

    <ul id="group-create-presets" class="min-h-0 flex-1 overflow-y-auto p-2">
      <li :for={preset <- presets_for(@parent)}>
        <button
          id={"group-create-preset-#{preset.key}"}
          type="button"
          phx-click="group_create_menu_pick"
          phx-value-preset={preset.key}
          class="group/preset flex w-full cursor-pointer items-center gap-3 rounded-2xl px-3 py-2.5 text-left transition duration-150 ease-out hover:bg-base-200 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40 active:scale-[.99]"
        >
          <.preset_icon name={preset.icon} />
          <span class="min-w-0 flex-1">
            <span class="block text-sm font-semibold">{preset.title}</span>
            <span class="block text-sm text-base-content/65">{preset.hint}</span>
          </span>
          <.icon
            name="hero-chevron-right"
            class="size-4 shrink-0 text-base-content/40 transition-transform duration-150 ease-out group-hover/preset:translate-x-0.5"
          />
        </button>
      </li>
      <li class="mt-1 border-t border-base-300/60 pt-1">
        <button
          id="group-create-shortcut"
          type="button"
          phx-click="group_create_menu_shortcut"
          class="group/preset flex w-full cursor-pointer items-center gap-3 rounded-2xl px-3 py-2.5 text-left transition duration-150 ease-out hover:bg-base-200 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40 active:scale-[.99]"
        >
          <.preset_icon name="hero-arrow-turn-up-right" />
          <span class="min-w-0 flex-1">
            <span class="block text-sm font-semibold">{gettext("Shortcut")}</span>
            <span class="block text-sm text-base-content/65">
              {gettext("A group that stands somewhere else.")}
            </span>
          </span>
          <.icon
            name="hero-chevron-right"
            class="size-4 shrink-0 text-base-content/40 transition-transform duration-150 ease-out group-hover/preset:translate-x-0.5"
          />
        </button>
      </li>
    </ul>

    <.menu_footer class="justify-center">
      <.link
        id="group-create-custom"
        navigate={~p"/groups/#{@parent.id}/create_group"}
        class="text-sm font-medium text-base-content/70 underline-offset-2 transition-colors hover:text-base-content hover:underline"
      >
        {gettext("Set everything up yourself")}
      </.link>
    </.menu_footer>
    """
  end

  attr :menu, :map, required: true
  attr :preset, :map, required: true

  defp details(assigns) do
    ~H"""
    <.menu_header icon={@preset.icon}>{@preset.title}</.menu_header>

    <div class="min-h-0 flex-1 overflow-y-auto px-5 py-4">
      <p id="group-create-summary" class="mb-4 text-sm text-base-content/75">
        {@preset.summary}
      </p>

      <.form
        for={@menu.form}
        id="group-create-preset-form"
        phx-change="group_create_menu_validate"
        phx-submit="group_create_menu_save"
        novalidate
      >
        <.input
          field={@menu.form[:name]}
          label={gettext("Name")}
          required
          autocomplete="off"
          phx-debounce="200"
        />

        <.input field={@menu.form[:is_public]} label={gettext("Public group")} type="checkbox" />
        <p class="-mt-1 mb-3 text-xs text-base-content/65">
          {gettext("Everyone can see the group and ask to join it.")}
          {gettext(
            "Its name, picture and a short part of its description also show outside Potok, to anyone with the link."
          )}
        </p>

        <%!-- The root's children never inherit: they would hold every profile. --%>
        <div :if={!@menu.parent.is_root} id="group-create-preset-inherits">
          <.input
            field={@menu.form[:inherits_members]}
            label={gettext("Inherit members")}
            type="checkbox"
          />
          <p class="-mt-1 mb-1 text-xs text-base-content/65">
            {gettext(
              "Every member of this group is also a member of the sub-group, with the same roles."
            )}
          </p>
          <Components.inherit_roles_picker
            id="group-create-preset-inherit-roles"
            form={@menu.form}
            roles={@menu.roles}
          />
        </div>

        <p
          :if={@menu.error}
          id="group-create-menu-error"
          role="alert"
          class="mt-2 flex items-start gap-1.5 text-sm text-error"
        >
          <.icon name="hero-exclamation-circle" class="mt-0.5 size-4 shrink-0" />
          {@menu.error}
        </p>
      </.form>
    </div>

    <.menu_footer class="justify-end">
      <.button
        id="group-create-menu-back"
        type="button"
        phx-click="group_create_menu_back"
        variant="ghost"
      >
        {gettext("Back")}
      </.button>
      <.button
        id="group-create-preset-submit"
        type="submit"
        form="group-create-preset-form"
        phx-disable-with={gettext("Creating...")}
        variant="primary"
      >
        {gettext("Create")}
      </.button>
    </.menu_footer>
    """
  end

  attr :menu, :map, required: true

  # Pick the group the shortcut opens. A tap places it: the shortcut takes
  # nothing else, and taking it away is as easy.
  defp shortcut_step(assigns) do
    ~H"""
    <.menu_header icon="hero-arrow-turn-up-right">
      {gettext("Shortcut")}
      <:subtitle :if={!@menu.parent.is_root}>
        {gettext("A shortcut in %{name}.", name: @menu.parent.name)}
      </:subtitle>
    </.menu_header>

    <div class="border-b border-base-300/60 px-5 pt-3 pb-2">
      <.form
        for={@menu.shortcut.form}
        id="group-create-shortcut-form"
        phx-change="group_create_menu_shortcut_search"
        phx-submit="group_create_menu_shortcut_search"
      >
        <.input
          field={@menu.shortcut.form[:search]}
          id="group-create-shortcut-search"
          type="text"
          placeholder={gettext("Search groups by name")}
          aria-label={gettext("Search groups by name")}
          autocomplete="off"
          phx-debounce="200"
        />
      </.form>
      <p
        :if={@menu.error}
        id="group-create-menu-error"
        role="alert"
        class="mb-1 flex items-start gap-1.5 text-sm text-error"
      >
        <.icon name="hero-exclamation-circle" class="mt-0.5 size-4 shrink-0" />
        {@menu.error}
      </p>
    </div>

    <ul id="group-create-shortcut-results" class="min-h-40 flex-1 overflow-y-auto p-2">
      <li :for={%{group: group, parent_name: parent_name} <- @menu.shortcut.results}>
        <button
          id={"group-create-shortcut-result-#{group.id}"}
          type="button"
          phx-click="group_create_menu_shortcut_pick"
          phx-value-id={group.id}
          class="flex w-full cursor-pointer items-center gap-3 rounded-2xl px-3 py-2 text-left transition duration-150 ease-out hover:bg-base-200 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40 active:scale-[.99] phx-click-loading:opacity-60"
        >
          <span class="inline-flex size-9 shrink-0 items-center justify-center rounded-full bg-base-200 text-base-content/65">
            <.icon
              name={if(group.is_public, do: "hero-globe-alt", else: "hero-lock-closed")}
              class="size-4"
            />
          </span>
          <span class="min-w-0 flex-1">
            <span class="block truncate text-sm font-semibold">{group.name}</span>
            <span :if={parent_name} class="block truncate text-xs text-base-content/65">
              {gettext("in %{name}", name: parent_name)}
            </span>
          </span>
          <.icon name="hero-plus" class="size-4 shrink-0 text-base-content/40" />
        </button>
      </li>
      <li
        :if={@menu.shortcut.results == []}
        id="group-create-shortcut-empty"
        class="px-3 py-6 text-center text-sm text-base-content/65"
      >
        {if(@menu.shortcut.form[:search].value in [nil, ""],
          do: gettext("Type the name of the group you are looking for."),
          else: gettext("No group by that name that you see and that is not here yet.")
        )}
      </li>
    </ul>

    <.menu_footer class="justify-end">
      <.button
        id="group-create-menu-back"
        type="button"
        phx-click="group_create_menu_back"
        variant="ghost"
      >
        {gettext("Back")}
      </.button>
    </.menu_footer>
    """
  end

  attr :icon, :string, required: true
  attr :id, :string, default: "group-create-menu", doc: "the dialog's id, for its title and close"
  attr :close, :string, default: "group_create_menu_close", doc: "the event that closes it"
  slot :inner_block, required: true
  slot :subtitle

  @doc "The head of a dialog of this kind: icon, title, an optional line, and a close button."
  def menu_header(assigns) do
    ~H"""
    <header class="flex items-start gap-3 border-b border-base-300/60 px-5 pt-5 pb-4">
      <.preset_icon name={@icon} />
      <div class="min-w-0 flex-1">
        <h2 id={"#{@id}-title"} class="text-base font-semibold leading-tight">
          {render_slot(@inner_block)}
        </h2>
        <p :if={@subtitle != []} class="mt-0.5 truncate text-sm text-base-content/65">
          {render_slot(@subtitle)}
        </p>
      </div>
      <.icon_button
        id={"#{@id}-close"}
        type="button"
        phx-click={@close}
        icon="hero-x-mark"
        label={gettext("Close")}
        class="-mr-1"
      />
    </header>
    """
  end

  attr :class, :string, default: nil
  slot :inner_block, required: true

  @doc "The foot of a dialog of this kind, above the home bar on a phone."
  def menu_footer(assigns) do
    ~H"""
    <footer class={[
      "flex items-center gap-2 border-t border-base-300/60 bg-base-200/40 px-5 pt-3 pb-[calc(0.75rem+var(--app-safe-area-bottom))] sm:pb-3",
      @class
    ]}>
      {render_slot(@inner_block)}
    </footer>
    """
  end

  attr :name, :string, required: true

  @doc "A preset's icon in its tinted square."
  def preset_icon(assigns) do
    ~H"""
    <span class="inline-flex size-9 shrink-0 items-center justify-center rounded-2xl bg-primary/10 text-primary">
      <.icon name={@name} class="size-5" />
    </span>
    """
  end
end
