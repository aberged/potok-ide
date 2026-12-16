defmodule PotokIdeWeb.GroupLive.Show.Components do
  use PotokIdeWeb, :html

  alias PotokIde.Social.AppBuilds
  alias PotokIdeWeb.Avatars
  alias PotokIdeWeb.Galleries
  alias PotokIdeWeb.Locale

  alias PotokIdeWeb.GroupLive.Show.{
    AppHost,
    CreateMenu,
    DescriptionTemplateForm,
    EventCard,
    MediaViewer,
    PollCard,
    RolesTab
  }

  alias PotokIdeWeb.PostTemplates
  alias PotokIdeWeb.PostTemplates.Post
  alias PotokIdeWeb.TagComponents

  alias PotokIde.LinkPreviews
  alias PotokIde.Polls.Poll

  alias PotokIde.Social.{
    AppProcess,
    Group,
    GroupPresets,
    Mentions,
    Profile,
    Value,
    ValueAttachment
  }

  alias PotokIde.UTF8

  import Phoenix.HTML, only: [raw: 1]

  @max_group_picture_upload_size 5 * 1024 * 1024
  @max_group_picture_dimension 200

  @doc """
  Where this browser keeps the profile's draft of a message in the group
  (`assets/js/drafts.js`); none without a profile.
  """
  def draft_key(%{id: profile_id}, %{id: group_id}), do: "potok:draft:#{profile_id}:#{group_id}"
  def draft_key(_profile, _group), do: nil

  attr :id, :string, required: true
  attr :current_profile, :map, default: nil
  attr :group, :map, required: true

  @doc """
  "Draft: …" on a group's row while this browser holds a draft for it
  (`DraftMark` in `assets/js/drafts.js`). Patches leave it alone, and the row
  hides its last message meanwhile.
  """
  def draft_mark(assigns) do
    ~H"""
    <span
      :if={@current_profile}
      id={@id}
      phx-hook="DraftMark"
      phx-update="ignore"
      data-draft-key={draft_key(@current_profile, @group)}
      data-label={gettext("Draft:")}
      class="contents"
    >
    </span>
    """
  end

  attr :id, :string, required: true
  attr :datetime, :any, required: true
  attr :class, :any, default: nil

  attr :format, :string,
    default: "datetime",
    values: ~w(datetime time label),
    doc:
      "`time` shows only the hour, with the date as its tooltip; `label` shows `label`, with the date as its tooltip"

  attr :label, :string, default: nil

  def local_time(assigns) do
    assigns = assign(assigns, :iso8601, datetime_to_iso8601(assigns.datetime))

    ~H"""
    <time
      id={@id}
      phx-hook=".LocalTime"
      datetime={@iso8601}
      data-utc={@iso8601}
      data-format={@format}
      class={@class}
    >
      <%= if @format == "label" do %>
        {@label}
      <% else %>
        {Calendar.strftime(
          datetime_to_utc_datetime(@datetime),
          if(@format == "time", do: "%H:%M", else: "%Y-%m-%d %H:%M UTC")
        )}
      <% end %>
    </time>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".LocalTime">
      // Intl writes a bare `sr` in Cyrillic, while the app's `sr` is Latin.
      const language = document.documentElement.lang
      const locale = language === "sr" ? "sr-Latn" : language
      const formatter = new Intl.DateTimeFormat(locale, {
        dateStyle: "medium",
        timeStyle: "short",
        hour12: false,
      })
      const clock = new Intl.DateTimeFormat(locale, {timeStyle: "short", hour12: false})

      const renderLocalTime = (el) => {
        const utcValue = el.dataset.utc
        if (!utcValue) return

        const date = new Date(utcValue)
        if (Number.isNaN(date.getTime())) return

        const full = formatter.format(date).replace(",", "")

        if (el.dataset.format === "time") {
          el.textContent = clock.format(date)
          el.title = full
        } else if (el.dataset.format === "label") {
          el.title = full
        } else {
          el.textContent = full
        }
      }

      export default {
        mounted() {
          renderLocalTime(this.el)
        },

        updated() {
          renderLocalTime(this.el)
        },
      }
    </script>
    """
  end

  attr :id, :string, required: true
  attr :tab, :string, required: true
  attr :active_tab, :string, required: true
  attr :label, :string, required: true
  attr :icon, :string, required: true
  attr :badge, :integer, default: 0, doc: "how much waits for the viewer there"
  attr :badge_id, :string, default: nil

  @doc """
  A tab of the open group as a row of a menu, which closes on the pick. The
  tab on screen is the active row.
  """
  def group_tab_button(assigns) do
    ~H"""
    <.menu_item
      id={@id}
      icon={@icon}
      label={@label}
      active={@active_tab == @tab}
      data-dropdown-close
      phx-click="switch_tab"
      phx-value-tab={@tab}
    >
      <.count_badge
        :if={@badge > 0}
        id={@badge_id}
        count={@badge}
        tone={:attention}
        class="shrink-0"
      />
    </.menu_item>
    """
  end

  attr :id, :string, required: true
  attr :event, :string, required: true
  attr :view, :string, required: true
  attr :active, :boolean, required: true
  attr :icon, :string, required: true
  attr :label, :string, required: true
  attr :label_class, :any, default: nil

  # One option of a list/folders view switch.
  def view_toggle_button(assigns) do
    ~H"""
    <button
      id={@id}
      type="button"
      phx-click={@event}
      phx-value-view={@view}
      aria-pressed={to_string(@active)}
      title={@label}
      class={[
        "inline-flex items-center gap-1.5 rounded-full px-3 py-1 text-xs font-semibold transition duration-150 ease-out phx-click-loading:opacity-70",
        if(@active,
          do: "bg-base-100 text-base-content shadow-sm",
          else: "text-base-content/65 hover:text-base-content"
        )
      ]}
    >
      <.icon name={@icon} class="size-4" />
      <span class={@label_class}>{@label}</span>
    </button>
    """
  end

  attr :id, :string, required: true
  attr :form, Phoenix.HTML.Form, required: true, doc: "a group form with `inherits_members`"

  attr :roles, :list,
    required: true,
    doc: "the parent's roles but everyone (`Access.inheritable_roles/1`)"

  attr :note, :string, default: nil, doc: "what saving does to those already in"

  @doc """
  The roles of the parent group a sub-group takes its members in by, below
  the "Inherit members" switch and only while it is on. No role picked takes
  every member (`Group.inherit_role_keys`).
  """
  def inherit_roles_picker(assigns) do
    assigns =
      assigns
      |> assign(:field, assigns.form[:inherit_role_keys])
      |> assign(
        :on,
        Phoenix.HTML.Form.normalize_value("checkbox", assigns.form[:inherits_members].value)
      )

    ~H"""
    <fieldset
      :if={@on and @roles != []}
      id={@id}
      class="mt-1 mb-2 rounded-box border border-base-300 bg-base-200/40 px-3 pt-2 pb-2.5"
    >
      <legend class="px-1 text-xs font-semibold text-base-content/80">
        {gettext("Only members with one of these roles")}
      </legend>
      <input type="hidden" name={@field.name <> "[]"} value="" />
      <div class="flex flex-wrap gap-1.5">
        <label
          :for={role <- @roles}
          id={"#{@id}-#{role.key}"}
          class="inline-flex h-8 cursor-pointer items-center gap-1.5 rounded-full border border-base-300 bg-base-100 px-3 text-xs font-semibold transition duration-150 ease-out hover:border-primary/50 hover:text-primary active:scale-95 has-checked:border-primary has-checked:bg-primary has-checked:text-primary-content has-focus-visible:ring-2 has-focus-visible:ring-primary/40"
        >
          <input
            type="checkbox"
            name={@field.name <> "[]"}
            value={role.key}
            checked={role.key in List.wrap(@field.value)}
            class="sr-only"
          />
          <.icon name={RolesTab.role_icon(role)} class="size-3.5" />
          {RolesTab.role_label(role)}
        </label>
      </div>
      <p class="mt-2 text-xs text-base-content/65">
        {gettext(
          "With none picked, every member comes in. Whoever comes in brings all their roles, and leaves on losing the last of the picked ones."
        )}
      </p>
      <p :if={@note} class="mt-1 text-xs text-base-content/65">{@note}</p>
      <p
        :for={error <- @field.errors}
        class="mt-1 flex items-center gap-1.5 text-sm text-error"
        role="alert"
      >
        <.icon name="hero-exclamation-circle" class="size-4 shrink-0" />
        {translate_error(error)}
      </p>
    </fieldset>
    """
  end

  attr :field, :any, required: true

  def group_picture_form_field(assigns) do
    assigns =
      assigns
      |> assign(:max_group_picture_upload_size, @max_group_picture_upload_size)
      |> assign(:max_group_picture_dimension, @max_group_picture_dimension)

    ~H"""
    <.input
      field={@field}
      id={@field.id}
      label={gettext("Group picture URL")}
      type="text"
      placeholder={gettext("https://example.com/group.png or data:image/...")}
    />
    <div
      id={"#{@field.id}-picker"}
      phx-hook=".GroupPicturePicker"
      phx-update="ignore"
      data-input-id={@field.id}
      data-max-file-size={@max_group_picture_upload_size}
      data-max-dimension={@max_group_picture_dimension}
      data-file-too-large-message={gettext("Choose an image smaller than 5 MB.")}
      data-invalid-image-message={gettext("Choose a valid image file.")}
      data-processing-message={gettext("Could not process that image.")}
      class="mb-4 rounded-3xl border border-base-300/70 bg-base-200/40 p-4"
    >
      <div class="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
        <div class="space-y-1">
          <p class="text-sm font-semibold text-base-content">{gettext("Upload from your device")}</p>

          <p class="text-xs leading-5 text-base-content/70">
            {gettext("Images are resized to fit within 200 x 200 and files over 5 MB are rejected.")}
          </p>
        </div>

        <div class="flex flex-wrap gap-2">
          <label
            for={"#{@field.id}-file"}
            class={button_class("secondary", "sm")}
          >
            <.icon name="hero-photo" class="size-4" /> {gettext("Choose image")}
          </label>
          <button
            type="button"
            data-group-picture-clear
            class={button_class("ghost", "sm")}
          >
            <.icon name="hero-x-mark" class="size-4" /> {gettext("Clear image")}
          </button>
        </div>
      </div>

      <input
        id={"#{@field.id}-file"}
        type="file"
        accept="image/*"
        class="sr-only"
        data-group-picture-file
      />
      <p
        data-group-picture-error
        class="mt-3 hidden items-center gap-2 text-sm text-error"
        role="status"
        aria-live="polite"
      >
        <.icon name="hero-exclamation-circle" class="size-5 shrink-0" /> <span></span>
      </p>
    </div>

    <%= if preview_url = group_picture_url(@field.value) do %>
      <div class="mb-4 flex items-center gap-4 rounded-3xl border border-base-300/70 bg-base-100 p-4 shadow-sm">
        <div class="flex size-[72px] items-center justify-center overflow-hidden rounded-2xl border border-base-300/70 bg-base-200">
          <img
            src={preview_url}
            alt={gettext("Group picture preview")}
            class="h-full w-full object-cover"
          />
        </div>

        <p class="text-sm text-base-content/70">
          {gettext("Preview of the current group picture value.")}
        </p>
      </div>
    <% end %>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".GroupPicturePicker">
      const supportedOutputTypes = new Set(["image/jpeg", "image/png", "image/webp"])

      const readMaxValue = (value, fallback) => {
        const parsedValue = Number.parseInt(value || "", 10)

        return Number.isNaN(parsedValue) ? fallback : parsedValue
      }

      const outputTypeFor = file => {
        if (supportedOutputTypes.has(file.type)) {
          return file.type
        }

        return "image/png"
      }

      const loadImage = file =>
        new Promise((resolve, reject) => {
          const objectUrl = URL.createObjectURL(file)
          const image = new Image()

          image.onload = () => {
            URL.revokeObjectURL(objectUrl)
            resolve(image)
          }

          image.onerror = () => {
            URL.revokeObjectURL(objectUrl)
            reject(new Error("invalid-image"))
          }

          image.src = objectUrl
        })

      const resizeImage = (image, maxDimension, file) => {
        const scale = Math.min(
          maxDimension / image.naturalWidth,
          maxDimension / image.naturalHeight,
          1
        )
        const width = Math.max(1, Math.round(image.naturalWidth * scale))
        const height = Math.max(1, Math.round(image.naturalHeight * scale))
        const canvas = document.createElement("canvas")
        const context = canvas.getContext("2d")

        if (!context) {
          throw new Error("missing-canvas-context")
        }

        canvas.width = width
        canvas.height = height
        context.drawImage(image, 0, 0, width, height)

        return canvas.toDataURL(outputTypeFor(file), 0.92)
      }

      const dispatchFormUpdate = input => {
        input.dispatchEvent(new Event("input", { bubbles: true }))
        input.dispatchEvent(new Event("change", { bubbles: true }))
      }

      export default {
        mounted() {
          this.fileInput = this.el.querySelector("[data-group-picture-file]")
          this.errorContainer = this.el.querySelector("[data-group-picture-error]")
          this.errorText = this.errorContainer?.querySelector("span")
          this.clearButton = this.el.querySelector("[data-group-picture-clear]")
          this.maxFileSize = readMaxValue(this.el.dataset.maxFileSize, 5 * 1024 * 1024)
          this.maxDimension = readMaxValue(this.el.dataset.maxDimension, 200)

          this.handleFileChange = async event => {
            const file = event.target.files?.[0]

            this.clearError()

            if (!file) {
              return
            }

            if (file.size > this.maxFileSize) {
              this.showError(this.el.dataset.fileTooLargeMessage)
              this.fileInput.value = ""
              return
            }

            try {
              const image = await loadImage(file)
              const resizedDataUrl = resizeImage(image, this.maxDimension, file)
              const sourceInput = document.getElementById(this.el.dataset.inputId)

              if (!sourceInput) {
                throw new Error("missing-source-input")
              }

              sourceInput.value = resizedDataUrl
              dispatchFormUpdate(sourceInput)
            } catch (error) {
              console.error("Unable to process selected group image", error)
              this.showError(
                this.el.dataset.processingMessage || this.el.dataset.invalidImageMessage
              )
            } finally {
              if (this.fileInput) {
                this.fileInput.value = ""
              }
            }
          }

          this.handleClear = event => {
            event.preventDefault()
            this.clearError()

            const sourceInput = document.getElementById(this.el.dataset.inputId)

            if (!sourceInput) {
              return
            }

            sourceInput.value = ""
            dispatchFormUpdate(sourceInput)

            if (this.fileInput) {
              this.fileInput.value = ""
            }
          }

          this.fileInput?.addEventListener("change", this.handleFileChange)
          this.clearButton?.addEventListener("click", this.handleClear)
        },

        destroyed() {
          this.fileInput?.removeEventListener("change", this.handleFileChange)
          this.clearButton?.removeEventListener("click", this.handleClear)
        },

        showError(message) {
          if (!this.errorContainer || !this.errorText || !message) {
            return
          }

          this.errorText.textContent = message
          this.errorContainer.classList.remove("hidden")
          this.errorContainer.classList.add("flex")
        },

        clearError() {
          if (!this.errorContainer || !this.errorText) {
            return
          }

          this.errorText.textContent = ""
          this.errorContainer.classList.add("hidden")
          this.errorContainer.classList.remove("flex")
        },
      }
    </script>
    """
  end

  attr :text, :string, required: true
  attr :query, :string, default: ""
  attr :class, :any, default: nil
  attr :match_class, :string, default: "rounded bg-yellow-300 px-0 text-yellow-950"

  def highlighted_text(assigns) do
    assigns = assign(assigns, :segments, highlighted_text_segments(assigns.text, assigns.query))

    # No whitespace between the parts: it would show as a gap around a match.
    ~H"""
    <span class={@class} phx-no-format><span :for={segment <- @segments} class={segment.match? && @match_class}>{segment.text}</span></span>
    """
  end

  attr :id, :string, default: nil
  slot :inner_block, required: true

  @doc """
  The scrolling body of a group tab under its path: one centered column, so
  the settings-like tabs share a width and place. The top space is the
  column's, so a `sticky top-0` bar sticks flush to the scroll area's edge.
  """
  def tab_body(assigns) do
    ~H"""
    <div
      id={@id}
      data-tab-scroll
      class="min-h-0 flex-1 overflow-y-auto overscroll-contain px-2 pb-4 sm:px-4"
    >
      <div class="mx-auto w-full max-w-3xl pt-4">{render_slot(@inner_block)}</div>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :tabs, :list, required: true, doc: "`{key, panel id, label, danger?}`, in order"
  attr :current, :string, required: true, doc: "the key of the card on screen"
  attr :event, :string, required: true, doc: "pushed with the picked key as `section`"

  attr :tab_id_prefix, :string,
    required: true,
    doc: "each tab's id is the prefix, `-` and its key"

  attr :counts, :map, default: %{}, doc: "a number shown after a tab's label, by key"

  @doc """
  The tab bar of a settings tab (edit group, create sub-group) or of a
  top-level page with sections (invitations, requests, the profile forms): it
  sticks to the top of the `tab_body/1` or `page_container/1` it is in, and a
  picked tab starts its card at the top.
  """
  def settings_tabs(assigns) do
    ~H"""
    <nav
      id={@id}
      phx-hook=".SectionTabs"
      role="tablist"
      aria-label={gettext("Sections")}
      class="sticky top-0 z-10 -mx-1 mb-4 flex gap-1 overflow-x-auto rounded-full border border-base-300/70 bg-base-100/90 p-1 shadow-sm backdrop-blur"
    >
      <button
        :for={{key, panel_id, label, danger?} <- @tabs}
        id={"#{@tab_id_prefix}-#{key}"}
        type="button"
        role="tab"
        aria-selected={to_string(@current == key)}
        aria-controls={panel_id}
        phx-click={@event}
        phx-value-section={key}
        class={[
          "inline-flex shrink-0 items-center gap-1.5 rounded-full px-3 py-1.5 text-sm font-medium transition duration-150 ease-out active:scale-95",
          settings_tab_class(@current == key, danger?)
        ]}
      >
        {label}
        <span
          :if={Map.has_key?(@counts, key)}
          class={[
            "min-w-5 rounded-full px-1.5 text-center text-xs font-semibold tabular-nums",
            if(@current == key, do: "bg-base-100/20", else: "bg-base-content/10")
          ]}
        >
          {@counts[key]}
        </span>
      </button>
    </nav>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".SectionTabs">
      // A new card starts at the top of the tab, under its header.
      export default {
        mounted() {
          this.el.addEventListener("click", event => {
            if (!event.target.closest("[role='tab']")) return

            this.el.closest("[data-tab-scroll]")?.scrollTo({top: 0})
          })
        },
      }
    </script>
    """
  end

  defp settings_tab_class(true, false), do: "bg-base-content text-base-100 shadow-sm"
  defp settings_tab_class(true, true), do: "bg-error text-error-content shadow-sm"

  defp settings_tab_class(false, false),
    do: "text-base-content/70 hover:bg-base-200 hover:text-base-content"

  defp settings_tab_class(false, true), do: "text-error hover:bg-error/10 hover:text-error"

  attr :id, :string, required: true
  attr :tab_id, :string, required: true, doc: "the id of the tab that shows the card"
  attr :active, :boolean, required: true, doc: "whether the card is on screen"
  attr :icon, :string, required: true
  attr :title, :string, required: true
  attr :subtitle, :string, required: true
  attr :class, :any, default: nil
  slot :inner_block, required: true

  @doc """
  One card of a settings tab. A card that is not on screen is only hidden,
  so a form around the cards still sends every field.
  """
  def settings_card(assigns) do
    ~H"""
    <section
      id={@id}
      role="tabpanel"
      aria-labelledby={@tab_id}
      class={[
        "rounded-3xl border border-base-300/70 bg-base-100/80 p-4 shadow-sm sm:p-5",
        !@active && "hidden",
        @class
      ]}
    >
      <.card_title icon={@icon} title={@title} subtitle={@subtitle} class="mb-4" />
      {render_slot(@inner_block)}
    </section>
    """
  end

  attr :group, :map, required: true

  attr :path, :list,
    required: true,
    doc: "`Social.list_visible_group_path_for_profile/2` of the group, loaded by the LiveView"

  attr :current_profile, :map, default: nil
  attr :id, :string, default: "group-path"
  attr :class, :any, default: nil

  @doc """
  Where the group sits, on one line. It stands under the group's name, so the
  name itself is left to screen readers, and phones show only the closest
  parent. A direct conversation sits nowhere. In the root, which has no name,
  it is the house that leads to the overview of every group.
  """
  def group_path(assigns) do
    steps = group_path_steps(assigns.group, assigns.path)

    assigns =
      assigns
      |> assign(:steps, steps)
      |> assign(:folded?, Enum.count(steps, &(!&1.is_root)) > 1)

    ~H"""
    <nav
      id={@id}
      aria-label={gettext("Current group path")}
      class={["flex min-w-0 items-center gap-x-1 text-xs leading-4 text-base-content/65", @class]}
    >
      <span :if={@folded?} aria-hidden="true" class="sm:hidden">…</span>
      <%= for {step, idx} <- Enum.with_index(@steps) do %>
        <span
          :if={idx > 0}
          aria-hidden="true"
          class={[
            "text-base-content/35",
            (idx < length(@steps) - 1 or !@folded?) && "max-sm:hidden"
          ]}
        >
          /
        </span>
        <%!-- The root's name is "/": a house leads to the overview of every group. --%>
        <.link
          :if={step.is_root}
          navigate={~p"/groups/#{step.id}/sub_groups"}
          aria-label={gettext("Groups")}
          aria-current={step.id == @group.id && "page"}
          class={[
            "inline-flex shrink-0 items-center transition-colors hover:text-base-content",
            step.id == @group.id && "text-base-content",
            step.id != @group.id && "max-sm:hidden"
          ]}
        >
          <.icon name="hero-home" class="size-4" />
        </.link>
        <.link
          :if={!step.is_root}
          navigate={~p"/groups/#{step.id}/sub_groups"}
          class={[
            "min-w-0 truncate transition-colors hover:text-base-content",
            idx < length(@steps) - 1 && "max-sm:hidden"
          ]}
        >
          {group_identity_name(step, @current_profile)}
        </.link>
      <% end %>
      <span :if={!@group.is_root} class="sr-only">
        {group_identity_name(@group, @current_profile)}
      </span>
    </nav>
    """
  end

  defp group_path_steps(%{is_direct: true}, _path), do: []

  defp group_path_steps(%{is_root: true} = group, path),
    do: Enum.filter(path, &(&1.id == group.id))

  defp group_path_steps(group, path), do: Enum.reject(path, &(&1.id == group.id))

  attr :tabs, :list,
    required: true,
    doc: "`id`, `tab`, `icon`, `label`, `active?`, and maybe `badge`, `badge_id` and `badge_tone`"

  attr :class, :any, default: nil

  @doc """
  The sections of a group. They are equal columns on phones, so all of them
  show and every label fits, and a row of links on wider screens.
  """
  def group_tabs(assigns) do
    ~H"""
    <nav
      :if={@tabs != []}
      id="group-tabs"
      aria-label={gettext("Group sections")}
      class={["flex min-w-0", @class]}
    >
      <button
        :for={tab <- @tabs}
        id={tab.id}
        type="button"
        phx-click="switch_tab"
        phx-value-tab={tab.tab}
        aria-current={tab.active? && "true"}
        class={[
          "flex min-h-11 min-w-0 flex-1 cursor-pointer flex-col items-center justify-center gap-0.5 border-b-2 px-0.5 transition-colors duration-150 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-primary/40 sm:min-h-9 sm:flex-none sm:flex-row sm:gap-1.5 sm:px-3",
          if(tab.active?,
            do: "border-primary text-base-content",
            else: "border-transparent text-base-content/65 hover:text-base-content"
          )
        ]}
      >
        <span class="relative inline-flex">
          <.icon name={tab.icon} class="size-5 shrink-0" />
          <.count_badge
            :if={Map.get(tab, :badge, 0) > 0}
            id={tab.badge_id}
            count={tab.badge}
            tone={Map.get(tab, :badge_tone, :unread)}
            class="absolute -top-1.5 left-3"
          />
        </span>
        <span class={[
          "max-w-full truncate text-[11px] leading-3.5 sm:text-sm sm:leading-5",
          tab.active? && "font-semibold"
        ]}>
          {tab.label}
        </span>
      </button>
    </nav>
    """
  end

  @doc """
  CSS that shows the numbers of polls, for the same reason as
  `thread_unread_css/1`: a vote re-renders this rule set and no message. It holds
  what the viewer may see and nothing else, and only integers, so it is marked
  safe.
  """
  def poll_tally_css(poll_tallies) do
    poll_tallies
    |> Enum.map_join(fn {poll_id, %{voters: voters, options: options}} ->
      ~s(.poll-voters-#{poll_id}::after{content:"#{voters}"}) <> poll_option_css(options, voters)
    end)
    |> Phoenix.HTML.raw()
  end

  defp poll_option_css(nil, _voters), do: ""

  defp poll_option_css(options, voters) do
    Enum.map_join(options, fn {option_id, count} ->
      percent = if voters > 0, do: round(count * 100 / voters), else: 0

      ~s(.poll-count-#{option_id}::after{content:"#{count} · #{percent}%"}) <>
        ".poll-bar-#{option_id}{width:#{min(percent, 100)}%}"
    end)
  end

  attr :id, :string, required: true
  attr :data, :any, required: true
  attr :label, :string, default: "assigns"
  attr :class, :any, default: nil
  attr :open, :boolean, default: false

  def inspect_tree(assigns) do
    ~H"""
    <div
      id={@id}
      class={[
        "rounded-2xl border border-base-300/80 bg-base-100/80 p-3 font-mono text-xs text-base-content/80 shadow-sm",
        @class
      ]}
    >
      <details open={@open}>
        <summary class="cursor-pointer select-none font-semibold text-base-content">{@label}</summary>

        <div class="mt-3 overflow-auto"><.inspect_tree_node label={@label} value={@data} /></div>
      </details>
    </div>
    """
  end

  attr :id, :string, default: nil
  attr :icon, :string, required: true
  attr :title, :string, default: nil
  attr :class, :any, default: nil
  attr :rest, :global

  @doc "A small mark on the corner of an avatar, for the kind of group or profile it is."
  def avatar_mark(assigns) do
    ~H"""
    <span
      id={@id}
      title={@title}
      class={[
        "absolute inline-flex size-4 items-center justify-center rounded-full bg-base-100 text-base-content/70 shadow-sm ring-1 ring-base-300",
        @class
      ]}
      {@rest}
    >
      <.icon name={@icon} class="size-3" />
    </span>
    """
  end

  attr :id, :string, default: nil

  @doc "The mark of a profile that signs for an app's process, not for a person."
  def process_badge(assigns) do
    ~H"""
    <span
      id={@id}
      title={gettext("An app's process, not a person")}
      class="inline-flex h-5 shrink-0 items-center gap-0.5 rounded-full bg-base-200 px-1.5 text-[10px] font-semibold uppercase tracking-wide text-base-content/65"
    >
      <.icon name="hero-cog-6-tooth-micro" class="size-3" />
      {gettext("Process")}
    </span>
    """
  end

  attr :profile, :map, required: true
  attr :avatar_size, :string, default: "size-11"
  attr :text_class, :string, default: "text-sm"
  attr :title, :string, default: nil
  attr :subtitle, :string, default: nil
  attr :me, :boolean, default: false
  attr :online?, :boolean, default: false

  attr :presence_profile_id, :integer,
    default: nil,
    doc: "always render the badge and let `presence_css/1` show it while this profile is online"

  attr :presence_badge_id, :string, default: nil
  attr :sharing_badge_text_class, :string, default: "text-xs"
  attr :current_profile, :map, default: nil

  attr :card, :atom,
    default: nil,
    values: [nil, :dialog, :page],
    doc:
      "how the name opens the profile's card: `:dialog` on the group page (`open_profile_card`), `:page` at `/u/:username`"

  @identity_content ~w(profile avatar_size text_class title subtitle me online? presence_profile_id presence_badge_id sharing_badge_text_class)a

  def profile_identity(assigns) do
    assigns =
      assigns
      |> assign(:content, Map.take(assigns, @identity_content))
      |> assign(:card, card_mode(assigns.card, assigns.profile, assigns.current_profile))

    ~H"""
    <%= case @card do %>
      <% :dialog -> %>
        <button
          type="button"
          phx-click="open_profile_card"
          phx-value-id={@profile.id}
          class="block cursor-pointer rounded-2xl px-1 py-1 text-left transition-colors hover:bg-base-100/70 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40"
        >
          <.profile_identity_content {@content} />
        </button>
      <% :page -> %>
        <.link
          navigate={~p"/u/#{@profile.username}"}
          class="block rounded-2xl px-1 py-1 transition-colors hover:bg-base-100/70 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40"
        >
          <.profile_identity_content {@content} />
        </.link>
      <% nil -> %>
        <.profile_identity_content {@content} />
    <% end %>
    """
  end

  attr :profile, :map, required: true
  attr :avatar_size, :string, default: "size-11"
  attr :text_class, :string, default: "text-sm"
  attr :title, :string, default: nil
  attr :subtitle, :string, default: nil
  attr :me, :boolean, default: false
  attr :online?, :boolean, default: false

  attr :presence_profile_id, :integer,
    default: nil,
    doc: "always render the badge and let `presence_css/1` show it while this profile is online"

  attr :presence_badge_id, :string, default: nil
  attr :sharing_badge_text_class, :string, default: "text-xs"

  defp profile_identity_content(assigns) do
    ~H"""
    <div class="flex min-w-0 items-center gap-3">
      <div class="relative">
        <%!-- @profile: {inspect(@profile)} --%>
        <%= if avatar_url = profile_picture_url(@profile) do %>
          <img
            src={avatar_url}
            alt={@profile.username}
            class={[
              @avatar_size,
              "shrink-0 rounded-full border border-base-300 bg-base-100 object-cover shadow-sm"
            ]}
          />
        <% else %>
          <div class={[
            @avatar_size,
            "flex shrink-0 items-center justify-center rounded-full border border-base-300 bg-base-300 text-xs font-semibold uppercase text-base-content/75 shadow-sm"
          ]}>
            <.icon :if={Profile.process?(@profile)} name="hero-cog-6-tooth" class="size-5" />
            <span :if={!Profile.process?(@profile)}>{profile_initials(initials_name(@profile))}</span>
          </div>
        <% end %>

        <.avatar_mark
          :if={@profile.sharing == :shared and @sharing_badge_text_class != "hidden"}
          icon="hero-users-micro"
          title={gettext("Shared profile")}
          class="bottom-0 left-0 -mb-1 -ml-1"
        />
      </div>

      <div class="min-w-0">
        <div
          :if={@title}
          class="text-xs font-semibold uppercase tracking-[0.16em] text-base-content/65"
        >
          {@title}
        </div>

        <div class={[
          @text_class,
          "flex min-w-0 items-center gap-1.5 font-semibold text-base-content",
          if(@me, do: "italic text-success", else: "")
        ]}>
          <span class="truncate">{Profile.display_name(@profile)}</span>
          <.process_badge :if={Profile.process?(@profile)} />
        </div>

        <div :if={@subtitle} class="truncate text-xs text-base-content/65">{@subtitle}</div>

        <div
          :if={@online? or @presence_profile_id}
          id={@presence_badge_id}
          class={[
            "mt-1 inline-flex items-center gap-1.5 rounded-full bg-emerald-500/12 px-2 py-0.5 text-[11px] font-medium text-emerald-700 dark:text-emerald-300",
            @presence_profile_id && "presence-dot presence-p#{@presence_profile_id}"
          ]}
        >
          <span class="size-2 rounded-full bg-emerald-500" /> <span>{gettext("Online")}</span>
        </div>
      </div>
    </div>
    """
  end

  # In its app's group a process goes with its rule, not by a block.
  defp app_process_here?(%Value{
         group_id: group_id,
         creator: %Profile{kind: :process, app_process: %AppProcess{group_id: group_id}}
       }),
       do: true

  defp app_process_here?(%Value{}), do: false

  # From a sub-group a process made, its name leads to its app, or to the
  # group's processes when it was drawn in Potok; in the app's own group there
  # is nowhere else to go.
  defp process_app_path(%Value{
         group_id: group_id,
         creator: %Profile{
           kind: :process,
           app_process: %AppProcess{group_id: app_group_id, drawn: true}
         }
       })
       when group_id != app_group_id,
       do: ~p"/groups/#{app_group_id}/processes"

  defp process_app_path(%Value{
         group_id: group_id,
         creator: %Profile{
           kind: :process,
           app_process: %AppProcess{group_id: app_group_id} = process
         }
       })
       when group_id != app_group_id do
    if process.alt_description_id,
      do: ~p"/groups/#{app_group_id}/group_home?#{[d: process.alt_description_id]}",
      else: ~p"/groups/#{app_group_id}/group_home"
  end

  defp process_app_path(%Value{}), do: nil

  # A person's card opens for someone else; a process or a deleted
  # profile has none.
  defp card_mode(nil, _profile, _current_profile), do: nil

  defp card_mode(mode, %Profile{kind: :person, id: id}, %{id: current_id}) when id != current_id,
    do: mode

  defp card_mode(_mode, _profile, _current_profile), do: nil

  attr :group, :map, required: true
  attr :avatar_size, :string, default: "size-11"
  attr :text_class, :string, default: "text-sm"
  attr :pending_join_requests_count, :integer, default: 0
  attr :unread_count, :integer, default: 0

  attr :muted_unread_count, :integer,
    default: 0,
    doc: "unread values of a group the viewer silenced, shown in grey when nothing else is"

  attr :muted?, :boolean, default: false, doc: "whether the viewer silenced the group"

  attr :id_prefix, :string,
    default: "group",
    doc: "starts the ids of its marks, for a group shown twice on a page"

  attr :badge_top, :string, default: "-top-2", doc: "how far the counts stand over the avatar"
  attr :current_profile, :map, default: nil
  attr :highlight_query, :string, default: ""
  attr :navigate, :string, default: nil, doc: "where the row leads instead of the group's page"
  slot :subtitle, doc: "a second line under the name, such as the group's tags"

  # The link holds only the name, but its `after:` box covers the whole row:
  # the row opens the group while links in the subtitle stay their own (links
  # can't nest). The avatar spans both lines, so they stay centered on it.
  def group_identity(assigns) do
    ~H"""
    <div class="relative grid w-full grid-cols-[auto_minmax(0,1fr)] items-center gap-x-3 rounded-full pr-4 hover:bg-base-100 active:bg-base-200">
      <div class={["relative shrink-0", @subtitle != [] && "row-span-2"]}>
        <%= if avatar_url = group_identity_picture_url(@group, @current_profile) do %>
          <img
            :if={!@group.is_root}
            src={avatar_url}
            alt={@group.name}
            class={[
              @avatar_size,
              "flex shrink-0 rounded-full border border-base-300 object-cover shadow-sm"
            ]}
          />
          <div
            :if={@group.is_root}
            class={[
              @avatar_size,
              "flex shrink-0 items-center justify-center rounded-full border border-base-300 bg-base-300 text-xs font-semibold uppercase text-base-content/75 shadow-sm"
            ]}
          >
            <.icon name="hero-home" class="size-4" />
          </div>
        <% else %>
          <div class={[
            @avatar_size,
            "flex shrink-0 items-center justify-center rounded-full border border-base-300 bg-base-300 text-xs font-semibold uppercase text-base-content/75 shadow-sm"
          ]}>
            <span :if={!@group.is_root}>{group_initials(@group.name)}</span>
            <.icon :if={@group.is_root} name="hero-home" class="size-4" />
          </div>
        <% end %>

        <.avatar_mark
          :if={!@group.is_direct && !@group.is_root}
          icon={if(@group.is_public, do: "hero-globe-alt-micro", else: "hero-lock-closed-micro")}
          title={if(@group.is_public, do: gettext("Public group"), else: gettext("Private group"))}
          class="bottom-0 left-0 -mb-1 -ml-1"
        />

        <%= if mark = group_kind_mark(@group) do %>
          <.avatar_mark
            id={"#{@id_prefix}-kind-mark-#{@group.id}"}
            data-kind={mark.kind}
            icon={mark.icon}
            title={mark.title}
            class="bottom-0 right-0 -mb-1 -mr-1"
          />
        <% end %>

        <.count_badge
          :if={!@group.is_root and @pending_join_requests_count > 0}
          id={"#{@id_prefix}-pending-join-requests-badge-#{@group.id}"}
          count={@pending_join_requests_count}
          tone={:attention}
          class={["absolute -left-2", @badge_top]}
        />
        <.count_badge
          :if={!@group.is_root and @unread_count > 0}
          id={"#{@id_prefix}-unread-badge-#{@group.id}"}
          count={@unread_count}
          class={["absolute -right-2", @badge_top]}
        />
        <.count_badge
          :if={!@group.is_root and @unread_count == 0 and @muted_unread_count > 0}
          id={"#{@id_prefix}-muted-unread-badge-#{@group.id}"}
          count={@muted_unread_count}
          tone={:muted}
          class={["absolute -right-2", @badge_top]}
        />
      </div>

      <.link
        navigate={@navigate || ~p"/groups/#{@group.id}"}
        class={[
          "flex min-w-0 items-center gap-1.5 after:absolute after:inset-0 after:rounded-full focus-visible:outline-none focus-visible:after:ring-2 focus-visible:after:ring-primary/40",
          @subtitle != [] && "self-end"
        ]}
      >
        <%= if @group.is_root do %>
          <span class="sr-only">{group_identity_name(@group, @current_profile)}</span>
        <% else %>
          <div class={[
            @text_class,
            "truncate font-semibold text-base-content",
            @subtitle != [] && "leading-5"
          ]}>
            <.highlighted_text
              text={group_identity_name(@group, @current_profile)}
              query={@highlight_query}
            />
          </div>
          <span
            :if={@muted?}
            id={"#{@id_prefix}-muted-#{@group.id}"}
            title={gettext("Muted")}
            class="inline-flex shrink-0 text-base-content/50"
          >
            <.icon name="hero-speaker-x-mark" class="size-4" />
            <span class="sr-only">{gettext("Muted")}</span>
          </span>
          <span
            :if={thread_group?(@group)}
            id={"#{@id_prefix}-thread-badge-#{@group.id}"}
            title={gettext("Thread")}
            class="inline-flex shrink-0 items-center gap-1 rounded-full bg-primary/10 px-1.5 py-0.5 text-[10px] font-semibold uppercase leading-none tracking-wide text-primary"
          >
            <.icon name="hero-chat-bubble-left-right" class="size-3" />
            <span class="hidden sm:inline">{gettext("Thread")}</span>
          </span>
        <% end %>
      </.link>

      <%!-- Clicks pass through to the row's link, except on the line's own links and buttons. --%>
      <div
        :if={@subtitle != []}
        class="pointer-events-none relative col-start-2 mt-0.5 flex min-w-0 max-w-full self-start justify-self-start [&_a]:pointer-events-auto [&_button]:pointer-events-auto"
      >
        {render_slot(@subtitle)}
      </div>
    </div>
    """
  end

  @doc """
  What the corner of a group's avatar says about its kind: the preset it was
  made from while it still fits, or an app for any other group that has one;
  nil for a direct conversation, the root or a plain group.
  """
  def group_kind_mark(%{is_direct: true}), do: nil
  def group_kind_mark(%{is_root: true}), do: nil

  def group_kind_mark(group) do
    cond do
      preset = GroupPresets.shown(group) ->
        Map.put(CreateMenu.mark(preset), :kind, preset)

      group.uses_api ->
        %{kind: :app, icon: "hero-puzzle-piece-micro", title: gettext("App")}

      true ->
        nil
    end
  end

  # A thread is the sub-group started from a chat value.
  defp thread_group?(%{parent_value_id: value_id}) when not is_nil(value_id), do: true
  defp thread_group?(_group), do: false

  attr :content, :string, default: ""
  attr :content_format, :any, default: :markdown
  attr :mentions, :map, default: %{}, doc: "resolved `@` mentions to highlight (`Value.mentions`)"

  attr :group_id, :integer,
    default: nil,
    doc: "the group whose description this is: its picture's address gets signed"

  attr :class, :any, default: nil

  # The `rich-content` wrapper lives here, not in the rendered HTML: the
  # sanitizer would strip its class. Galleries come after the cache, as their
  # buttons speak the viewer's language; only HTML that holds one is parsed
  # again (`PotokIdeWeb.Galleries`).
  def formatted_content(assigns) do
    ~H"""
    <div class={[@class, "rich-content"]}>
      {@content
      |> cached_formatted_content(@content_format, @mentions)
      |> Galleries.decorate()
      |> sign_pictures(@group_id)}
    </div>
    """
  end

  # A description shows its own group's picture by a signed address
  # (`Avatars.sign_group_pictures/2`), and the pictures of its files by links
  # signed now (`PostTemplates.Picture.sign_html/1`), which die days after a
  # reader last saw them.
  defp sign_pictures(html, group_id) do
    html
    |> Phoenix.HTML.safe_to_string()
    |> Avatars.sign_group_pictures(group_id)
    |> PostTemplates.Picture.sign_html()
    |> Phoenix.HTML.raw()
  end

  # Markdown parsing + sanitizing is pure in (content, format,
  # mentions) and runs on every render of every streamed value, so the result
  # is memoized, in a cache that keeps what is still shown and lets the rest
  # go (`PotokIde.Cache.Bounded`). The renderer modules' md5s are part of the
  # key, so a code reload (dev) never serves HTML that the old code rendered.
  @formatted_content_cache_ttl :timer.hours(1)

  defp cached_formatted_content(content, content_format, mentions) do
    renderer =
      {__MODULE__.module_info(:md5), PotokIdeWeb.RichContentScrubber.module_info(:md5),
       Mentions.module_info(:md5)}

    key =
      {:formatted_content,
       :crypto.hash(
         :sha256,
         :erlang.term_to_binary({renderer, content, content_format, mentions})
       )}

    PotokIde.Cache.Bounded.fetch(
      PotokIde.Cache.Bounded.rendered_html(),
      key,
      @formatted_content_cache_ttl,
      fn ->
        render_formatted_content(%{
          content: content,
          content_format: content_format,
          mentions: mentions || %{}
        })
      end
    )
  end

  @doc """
  The sanitized HTML of a group's default description, as `formatted_content/1`
  shows it (the `rich-content` wrapper is up to the caller), with the group's
  own picture by a signed address. Nil when there is no text to show: empty, or
  an app, whose description is its source code.
  """
  def description_html(%Group{uses_api: true}), do: nil

  def description_html(%Group{id: id, description: description, description_format: format}) do
    if is_binary(description) and String.trim(description) != "" do
      description
      |> cached_formatted_content(format, %{})
      |> Galleries.decorate()
      |> Phoenix.HTML.safe_to_string()
      |> Avatars.sign_group_pictures(id)
      |> PostTemplates.Picture.sign_html()
    end
  end

  @doc """
  CSS that reveals the `presence-dot` markers of online profiles. Rendered
  once per page outside of streams, so presence changes never re-render
  streamed values or members. Selectors stay unquoted because EEx escapes
  quotes inside `<style>`.
  """
  def presence_css(online_profile_ids) do
    Enum.map_join(online_profile_ids, fn profile_id ->
      ".presence-dot.presence-p#{profile_id}{display:inline-flex}"
    end)
  end

  @doc """
  CSS that shows the unread counts on the chat's thread links, for the same
  reason as `presence_css/1`: a value in a thread re-renders this rule set
  instead of re-reading and re-sending the value that started it. The rules
  need quotes, which EEx would escape, so this is marked safe; it only holds
  integers.
  """
  def thread_unread_css(thread_unread_counts) do
    thread_unread_counts
    |> Enum.map_join(fn {thread_id, count} ->
      badge = "#value-thread-unread-#{thread_id}"
      label = PotokIdeWeb.CoreComponents.badge_label(count, 99)
      ~s(#{badge}{display:inline-flex}#{badge}::after{content:"#{label}"})
    end)
    |> Phoenix.HTML.raw()
  end

  attr :id, :string, required: true
  attr :pill_id_prefix, :string, required: true
  attr :reactions, :list, required: true, doc: "as `Social.group_reaction_summaries/2` gives them"
  attr :can_react, :boolean, default: false
  attr :click, :string, required: true, doc: "the event of a click on a pill, with `:emoji`"
  attr :value_id, :any, default: nil, doc: "sent with that event as `id`"
  attr :class, :any, default: nil
  slot :inner_block, doc: "what follows the pills in their row"

  @doc "One pill per emoji: a click adds the viewer's reaction or takes it back."
  def reaction_pills(assigns) do
    ~H"""
    <div id={@id} class={["flex flex-wrap items-center gap-1", @class]}>
      <button
        :for={reaction <- @reactions}
        id={"#{@pill_id_prefix}-#{reaction.key}"}
        type="button"
        phx-click={@click}
        phx-value-id={@value_id}
        phx-value-emoji={reaction.emoji}
        aria-pressed={to_string(reaction.mine?)}
        title={Enum.join(reaction.names, ", ")}
        disabled={!@can_react}
        class={[
          "inline-flex h-8 items-center gap-1 rounded-full border px-2 leading-none shadow-xs transition duration-150 ease-out sm:h-7",
          "enabled:hover:-translate-y-px enabled:active:scale-95 disabled:cursor-default",
          if(reaction.mine?,
            do: "border-primary/50 bg-primary/10 text-primary",
            else:
              "border-base-300 bg-base-100 text-base-content/70 enabled:hover:border-base-content/25 enabled:hover:bg-base-200"
          )
        ]}
      >
        <span class="text-base leading-none">{reaction.emoji}</span>
        <span class="text-xs font-semibold tabular-nums">{reaction.count}</span>
      </button>
      {render_slot(@inner_block)}
    </div>
    """
  end

  @doc """
  The page's one emoji picker: the `ReactionPicker` hook opens it from any
  `[data-reaction-trigger]`, from the chat composer's emoji button
  (`[data-emoji-insert]`), and for an app that asks (`pickEmoji`). The chat and
  the description take turns on the page, so each of them holds it.
  """
  attr :id, :string, default: "reaction-picker"

  def reaction_picker(assigns) do
    ~H"""
    <div
      id={@id}
      phx-hook="ReactionPicker"
      phx-update="ignore"
      hidden
      role="dialog"
      aria-label={gettext("Add reaction")}
      data-label={gettext("Add reaction")}
      data-locale="en"
      data-data-source={~p"/emoji/en.json"}
      data-i18n={Jason.encode!(emoji_picker_i18n())}
      class="reaction-picker fixed z-50 overflow-hidden border border-base-300 bg-base-100 opacity-0 translate-y-1 shadow-2xl shadow-base-content/10 transition duration-150 ease-out"
    >
    </div>
    """
  end

  attr :id, :string, required: true
  attr :html, :string, required: true, doc: "the app's HTML (the group description)"
  attr :api, :boolean, default: true, doc: "false renders a preview whose API calls are refused"

  attr :storage_key, :string,
    default: nil,
    doc: "page `localStorage` key that keeps the app's `localStorage`; nil keeps it in memory"

  attr :viewer_key, :string,
    default: nil,
    doc: "describes the viewer's access (profile, membership); a new value restarts the app"

  attr :personal_key, :string,
    default: nil,
    doc: "for a guest: page `localStorage` key of the app's personal memory, kept in the browser"

  attr :app_id, :string,
    default: "",
    doc: "which of the group's apps this is (`AppApi.app_id/1`); sent with every API call"

  attr :frame_key, :string,
    required: true,
    doc: "by which the page knows the document it put in the frame (`AppFrameKey`)"

  attr :host, :string,
    default: "page",
    doc: "who runs the app (`AppHost`): its pushes, upload and emoji picker"

  attr :class, :any, default: nil

  @doc """
  Runs an app group's HTML in a sandboxed iframe. Without `allow-same-origin`
  the frame gets an opaque origin: it cannot touch this page, its cookies or
  the LiveSocket, and talks to Potok only through `potok_app_sdk.js` and the
  `GroupAppFrame` hook, which answers no document but this one (`frame_key`).
  The `srcdoc` only changes (and reloads the app) when
  the HTML or `viewer_key` changes: apps load their data once, so one that
  started without access (before its viewer joined) must start again.
  """
  def app_frame(assigns) do
    assigns =
      assign(
        assigns,
        :srcdoc,
        app_frame_srcdoc(assigns)
      )

    ~H"""
    <div
      id={@id}
      phx-hook="GroupAppFrame"
      data-api={to_string(@api)}
      data-app-id={@app_id}
      data-storage-key={@storage_key}
      data-personal-key={@personal_key}
      data-frame-key={@frame_key}
      data-host={@host}
      data-upload={AppHost.upload_name(@host)}
      data-picker={AppHost.picker_id(@host)}
      class={["flex min-h-0 flex-1 flex-col", @class]}
    >
      <%!-- A game may fill the screen and lock the mouse pointer. The phone
           app's WebView refuses the full screen (Capacitor closes it at once,
           iOS has it off): there the viewer folds the bars away with the tab. --%>
      <iframe
        id={"#{@id}-iframe"}
        title={gettext("Group app")}
        sandbox="allow-scripts allow-forms allow-popups allow-popups-to-escape-sandbox allow-modals allow-downloads allow-pointer-lock"
        allowfullscreen
        referrerpolicy="no-referrer"
        srcdoc={@srcdoc}
        class="min-h-0 w-full flex-1 border-0 bg-transparent"
      >
      </iframe>
    </div>
    """
  end

  # Apps written before the sandbox ran inside this page: they use its daisyUI
  # classes and theme, size themselves from the parent of
  # `#group-panel-description` and find the API on its `potok` property (set
  # by the SDK's legacy shim). `potok-app` tells the SDK which app it runs,
  # so it can pick that app's values out of the group's, and `potok-frame` is
  # the key it takes out before the app's code runs.
  defp app_frame_srcdoc(%{html: html, viewer_key: viewer_key, app_id: app_id} = assigns) do
    css_url = ~p"/assets/css/app.css"
    sdk_url = ~p"/assets/js/potok_app_sdk.js"

    viewer_meta =
      if viewer_key do
        ~s(<meta name="potok-viewer" content="#{escape_attr(viewer_key)}">)
      end

    app_meta =
      ~s(<meta name="potok-app" content="#{escape_attr(app_id || "")}">) <>
        ~s(<meta name="potok-frame" content="#{escape_attr(assigns.frame_key)}">)

    # An app reads its language off the page, as nothing else tells it.
    lang = Locale.html_lang(Gettext.get_locale(PotokIdeWeb.Gettext))

    """
    <!doctype html><html lang="#{escape_attr(lang)}"><head><meta charset="utf-8">\
    <meta name="viewport" content="width=device-width, initial-scale=1">#{viewer_meta}#{app_meta}\
    <base target="_blank"><link rel="stylesheet" href="#{css_url}">\
    <style>html,body{height:100%}</style>\
    <script src="#{sdk_url}"></script></head>\
    <body><div id="group-panel-description">\
    #{UTF8.replace_invalid(html || "")}</div></body></html>\
    """
  end

  defp escape_attr(value),
    do: value |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

  # A post of a group's own template this group cannot use (deleted, or of a
  # group elsewhere) opens as text.
  defp known({kind, %{template: id}} = decoded, catalog) when kind in [:post, :changed] do
    if PostTemplates.custom?(id) and not PostTemplates.form?(id, catalog),
      do: :orphan,
      else: decoded
  end

  defp known(decoded, _catalog), do: decoded

  @doc "Name of the group's default description next to its alternative ones."
  def default_description_label(%Group{description_name: name})
      when is_binary(name) and name != "",
      do: name

  def default_description_label(%Group{}), do: gettext("Description")

  attr :id_prefix, :string,
    required: true,
    doc: "prefix of the workspace's ids, unique on the page"

  attr :description_field, Phoenix.HTML.FormField, required: true
  attr :format_field, Phoenix.HTML.FormField, required: true
  attr :uses_api, :any, required: true, doc: "the form's `uses_api` value"
  attr :format_options, :list, required: true

  attr :templates, :boolean,
    default: false,
    doc: "whether the description can be written through a template"

  attr :template_list_open, :boolean, default: false

  attr :picture_upload, :any,
    default: nil,
    doc: "the upload of a template's picture, when its author may add a file"

  attr :catalog, :list, default: [], doc: "the group's own templates (`Custom.form_template/2`)"
  attr :video_upload, :any, default: nil, doc: "the upload of a template's video"

  attr :refresh, :string,
    default: nil,
    doc: "the description's id for a refresh of its app (\"\" for the default), nil for none"

  attr :archive_name, :string,
    default: nil,
    doc: "name of the ZIP an app's description downloads as, without `.zip`"

  @doc """
  Writes a description (the default one or an alternative): editor,
  side-by-side or preview layout with a live preview, and the format choice.
  The layout is remembered for the browser session. With `templates` the
  editor can be a template's form instead (`DescriptionTemplateForm`).

  An app has no template, editor or preview: it goes in and out as a file
  (`app_archive/1`), and its format is HTML, which the changesets force too.
  """
  def description_workspace(assigns) do
    app? = assigns.uses_api in [true, "true"]
    # An article or a page of a site is written in the site's block editor,
    # which keeps its blocks in a first-line comment: a template here would
    # write over them.
    site? = String.starts_with?(to_string(assigns.description_field.value), "<!--potok-site ")
    templates? = assigns.templates and not app? and not site?

    decoded =
      if templates?,
        do: assigns.description_field.value |> Post.decode() |> known(assigns.catalog),
        else: :free

    assigns =
      assigns
      |> assign(:app?, app?)
      |> assign(:site?, site?)
      |> assign(:templates?, templates?)
      |> assign(:decoded, decoded)
      |> assign(:post, with({:post, post} <- decoded, do: post, else: (_other -> nil)))

    ~H"""
    <div>
      <DescriptionTemplateForm.chooser
        :if={@templates?}
        id_prefix={@id_prefix}
        decoded={@decoded}
        open={@template_list_open}
        replaces_text={!@post and !blank_text?(@description_field.value)}
        catalog={@catalog}
      />
      <p
        :if={@templates? and @decoded == :orphan}
        id={"#{@id_prefix}-template-gone"}
        class="mt-3 rounded-2xl border border-base-300 bg-base-200/50 px-4 py-3 text-sm"
      >
        {gettext(
          "The template this description was made with is gone, or this group cannot use it. The description stays as it is and opens as text."
        )}
      </p>
      <p
        :if={@templates and @app?}
        id={"#{@id_prefix}-template-app"}
        class="mt-4 text-sm text-base-content/65"
      >
        {gettext("Templates are for written descriptions. This description is an app.")}
      </p>
      <p
        :if={@templates and @site? and !@app?}
        id={"#{@id_prefix}-site-written"}
        class="mt-4 rounded-2xl border border-base-300 bg-base-200/50 px-4 py-3 text-sm"
      >
        {gettext(
          "This text was written on a site, in its editor, so templates are not offered for it. Change it on the site: a change made here stays, but the site then opens the text as HTML."
        )}
      </p>

      <.app_archive
        :if={@app?}
        id_prefix={@id_prefix}
        field={@description_field}
        archive_name={@archive_name}
        refresh={@refresh}
      />

      <div :if={!@app?} class="group-description-workspace mt-4">
        <div
          id={"#{@id_prefix}-layout-selector"}
          phx-hook=".PersistDescriptionLayout"
          phx-update="ignore"
          data-storage-key="potok:group-description-layout"
        >
          <input
            :for={layout <- ~w(editor split preview)}
            id={"#{@id_prefix}-layout-#{layout}"}
            type="radio"
            name={"#{@id_prefix}-layout"}
            value={layout}
            class="group-description-layout-input sr-only"
            checked={layout == "split"}
          />
          <div class="group-description-layout-controls mb-4 flex flex-wrap gap-2">
            <label
              for={"#{@id_prefix}-layout-editor"}
              data-layout="editor"
              class="group-description-layout-button"
            >
              {gettext("Editor")}
            </label>
            <label
              for={"#{@id_prefix}-layout-split"}
              data-layout="split"
              class="group-description-layout-button"
            >
              {gettext("Split")}
            </label>
            <label
              for={"#{@id_prefix}-layout-preview"}
              data-layout="preview"
              class="group-description-layout-button"
            >
              {gettext("Preview")}
            </label>
          </div>
        </div>

        <script :type={Phoenix.LiveView.ColocatedHook} name=".PersistDescriptionLayout">
          const validLayouts = new Set(["editor", "split", "preview"])

          const storedLayout = el => {
            const storageKey = el.dataset.storageKey
            if (!storageKey) return null

            const value = window.sessionStorage.getItem(storageKey)
            return validLayouts.has(value) ? value : null
          }

          const persistLayout = (el, value) => {
            const storageKey = el.dataset.storageKey
            if (!storageKey || !validLayouts.has(value)) return

            window.sessionStorage.setItem(storageKey, value)
          }

          const applyStoredLayout = el => {
            const value = storedLayout(el)
            if (!value) return

            const input = el.querySelector(`input[type="radio"][value="${value}"]`)
            if (input) input.checked = true
          }

          export default {
            mounted() {
              applyStoredLayout(this.el)

              this.handleChange = event => {
                if (event.target?.type !== "radio") return

                persistLayout(this.el, event.target.value)
              }

              this.el.addEventListener("change", this.handleChange)
            },

            destroyed() {
              this.el.removeEventListener("change", this.handleChange)
            },
          }
        </script>

        <div class="grid group-description-layout min-h-112 gap-4 grid-cols-2 card-body p-0">
          <div class="group-description-pane group-description-pane-editor rounded-2xl border border-base-300/80 bg-base-100/80 p-3 shadow-sm">
            <DescriptionTemplateForm.fields
              :if={@post}
              id_prefix={@id_prefix}
              post={@post}
              picture_upload={@picture_upload}
              video_upload={@video_upload}
              catalog={@catalog}
            />
            <.input
              :if={!@post}
              field={@description_field}
              type="textarea"
              rows="16"
              phx-debounce="500"
            />
          </div>

          <div class="group-description-pane group-description-pane-preview rounded-2xl border border-base-300/80 bg-base-100/80 p-4 shadow-sm">
            <div class="mb-3 text-xs font-semibold uppercase tracking-[0.2em] text-base-content/65">
              {gettext("Live preview")}
            </div>

            <div
              :if={blank_text?(@description_field.value)}
              class="flex min-h-48 items-center justify-center rounded-2xl border border-dashed border-base-300 bg-base-200/50 px-6 text-center text-sm text-base-content/65"
            >
              {gettext("Start typing to preview the description.")}
            </div>

            <.formatted_content
              :if={!blank_text?(@description_field.value)}
              content={@description_field.value || ""}
              content_format={normalize_description_format(@format_field.value)}
              class="min-h-48"
            />
          </div>
        </div>
      </div>

      <%!-- An app is HTML: the params still say Markdown on the change that
           turns the switch on, so the app decides what is checked, and the
           next change sends HTML. --%>
      <div :if={!@post} class="mt-3 flex items-start gap-4 h-3/4 overflow-auto">
        <fieldset id={"#{@id_prefix}-format"} class="fieldset">
          <div class="flex flex-wrap gap-3">
            <label
              :for={{label, value} <- @format_options}
              class={[
                "inline-flex items-center gap-2",
                (@app? and value != :html) && "cursor-not-allowed opacity-50"
              ]}
            >
              <input
                type="radio"
                id={"#{@id_prefix}-format-#{value}"}
                name={@format_field.name}
                value={Atom.to_string(value)}
                checked={
                  if(@app?,
                    do: value == :html,
                    else: description_format_checked?(@format_field.value, value)
                  )
                }
                disabled={@app? and value != :html}
                class="radio radio-sm"
              /> <span>{label}</span>
            </label>
          </div>
          <p :if={@app?} id={"#{@id_prefix}-format-app"} class="text-xs text-base-content/65">
            {gettext("An app is always HTML.")}
          </p>
        </fieldset>
      </div>
    </div>
    """
  end

  @doc "The name of one of Potok's apps (`AppBuilds`), as the Create sub-group menu says it."
  def app_name("potok-feed-creator"), do: "FeedCreator"

  def app_name(app) do
    preset = AppBuilds.preset(app)
    Enum.find_value(CreateMenu.kinds(), app, &(&1.key == preset && &1.title))
  end

  defp refresh_confirm(app) do
    confirm =
      gettext(
        "Replace the app's code with the newest version? Its data stay. If someone changed its code by hand, download it first."
      )

    if app == "potok-feed",
      do: confirm <> " " <> gettext("FeedCreator in %{name} is refreshed too.", name: ".feed"),
      else: confirm
  end

  attr :id_prefix, :string, required: true
  attr :field, Phoenix.HTML.FormField, required: true, doc: "the description's field"
  attr :archive_name, :string, default: nil
  attr :refresh, :string, default: nil

  # An app's description goes in and out as a file, read and written in the
  # browser (`DescriptionArchive`, assets/js/description_archive.js): a ZIP
  # with one HTML file, or the HTML file itself, and back as a ZIP holding
  # `index.html`. No file reaches the server: the HTML goes into the hidden
  # field, which the form sends as it sends typed text. The buttons and the
  # hook's line about the file stay the hook's; the size is the server's.
  defp app_archive(assigns) do
    html = if is_binary(assigns.field.value), do: assigns.field.value, else: ""
    # Which of Potok's apps it is, only where a saved description can be refreshed.
    status = if assigns.refresh && html != "", do: AppBuilds.status(html)

    assigns =
      assigns
      |> assign(:html, html)
      |> assign(:size, byte_size(html))
      |> assign(:file_name, archive_file_name(assigns.archive_name))
      |> assign(:app, with({_state, app} <- status, do: app))
      |> assign(:outdated, match?({:outdated, _app}, status))

    ~H"""
    <div
      id={"#{@id_prefix}-app"}
      class="mt-4 rounded-2xl border border-base-300/80 bg-base-100/80 p-4 shadow-sm"
    >
      <input type="hidden" id={"#{@id_prefix}-app-html"} name={@field.name} value={@html} />

      <div class="flex items-start gap-3">
        <span class="inline-flex size-10 shrink-0 items-center justify-center rounded-xl bg-primary/10 text-primary">
          <.icon name="hero-archive-box" class="size-5" />
        </span>
        <div class="min-w-0">
          <p id={"#{@id_prefix}-app-size"} class="font-medium text-base-content">
            <%= cond do %>
              <% @size == 0 -> %>
                {gettext("No app yet")}
              <% @app -> %>
                {gettext("The %{name} app, %{size}",
                  name: app_name(@app),
                  size: format_bytes(@size)
                )}
              <% true -> %>
                {gettext("App, %{size}", size: format_bytes(@size))}
            <% end %>
          </p>
          <p class="mt-0.5 text-xs text-base-content/65">
            {gettext(
              "Upload a ZIP with one HTML file, or the HTML file itself. Download gives the app back as a ZIP with index.html. The file stays on your device: only the app's HTML goes into the description."
            )}
          </p>
        </div>
      </div>

      <div
        :if={@outdated}
        id={"#{@id_prefix}-app-outdated"}
        class="mt-3 flex flex-wrap items-center justify-between gap-3 rounded-2xl border border-primary/30 bg-primary/5 px-3 py-2.5 text-sm"
      >
        <p class="min-w-0 flex-1 text-base-content/80">
          {gettext("Potok has a newer version of %{name}. The app's data stay.",
            name: app_name(@app)
          )}
        </p>
        <.button
          id={"#{@id_prefix}-app-refresh"}
          type="button"
          size="sm"
          variant="primary"
          phx-click="refresh_app"
          phx-value-alt={@refresh}
          data-confirm={refresh_confirm(@app)}
        >
          <.icon name="hero-arrow-path" class="size-4" /> {gettext("Refresh to the newest")}
        </.button>
      </div>

      <div
        id={"#{@id_prefix}-app-archive"}
        phx-hook="DescriptionArchive"
        phx-update="ignore"
        data-input={"#{@id_prefix}-app-html"}
        data-file-name={@file_name}
        data-msg-loaded={
          gettext("%{file} is in the description, %{size}. Save the changes to keep it.",
            file: "{file}",
            size: "{size}"
          )
        }
        data-msg-skipped={
          gettext("The other files in the archive are not used yet (%{count}).", count: "{count}")
        }
        data-msg-not-zip={gettext("This is not a ZIP archive or an HTML file, or it is damaged.")}
        data-msg-no-html={gettext("There is no HTML file in the archive.")}
        data-msg-many-html={
          gettext("The archive holds more than one HTML file. Leave only one in it.")
        }
        data-msg-unsupported={
          gettext("The archive is locked with a password or packed in a way the browser cannot open.")
        }
        data-msg-not-utf8={gettext("The HTML file is not in UTF-8. Save it as UTF-8 and try again.")}
        data-msg-too-big={gettext("The HTML file is too big for a description.")}
        data-msg-browser={gettext("This browser cannot open ZIP archives. Try a newer one.")}
        data-msg-empty={gettext("There is no app to download yet.")}
        data-msg-native={gettext("Download the ZIP in a browser: the phone app cannot save it.")}
        data-msg-failed={gettext("The file could not be read.")}
      >
        <input
          type="file"
          accept=".zip,.html,.htm,application/zip,text/html"
          tabindex="-1"
          aria-hidden="true"
          class="sr-only"
          data-archive-file
        />
        <div class="mt-4 flex flex-wrap gap-2">
          <.button
            id={"#{@id_prefix}-app-upload"}
            type="button"
            variant="primary"
            size="sm"
            data-archive-upload
          >
            <.icon name="hero-arrow-up-tray" class="size-4" />
            {gettext("Upload ZIP")}
          </.button>
          <.button
            id={"#{@id_prefix}-app-download"}
            type="button"
            size="sm"
            data-archive-download
          >
            <.icon name="hero-arrow-down-tray" class="size-4" />
            {gettext("Download ZIP")}
          </.button>
        </div>
        <p
          id={"#{@id_prefix}-app-message"}
          class="mt-3 text-sm text-base-content/80 data-error:text-error"
          aria-live="polite"
          hidden
          data-archive-message
        >
        </p>
      </div>
    </div>
    """
  end

  # A name every file system takes: Windows refuses these characters.
  defp archive_file_name(name) do
    name = if is_binary(name), do: name, else: ""

    case name
         |> String.replace(~r/[\\\/:*?"<>|\x00-\x1F]+/u, " ")
         |> String.replace(~r/\s+/u, " ")
         |> String.trim() do
      "" -> gettext("app")
      clean -> String.slice(clean, 0, 120)
    end
  end

  defp description_format_checked?(current_value, option_value)
       when is_atom(current_value) and is_atom(option_value),
       do: current_value == option_value

  defp description_format_checked?(current_value, option_value) when is_binary(current_value),
    do: current_value == Atom.to_string(option_value)

  defp description_format_checked?(_, _), do: false

  defp normalize_description_format(current_value) when current_value in [:markdown, :html],
    do: current_value

  defp normalize_description_format("markdown"), do: :markdown
  defp normalize_description_format("html"), do: :html
  defp normalize_description_format(_), do: :markdown

  defp blank_text?(text), do: is_nil(text) or String.trim(text) == ""

  @doc """
  The buttons of a value's actions, once for the whole chat: each value sends
  only which of them it takes (`data-actions` of `value_message/1`), and the
  `.ValueActions` hook copies those in, with the value's id, author and link.
  Drawn for every value, they were ~4 KB of its ~6 KB, sent to every viewer
  with each new message, edit and reaction. Hidden, and not inside the
  stream, so patches never touch the copies.
  """
  def value_actions_template(assigns) do
    ~H"""
    <div id="value-actions-template" hidden>
      <.icon_button
        id="value-action-reply"
        type="button"
        phx-click="start_reply_value"
        data-value-action="reply"
        icon="hero-arrow-uturn-left"
        label={gettext("Reply")}
        size="xs"
      />
      <%!-- Once the thread exists, the footer pill opens it instead. --%>
      <.icon_button
        id="value-action-thread"
        type="button"
        phx-click="open_value_thread"
        data-value-action="thread"
        icon="hero-chat-bubble-left-right"
        label={gettext("Reply in thread")}
        size="xs"
        class="phx-click-loading:pointer-events-none phx-click-loading:animate-pulse"
      />
      <%!-- Opens the page's single emoji picker (`ReactionPicker` hook in the values tab). --%>
      <.icon_button
        id="value-action-react"
        type="button"
        data-reaction-trigger
        data-value-action="react"
        aria-haspopup="dialog"
        icon="hero-face-smile"
        label={gettext("Add reaction")}
        size="xs"
      />
      <TagComponents.tag_button
        id="value-action-tags"
        kind={:value}
        item_id={0}
        data-value-action="tags"
      />
      <%!-- Opens the chat at the value, for whoever may read it; shared or
           copied on the click itself (`longpress.js`). The hook adds the
           group and the value to this. --%>
      <.icon_button
        id="value-action-link"
        type="button"
        data-share-link={url(~p"/groups")}
        data-value-action="link"
        icon="hero-link"
        label={gettext("Message link")}
        size="xs"
      />
      <.icon_button
        id="value-action-edit"
        type="button"
        phx-click="start_edit_value"
        data-value-action="edit"
        icon="hero-pencil-square"
        label={gettext("Edit message")}
        size="xs"
      />
      <%!-- The hook puts the author's name in place of `%{username}`. --%>
      <.icon_button
        id="value-action-block"
        type="button"
        phx-click="block_value_author"
        data-value-action="block"
        data-confirm={
          gettext("Block %{username} in this group? A member is also removed from it.",
            username: "%{username}"
          )
        }
        icon="hero-no-symbol"
        label={gettext("Block in this group")}
        variant="danger"
        size="xs"
      />
      <%!-- Goes to the group's admins (`ValueReports`), through a dialog. --%>
      <.icon_button
        id="value-action-report"
        type="button"
        phx-click="report_value_open"
        data-value-action="report"
        icon="hero-flag"
        label={gettext("Report to admins")}
        size="xs"
      />
      <.icon_button
        id="value-action-block-profile"
        type="button"
        phx-click="block_value_profile"
        data-value-action="block-profile"
        data-confirm={
          gettext(
            "Block %{username}? Neither of you will write in this conversation any more.",
            username: "%{username}"
          )
        }
        icon="hero-no-symbol"
        label={gettext("Block profile")}
        variant="danger"
        size="xs"
      />
      <.icon_button
        id="value-action-delete"
        type="button"
        phx-click="delete_value"
        data-value-action="delete"
        data-confirm={gettext("Are you sure you want to delete this message?")}
        icon="hero-trash"
        label={gettext("Delete message")}
        variant="danger"
        size="xs"
      />
      <%!-- A poll's message, `data-poll` on its actions. --%>
      <.icon_button
        id="value-action-delete-poll"
        type="button"
        phx-click="delete_value"
        data-value-action="delete"
        data-confirm={
          dgettext("polls", "Delete this message? The poll goes with it, with all its votes.")
        }
        icon="hero-trash"
        label={gettext("Delete message")}
        variant="danger"
        size="xs"
      />
    </div>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".ValueActions">
      // The buttons a value takes, copied from `#value-actions-template` as the
      // server would have drawn them: the ids, `phx-value-id` and the rest that
      // tests, `ValueSheet`, `ReactionPicker` and `longpress.js` read. The box
      // is ignored by patches but for its `data-` attributes, so `updated`
      // copies again when what the value takes changed (editing it).
      export default {
        mounted() { this.fill() },
        updated() { if (this.el.dataset.actions !== this.filled) this.fill() },
        fill() {
          const template = document.getElementById("value-actions-template")
          const value = this.el.closest("[data-value-id]")
          if (!template || !value) return

          const id = value.dataset.valueId
          const author = value.dataset.author || ""
          const actions = (this.el.dataset.actions || "").split(" ").filter(Boolean)

          const buttons = actions.flatMap(action => {
            const source = template.querySelector(
              `#value-action-${action === "delete" && this.el.hasAttribute("data-poll") ? "delete-poll" : action}`
            )
            if (!source) return []

            const button = source.cloneNode(true)
            button.id = `value-${action}-${id}`
            if (button.hasAttribute("phx-click")) button.setAttribute("phx-value-id", id)
            if (button.hasAttribute("data-reaction-trigger")) button.dataset.valueId = id
            if (button.dataset.shareLink) {
              button.dataset.shareLink = `${button.dataset.shareLink}/${this.el.dataset.group}/values?value=${id}`
            }
            if (button.dataset.confirm) {
              button.dataset.confirm = button.dataset.confirm.replaceAll("%{username}", author)
            }
            return [button]
          })

          this.el.replaceChildren(...buttons)
          this.filled = this.el.dataset.actions
        }
      }
    </script>
    """
  end

  attr :value, :map, required: true
  attr :dom_id, :string, required: true
  attr :current_profile, :map, default: nil
  attr :editing_value_id, :integer, default: nil
  attr :can_react, :boolean, default: false
  attr :can_reply, :boolean, default: false
  attr :can_thread, :boolean, default: false, doc: "may open a new thread on the value"
  attr :can_join_thread, :boolean, default: false, doc: "may open the value's existing thread"
  attr :can_delete_any, :boolean, default: false, doc: "may delete other members' values"
  attr :can_block, :boolean, default: false, doc: "may block the value's author in the group"

  attr :can_report, :boolean,
    default: false,
    doc: "may report others' values to the group's admins (`ValueReports`)"

  attr :can_block_profile, :boolean,
    default: false,
    doc: "in a direct conversation, may block the other person (`ProfileBlocks`)"

  attr :can_tag, :boolean, default: false, doc: "may open the value's tags (members)"
  attr :outsider, :boolean, default: false, doc: "the viewer is not a member of the group"

  attr :unread_divider, :integer,
    default: nil,
    doc: "the count of unread values from this one on, when the divider stands above it"

  # The actions a value takes, in the order its box shows them. Everyone who
  # sees the value may take its link, but not while editing it; an event's or
  # a poll's card is changed where it lives.
  defp value_actions(assigns) do
    [
      {"reply", assigns.can_reply and not assigns.editing?},
      {"thread", assigns.can_thread and is_nil(assigns.thread)},
      {"react", assigns.can_react},
      {"tags", assigns.can_tag},
      {"link", not assigns.editing?},
      {"edit",
       assigns.mine? and not assigns.editing? and is_nil(assigns.event) and not assigns.poll?},
      {"block", assigns.can_block?},
      {"report", assigns.can_report?},
      {"block-profile", assigns.can_block_profile?},
      {"delete", assigns.can_delete?}
    ]
    |> Enum.filter(&elem(&1, 1))
    |> Enum.map(&elem(&1, 0))
  end

  def value_message(assigns) do
    assigns = hide_members_events(assigns)
    mine? = value_from_current_profile?(assigns.current_profile, assigns.value)
    editing? = assigns.editing_value_id == assigns.value.id

    assigns =
      assigns
      |> assign(:mine?, mine?)
      |> assign(:editing?, editing?)
      |> assign(:can_delete?, (mine? or assigns.can_delete_any) and not editing?)
      |> assign(
        :can_block?,
        assigns.can_block and not mine? and not app_process_here?(assigns.value)
      )
      |> assign(:can_report?, assigns.can_report and not mine? and not editing?)
      |> assign(
        :can_block_profile?,
        assigns.can_block_profile and not mine? and
          match?(%Profile{kind: :person}, assigns.value.creator)
      )
      |> assign(:mentions_me?, mentions_profile?(assigns.value, assigns.current_profile))
      |> assign(:expandable?, value_expandable?(assigns.value))
      |> assign(:avatar_url, profile_picture_url(assigns.value.creator))
      |> assign(:process?, Profile.process?(assigns.value.creator))
      # Someone else's message opens its author's card.
      |> assign(:card?, not mine? and match?(%Profile{kind: :person}, assigns.value.creator))
      |> assign(:process_app_path, process_app_path(assigns.value))
      |> assign(:reactions, assigns.value.reaction_summary)
      |> assign(:reply_parent, reply_parent(assigns.value))
      |> assign(:thread, value_thread(assigns.value))
      |> assign(:has_text?, String.trim(assigns.value.content || "") != "")
      |> assign(:link_message, assigns.value.link_message)
      |> assign(:link_preview, value_link_preview(assigns.value))
      |> assign(:event, value_event(assigns.value))
      |> assign(:poll?, match?(%Value{poll: %Poll{}}, assigns.value))
      |> assign_value_attachments(assigns.value)

    assigns = assign(assigns, :value_actions, value_actions(assigns))

    # A short text keeps the time on its last line; anything else ends with it.
    assigns =
      assign(
        assigns,
        :time_beside_text?,
        assigns.has_text? and is_nil(assigns.event) and not assigns.poll? and
          not assigns.expandable? and is_nil(assigns.link_preview) and
          is_nil(assigns.link_message) and
          assigns.media == [] and assigns.audios == [] and assigns.files == []
      )

    ~H"""
    <%!-- `.ValuesFeed` marks a value that goes on from the one before it
         (`data-continued`) and the first value of a day (`data-day-label`).
         The first unread value carries the divider above it (`data-unread-start`),
         below the day's date when both are there. --%>
    <div
      id={@dom_id}
      data-value-id={@value.id}
      data-creator-id={@value.creator_id}
      data-author={Profile.display_name(@value.creator)}
      data-at={datetime_to_iso8601(@value.inserted_at)}
      data-mentions-me={@mentions_me? && "true"}
      data-unread-start={@unread_divider && "true"}
      phx-mounted={JS.ignore_attributes(["data-continued", "data-day-label"])}
      class={[
        "chat group/value relative mt-2.5 py-0 hover:z-10 focus-within:z-10 data-continued:mt-0.5 data-day-label:mt-10 data-unread-start:mt-10 data-unread-start:data-day-label:mt-18",
        if(@mine?,
          do: "chat-end grid-cols-[minmax(0,1fr)_auto]",
          else: "chat-start grid-cols-[auto_minmax(0,1fr)]"
        )
      ]}
    >
      <div
        :if={@unread_divider}
        id="group-values-unread-divider"
        class="pointer-events-none absolute inset-x-0 -top-7 flex h-5 scroll-mt-12 items-center gap-3 text-xs font-semibold text-primary"
      >
        <span class="h-px flex-1 bg-primary/35" aria-hidden="true"></span>
        <span class="shrink-0">
          {if @unread_divider >= PotokIde.Social.unread_cap(),
            do: gettext("99+ new messages"),
            else: ngettext("1 new message", "%{count} new messages", @unread_divider)}
        </span>
        <span class="h-px flex-1 bg-primary/35" aria-hidden="true"></span>
      </div>
      <.inspect_tree
        :if={false}
        id={"value-message-assigns-#{@value.id}"}
        data={@value}
        label={"value#{@value.id}"}
        class="mb-3 w-full"
      />
      <div :if={!@mine?} class="chat-image avatar group-data-continued/value:invisible">
        <%!-- It cuts the picture to a circle itself: daisyUI's `.avatar` does
             that for a `div` only, and this is a button as a rule. Two
             elements, not a `dynamic_tag`: that one sends all its attributes
             again for every message when a page joins (load_test, 2026-11-28). --%>
        <button
          :if={@card?}
          id={"value-author-avatar-#{@value.id}"}
          type="button"
          phx-click="open_profile_card"
          phx-value-id={@value.creator_id}
          aria-label={Profile.display_name(@value.creator)}
          class={[
            "relative flex size-8 items-center justify-center overflow-hidden rounded-full border border-base-300 text-xs font-semibold uppercase text-base-content/75 shadow-sm sm:size-10",
            "cursor-pointer transition hover:ring-2 hover:ring-primary/30 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40",
            !@avatar_url && "bg-base-300"
          ]}
        >
          <.value_author_face value={@value} avatar_url={@avatar_url} process?={@process?} />
        </button>
        <div
          :if={!@card?}
          class={[
            "relative flex size-8 items-center justify-center overflow-hidden rounded-full border border-base-300 text-xs font-semibold uppercase text-base-content/75 shadow-sm sm:size-10",
            !@avatar_url && "bg-base-300"
          ]}
        >
          <.value_author_face value={@value} avatar_url={@avatar_url} process?={@process?} />
        </div>
        <span
          id={"value-creator-presence-#{@value.id}"}
          class={[
            "presence-dot absolute right-0 bottom-0 size-3 rounded-full border-2 border-base-100 bg-emerald-500",
            "presence-p#{@value.creator_id}"
          ]}
          title={gettext("Online")}
        />
        <.avatar_mark
          :if={@value.creator.sharing == :shared}
          icon="hero-users-micro"
          title={gettext("Shared profile")}
          class="bottom-0 left-0 -mb-1 -ml-1"
        />
      </div>

      <div
        :if={!@mine? or @mentions_me?}
        class="chat-header mb-0.5 flex max-w-full items-center gap-2 text-xs text-base-content/65 group-data-continued/value:hidden"
      >
        <span :if={!@mine?} class="min-w-0 truncate font-semibold text-base-content">
          <.link
            :if={@process_app_path}
            id={"value-process-app-#{@value.id}"}
            navigate={@process_app_path}
            class="underline-offset-2 transition-colors hover:text-primary hover:underline"
          >
            {Profile.display_name(@value.creator)}
          </.link>
          <button
            :if={!@process_app_path and @card?}
            id={"value-author-#{@value.id}"}
            type="button"
            phx-click="open_profile_card"
            phx-value-id={@value.creator_id}
            class="cursor-pointer font-semibold underline-offset-2 transition-colors hover:text-primary hover:underline"
          >
            {Profile.display_name(@value.creator)}
          </button>
          <span :if={!@process_app_path and !@card?}>{Profile.display_name(@value.creator)}</span>
        </span>
        <.process_badge :if={!@mine? and @process?} id={"value-process-#{@value.id}"} />
        <span
          :if={!@mine? and @value.process_trigger}
          id={"value-process-trigger-#{@value.id}"}
          class="min-w-0 truncate"
        >
          {gettext("started by %{username}",
            username: Profile.display_name(@value.process_trigger)
          )}
        </span>
        <span
          :if={@mentions_me?}
          id={"value-mentions-me-#{@value.id}"}
          class="inline-flex shrink-0 items-center gap-0.5 rounded-full bg-amber-500/15 px-1.5 py-0.5 text-[10px] font-semibold uppercase tracking-wide text-amber-800 dark:text-amber-200"
        >
          <.icon name="hero-at-symbol" class="size-3" />
          {gettext("Mentioned you")}
        </span>
      </div>

      <%!-- `data-highlighted` is set by the `.ValuesFeed` hook after jumping here from a reply quote or a link. --%>
      <div
        data-value-press
        class={[
          "chat-bubble min-h-0 max-w-full rounded-2xl px-3 py-1.5 shadow-sm ring-warning/60 transition-shadow duration-500 sm:max-w-[42rem]",
          "group-data-continued/value:rounded-2xl group-data-continued/value:before:hidden",
          "group-data-highlighted/value:ring-4",
          @mentions_me? && "ring-2 ring-amber-400/70",
          @mine? && "chat-bubble-primary",
          !@mine? && "border border-base-300 bg-base-100 text-base-content"
        ]}
      >
        <%!-- The value's actions: under the mouse or the keyboard's focus. Touch
             screens never show them, and a long press lists them in the
             `ValueSheet`, which clicks these same buttons. The `.ValueActions`
             hook copies them in from `value_actions_template/1`; the value
             sends only their names. On others' messages the box stands clear
             of the author's name above the bubble, which opens their card. --%>
        <div
          :if={@value_actions != []}
          id={"value-actions-#{@value.id}"}
          phx-update="ignore"
          phx-hook=".ValueActions"
          data-actions={Enum.join(@value_actions, " ")}
          data-group={@value.group_id}
          data-poll={@poll? && "true"}
          class="pointer-events-none absolute -top-4 z-10 flex w-max items-center gap-0.5 rounded-full border border-base-300 bg-base-100 p-0.5 text-base-content opacity-0 shadow-md transition-opacity duration-100 group-hover/value:pointer-events-auto group-hover/value:opacity-100 focus-within:pointer-events-auto focus-within:opacity-100 left-[max(8.5rem,calc(100%-12.5rem))] group-[.chat-end]/value:right-1 group-[.chat-end]/value:left-auto"
        >
        </div>

        <%!-- `.ValuesFeed` jumps to the replied-to value, or asks the server to load the chat around it. --%>
        <button
          :if={@reply_parent}
          id={"value-reply-quote-#{@value.id}"}
          type="button"
          phx-click={
            JS.dispatch("potok:show-value",
              to: "#group-values-feed",
              detail: %{id: @reply_parent.id}
            )
          }
          title={gettext("Show original message")}
          class={[
            "mb-2 block w-full min-w-0 rounded-xl border-l-4 px-3 py-1.5 text-left text-sm transition-colors",
            @mine? &&
              "border-primary-content/50 bg-primary-content/10 hover:bg-primary-content/15",
            !@mine? && "border-primary/60 bg-base-200 hover:bg-base-300"
          ]}
        >
          <span class={[
            "block text-xs font-semibold",
            if(@mine?, do: "text-primary-content", else: "text-primary")
          ]}>
            {Profile.display_name(@reply_parent.creator)}
          </span>
          <span class={[
            "line-clamp-2 wrap-break-word",
            if(@mine?, do: "text-primary-content/90", else: "text-base-content/70")
          ]}>
            {Value.excerpt(@reply_parent, 160)}
          </span>
        </button>
        <p
          :if={@event_hidden?}
          id={"value-event-hidden-#{@value.id}"}
          class="flex items-center gap-2 text-sm text-base-content/65"
        >
          <.icon name="hero-lock-closed" class="size-4 shrink-0" />
          {gettext("Event for members only")}
        </p>
        <EventCard.card :if={@event} value_id={@value.id} event={@event} mine={@mine?} />
        <PollCard.card
          :if={@poll?}
          id={"value-poll-card-#{@value.id}"}
          view={@value.poll_view}
          mine={@mine?}
          details_path={@value.poll_view && PollCard.details_path(@value.poll_view)}
        />
        <%!-- Expansion is a client-side attribute toggle: no round trip and no re-render of the stream item. --%>
        <div
          :if={@has_text? and is_nil(@event) and !@poll?}
          class={["relative", @time_beside_text? && "flex flex-wrap items-end justify-end gap-x-2"]}
        >
          <div class={[
            "min-w-0",
            @expandable? &&
              "max-h-[7.5rem] overflow-hidden group-data-expanded/value:max-h-none group-data-expanded/value:overflow-visible"
          ]}>
            <.formatted_content
              content={@value.content}
              content_format={@value.content_format}
              mentions={@value.mentions}
            />
          </div>

          <.value_time :if={@time_beside_text?} value={@value} />

          <div
            :if={@expandable?}
            class={[
              "pointer-events-none absolute inset-x-0 bottom-0 h-12 bg-linear-to-t group-data-expanded/value:hidden",
              @mine? && "from-primary to-transparent",
              !@mine? && "from-base-100 to-transparent"
            ]}
          >
          </div>

          <button
            :if={@expandable?}
            id={"value-toggle-#{@value.id}"}
            type="button"
            phx-click={JS.toggle_attribute({"data-expanded", "true"}, to: "##{@dom_id}")}
            class={[
              "mt-3 text-sm font-semibold transition-opacity hover:opacity-80",
              @mine? && "text-primary-content",
              !@mine? && "text-primary"
            ]}
          >
            <span class="group-data-expanded/value:hidden">{gettext("See more")}</span>
            <span class="hidden group-data-expanded/value:inline">{gettext("See less")}</span>
          </button>
        </div>

        <.message_link_card
          :if={@link_message}
          item_id={@value.id}
          message={@link_message}
          here={@link_message.group_id == @value.group_id}
          mine={@mine?}
          can_dismiss={@mine? and !@editing?}
          class={(@has_text? or @reply_parent) && "mt-2.5"}
        />

        <.link_preview_card
          :if={@link_preview}
          item_id={@value.id}
          preview={@link_preview}
          mine={@mine?}
          can_dismiss={@mine? and !@editing?}
          class={(@has_text? or @reply_parent) && "mt-2.5"}
        />

        <div
          :if={@media != [] or @audios != [] or @files != []}
          id={"value-attachments-#{@value.id}"}
          class={[
            "flex flex-col gap-2",
            ((@has_text? or @link_preview) || @link_message) && "mt-2.5"
          ]}
        >
          <div :if={@media != []} class="flex flex-wrap gap-2">
            <a
              :for={item <- @media}
              id={"value-attachment-#{item.id}"}
              href={~p"/files/#{item.id}"}
              target="_blank"
              rel="noopener"
              title={item.filename}
              {MediaViewer.media_data(item, "value-#{@value.id}")}
              class={[
                "group/image relative block overflow-hidden rounded-2xl border transition duration-150 ease-out hover:-translate-y-px hover:shadow-md",
                if(@mine?, do: "border-primary-content/25", else: "border-base-300")
              ]}
            >
              <%= if ValueAttachment.media_kind(item) == :video do %>
                <%!-- The first frame stands in for a thumbnail; the viewer plays the video. --%>
                <video
                  src={"#{~p"/files/#{item.id}"}#t=0.1"}
                  preload="metadata"
                  muted
                  playsinline
                  disablepictureinpicture
                  tabindex="-1"
                  class="pointer-events-none block h-48 w-auto min-w-36 max-w-full bg-base-300 object-cover transition-transform duration-300 ease-out group-hover/image:scale-[1.02] sm:max-w-80"
                >
                </video>
                <span class="absolute inset-0 flex items-center justify-center bg-black/10 transition-colors duration-150 group-hover/image:bg-black/20">
                  <span class="inline-flex size-12 items-center justify-center rounded-full bg-black/55 text-white shadow-lg backdrop-blur transition-transform duration-200 ease-out group-hover/image:scale-110">
                    <.icon name="hero-play-solid" class="size-6 translate-x-0.5" />
                  </span>
                </span>
              <% else %>
                <img
                  src={~p"/files/#{item.id}"}
                  alt={item.filename}
                  loading="lazy"
                  decoding="async"
                  class="block h-48 w-auto min-w-24 max-w-full bg-base-200 object-cover transition-transform duration-300 ease-out group-hover/image:scale-[1.02] sm:max-w-80"
                />
              <% end %>
            </a>
          </div>
          <.audio_player
            :for={audio <- @audios}
            id={"value-audio-#{audio.id}"}
            file={audio}
            mine={@mine?}
          />
          <a
            :for={file <- @files}
            id={"value-attachment-#{file.id}"}
            href={~p"/files/#{file.id}"}
            download={file.filename}
            title={file.filename}
            class={[
              "group/file flex min-w-0 items-center gap-3 rounded-2xl border py-2 pr-3 pl-2 transition duration-150 ease-out hover:-translate-y-px sm:min-w-64",
              if(@mine?,
                do:
                  "border-primary-content/25 bg-primary-content/10 text-primary-content hover:bg-primary-content/15",
                else: "border-base-300 bg-base-200/60 text-base-content hover:bg-base-200"
              )
            ]}
          >
            <span class={[
              "inline-flex size-9 shrink-0 items-center justify-center rounded-xl",
              if(@mine?, do: "bg-primary-content/15", else: "bg-base-100 text-base-content/65")
            ]}>
              <.icon name={file_icon(file.content_type)} class="size-5" />
            </span>
            <span class="min-w-0 flex-1">
              <span class="block truncate text-sm font-medium">{file.filename}</span>
              <span class={[
                "block text-xs tabular-nums",
                if(@mine?, do: "text-primary-content/90", else: "text-base-content/65")
              ]}>
                {format_bytes(file.byte_size)}
              </span>
            </span>
            <.icon
              name="hero-arrow-down-tray"
              class="size-4 shrink-0 opacity-60 transition-opacity group-hover/file:opacity-100"
            />
          </a>
        </div>

        <.value_time :if={!@time_beside_text?} value={@value} class="mt-0.5 block text-end" />
      </div>

      <div
        :if={@reactions != [] or @value.tags != [] or @thread}
        id={"value-footer-#{@value.id}"}
        class={[
          "chat-footer mt-1.5 flex max-w-full flex-wrap items-center gap-1 sm:max-w-[42rem]",
          @mine? && "flex-row-reverse"
        ]}
      >
        <%!-- An event rather than a link, as the thread may not exist yet; its page takes the viewer in. --%>
        <button
          :if={@thread}
          id={"value-thread-link-#{@value.id}"}
          type="button"
          phx-click="open_value_thread"
          phx-value-id={@value.id}
          disabled={!@can_join_thread}
          title={@thread.name}
          class="inline-flex h-8 items-center gap-1.5 rounded-full border border-primary/30 bg-primary/10 px-2.5 text-xs font-semibold text-primary shadow-xs sm:h-7 transition duration-150 ease-out enabled:hover:-translate-y-px enabled:hover:bg-primary/15 enabled:active:scale-95 disabled:cursor-default phx-click-loading:animate-pulse"
        >
          <.icon name="hero-chat-bubble-left-right" class="size-4" />
          {gettext("Thread")}
          <%!-- Shown and filled by `thread_unread_css/1`. --%>
          <span
            id={"value-thread-unread-#{@thread.id}"}
            class="hidden min-w-5 items-center justify-center rounded-full bg-red-600 px-1.5 py-0.5 text-[11px] leading-none tabular-nums text-white shadow-sm"
          >
          </span>
          <.icon name="hero-chevron-right" class="size-3" />
        </button>
        <.reaction_pills
          :if={@reactions != []}
          id={"value-reactions-#{@value.id}"}
          pill_id_prefix={"value-reaction-#{@value.id}"}
          reactions={@reactions}
          can_react={@can_react}
          click="toggle_reaction"
          value_id={@value.id}
          class={@mine? && "justify-end"}
        />
        <TagComponents.tag_chips
          id={"value-tag-list-#{@value.id}"}
          tags={@value.tags}
          class={@mine? && "justify-end"}
        />
      </div>
    </div>
    """
  end

  attr :value, :map, required: true
  attr :avatar_url, :string, default: nil
  attr :process?, :boolean, default: false

  # What the author's circle beside a message shows: the picture, a process's
  # cog or the initials.
  defp value_author_face(assigns) do
    ~H"""
    <img :if={@avatar_url} src={@avatar_url} alt={@value.creator.username} class="object-cover" />
    <.icon :if={!@avatar_url and @process?} name="hero-cog-6-tooth" class="size-4 sm:size-5" />
    <span :if={!@avatar_url and !@process?}>
      {profile_initials(initials_name(@value.creator))}
    </span>
    """
  end

  attr :value, :map, required: true
  attr :class, :any, default: nil

  # An edit moves `updated_at`, and nothing else written to a message does:
  # a link preview, a poll or a reaction is written past it.
  defp value_time(assigns) do
    assigns = assign(assigns, :edited?, edited?(assigns.value))

    ~H"""
    <span class={["text-[11px] leading-4 tabular-nums opacity-80", @class]}>
      <.local_time
        :if={@edited?}
        id={"value-edited-#{@value.id}"}
        datetime={@value.updated_at}
        format="label"
        label={gettext("edited")}
        class="mr-1 italic"
      />
      <.local_time id={"value-inserted-at-#{@value.id}"} datetime={@value.inserted_at} format="time" />
    </span>
    """
  end

  defp edited?(%{inserted_at: %DateTime{} = inserted, updated_at: %DateTime{} = updated}),
    do: DateTime.after?(updated, inserted)

  defp edited?(%{
         inserted_at: %NaiveDateTime{} = inserted,
         updated_at: %NaiveDateTime{} = updated
       }),
       do: NaiveDateTime.after?(updated, inserted)

  defp edited?(_value), do: false

  # A preview fetched by `Social` once the value was posted (`PotokIde.LinkPreviews`).
  # A form's card for its members only shows where the page found the viewer
  # is one (`Value.link_preview_visible`); the others see the guest's card.
  # A message the viewer may read shows instead (`Value.link_message`).
  defp value_link_preview(%Value{link_message: %{}}), do: nil

  defp value_link_preview(%Value{link_preview: preview, link_preview_visible: member?}),
    do: LinkPreviews.visible(preview, member?)

  defp value_link_preview(_value), do: nil

  defp mentions_profile?(%Value{mentioned_profile_ids: [_ | _] = ids}, %{id: profile_id}),
    do: profile_id in ids

  defp mentions_profile?(_value, _profile), do: false

  # Association matches stay defensive: a value that was not loaded with
  # `Social` display preloads renders without its quote or thread link.
  # Images and videos show as tiles that open the viewer, audio as a player,
  # every other file as a download row.
  defp assign_value_attachments(assigns, %Value{attachments: attachments})
       when is_list(attachments) do
    sections = Enum.group_by(attachments, &attachment_section/1)

    assigns
    |> assign(:media, Map.get(sections, :media, []))
    |> assign(:audios, Map.get(sections, :audio, []))
    |> assign(:files, Map.get(sections, :file, []))
  end

  defp assign_value_attachments(assigns, _value),
    do: assigns |> assign(:media, []) |> assign(:audios, []) |> assign(:files, [])

  defp attachment_section(attachment) do
    case ValueAttachment.media_kind(attachment) do
      kind when kind in [:image, :video] -> :media
      :audio -> :audio
      nil -> :file
    end
  end

  attr :item_id, :integer, required: true, doc: "the id of the value or notice, in the DOM ids"
  attr :id_prefix, :string, default: "value-link-preview"
  attr :preview, :map, required: true
  attr :mine, :boolean, default: false
  attr :can_dismiss, :boolean, default: false
  attr :dismiss_event, :string, default: "dismiss_link_preview"
  attr :class, :any, default: nil

  @doc """
  The card of a link's page (`PotokIde.LinkPreviews`), under a chat value or
  a notice. Its × sends `dismiss_event` with the item's id.

  The image comes straight from the linked site, without a referrer.
  `.LinkPreviewImage` hides one that fails to load, fits a banner to the
  image's own proportions and turns a small or squarish image (a logo) into
  a thumbnail beside the text; re-renders keep what it set.

  A form's card (`PotokIdeWeb.FormLinks`) is a row instead: the group's
  picture, the kind's mark and name, then the form's title and subtitle.
  """
  def link_preview_card(assigns) do
    assigns = assign(assigns, :kind_mark, link_kind_mark(assigns.preview))

    ~H"""
    <div
      id={"#{@id_prefix}-#{@item_id}"}
      data-kind={@preview["kind"]}
      class={["group/preview relative w-80 max-w-full sm:w-96", @class]}
    >
      <a
        id={"#{@id_prefix}-link-#{@item_id}"}
        href={@preview["url"]}
        target={!LinkPreviews.own_url?(@preview["url"]) && "_blank"}
        rel="noopener noreferrer nofollow"
        class={[
          "block overflow-hidden rounded-2xl border border-l-4 transition duration-150 ease-out hover:-translate-y-px hover:shadow-md",
          if(@mine,
            do:
              "border-primary-content/25 border-l-primary-content/60 bg-primary-content/10 text-primary-content hover:bg-primary-content/15",
            else:
              "border-base-300 border-l-primary bg-base-200/60 text-base-content hover:bg-base-200"
          )
        ]}
      >
        <div
          :if={@kind_mark}
          class={["flex items-center gap-3 px-3 py-2.5", @can_dismiss && "pr-10"]}
        >
          <img
            :if={@preview["image_url"]}
            id={"#{@id_prefix}-image-#{@item_id}"}
            src={@preview["image_url"]}
            alt=""
            loading="lazy"
            decoding="async"
            class={[
              "size-12 shrink-0 rounded-full border object-cover shadow-sm",
              if(@mine, do: "border-primary-content/25", else: "border-base-300")
            ]}
          />
          <div class="min-w-0">
            <p class="flex items-center gap-1 text-[11px] font-semibold uppercase tracking-wide opacity-90">
              <.icon name={@kind_mark.icon} class="size-3.5 shrink-0" />
              <span class="truncate">{@kind_mark.title}</span>
            </p>
            <p
              :if={@preview["title"]}
              class="mt-0.5 line-clamp-2 text-sm font-semibold leading-snug"
            >
              {@preview["title"]}
            </p>
            <p
              :if={@preview["description"]}
              class="mt-0.5 line-clamp-2 text-sm leading-snug opacity-90"
            >
              {@preview["description"]}
            </p>
          </div>
        </div>
        <img
          :if={!@kind_mark && @preview["image_url"]}
          id={"#{@id_prefix}-image-#{@item_id}"}
          phx-hook=".LinkPreviewImage"
          phx-mounted={JS.ignore_attributes(["hidden", "data-shape", "style"])}
          src={@preview["image_url"]}
          alt=""
          loading="lazy"
          decoding="async"
          referrerpolicy="no-referrer"
          class="block aspect-[1.91/1] w-full bg-base-300/40 object-cover data-[shape=thumb]:float-left data-[shape=thumb]:m-2.5 data-[shape=thumb]:size-16 data-[shape=thumb]:rounded-xl sm:data-[shape=thumb]:size-20"
        />
        <div :if={!@kind_mark} class={["px-3 py-2.5", @can_dismiss && "pr-10"]}>
          <p
            :if={@preview["site_name"]}
            class="truncate text-[11px] font-semibold uppercase tracking-wide opacity-90"
          >
            {@preview["site_name"]}
          </p>
          <p :if={@preview["title"]} class="mt-0.5 line-clamp-2 text-sm font-semibold leading-snug">
            {@preview["title"]}
          </p>
          <p
            :if={@preview["description"]}
            class="mt-0.5 line-clamp-2 text-sm leading-snug opacity-90"
          >
            {@preview["description"]}
          </p>
        </div>
      </a>
      <%!-- Outside the link, so removing the preview does not open it. Revealed on hover where there is one. --%>
      <button
        :if={@can_dismiss}
        id={"#{@id_prefix}-dismiss-#{@item_id}"}
        type="button"
        phx-click={@dismiss_event}
        phx-value-id={@item_id}
        title={gettext("Remove preview")}
        aria-label={gettext("Remove preview")}
        class="absolute top-2 right-2 inline-flex size-7 items-center justify-center rounded-full bg-base-100/85 text-base-content/70 shadow-sm backdrop-blur transition duration-150 ease-out hover:bg-base-100 hover:text-base-content active:scale-95 focus-visible:opacity-100 pointer-fine:opacity-0 pointer-fine:group-hover/preview:opacity-100 phx-click-loading:pointer-events-none phx-click-loading:animate-pulse"
      >
        <.icon name="hero-x-mark" class="size-4" />
      </button>
    </div>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".LinkPreviewImage">
      // Open Graph asks for 1.91:1 banners. Wider and slightly narrower ones
      // keep their own proportions; a small or squarish image would be cut
      // or blown up, so it becomes a thumbnail.
      const ratio = img => img.naturalWidth / img.naturalHeight
      const isThumbnail = img => img.naturalWidth < 300 || ratio(img) < 1.3

      export default {
        mounted() {
          this.el.addEventListener("error", () => this.hide())
          this.el.addEventListener("load", () => this.measure())

          if (this.el.complete) {
            if (this.el.naturalWidth === 0) this.hide()
            else this.measure()
          }
        },

        hide() {
          this.el.hidden = true
        },

        measure() {
          if (isThumbnail(this.el)) this.el.dataset.shape = "thumb"
          else this.el.style.aspectRatio = String(Math.min(Math.max(ratio(this.el), 1.5), 2.6))
        },
      }
    </script>
    """
  end

  attr :item_id, :integer, required: true, doc: "the id of the value with the link"
  attr :message, :map, required: true, doc: "`PotokIdeWeb.MessageLinks.card/3`"
  attr :here, :boolean, default: false, doc: "the message is in the chat on the page"
  attr :mine, :boolean, default: false
  attr :can_dismiss, :boolean, default: false
  attr :class, :any, default: nil

  @doc """
  The card of a link to a chat message the viewer may read
  (`PotokIdeWeb.MessageLinks`): the group, the author and when, the text and
  the first picture, all as the message is now. A message of the chat on the
  page is shown in the feed, as a reply's quote does; any other opens its
  chat. Its × removes the preview, as on any card.
  """
  def message_link_card(assigns) do
    ~H"""
    <div
      id={"value-link-message-#{@item_id}"}
      data-value-id={@message.value_id}
      class={["group/preview relative w-80 max-w-full sm:w-96", @class]}
    >
      <%!-- `.ValuesFeed` jumps to a message of this chat, or asks the server to load the chat around it. --%>
      <button
        :if={@here}
        id={"value-link-message-link-#{@item_id}"}
        type="button"
        phx-click={
          JS.dispatch("potok:show-value", to: "#group-values-feed", detail: %{id: @message.value_id})
        }
        title={gettext("Show original message")}
        class={message_link_classes(@mine)}
      >
        <.message_link_body
          item_id={@item_id}
          message={@message}
          mine={@mine}
          can_dismiss={@can_dismiss}
        />
      </button>
      <.link
        :if={!@here}
        id={"value-link-message-link-#{@item_id}"}
        navigate={@message.path}
        class={message_link_classes(@mine)}
      >
        <.message_link_body
          item_id={@item_id}
          message={@message}
          mine={@mine}
          can_dismiss={@can_dismiss}
        />
      </.link>
      <%!-- Outside the link, so removing the preview does not open it. Revealed on hover where there is one. --%>
      <button
        :if={@can_dismiss}
        id={"value-link-message-dismiss-#{@item_id}"}
        type="button"
        phx-click="dismiss_link_preview"
        phx-value-id={@item_id}
        title={gettext("Remove preview")}
        aria-label={gettext("Remove preview")}
        class="absolute top-2 right-2 inline-flex size-7 items-center justify-center rounded-full bg-base-100/85 text-base-content/70 shadow-sm backdrop-blur transition duration-150 ease-out hover:bg-base-100 hover:text-base-content active:scale-95 focus-visible:opacity-100 pointer-fine:opacity-0 pointer-fine:group-hover/preview:opacity-100 phx-click-loading:pointer-events-none phx-click-loading:animate-pulse"
      >
        <.icon name="hero-x-mark" class="size-4" />
      </button>
    </div>
    """
  end

  attr :item_id, :integer, required: true
  attr :message, :map, required: true
  attr :mine, :boolean, required: true
  attr :can_dismiss, :boolean, required: true

  defp message_link_body(assigns) do
    ~H"""
    <span class={["flex items-start gap-3 px-3 py-2.5 text-left", @can_dismiss && "pr-10"]}>
      <span class="min-w-0 flex-1">
        <span class="flex items-center gap-1 text-[11px] font-semibold uppercase tracking-wide opacity-90">
          <.icon name="hero-chat-bubble-left-ellipsis" class="size-3.5 shrink-0" />
          <span class="truncate">{gettext("Message") <> " · " <> (@message.group_name || "")}</span>
        </span>
        <span class="mt-1.5 flex min-w-0 items-center gap-1.5 text-xs">
          <span class={[
            "flex size-5 shrink-0 items-center justify-center overflow-hidden rounded-full border text-[9px] font-semibold uppercase",
            if(@mine,
              do: "border-primary-content/25 bg-primary-content/15",
              else: "border-base-300 bg-base-300 text-base-content/75"
            )
          ]}>
            <img
              :if={@message.avatar_url}
              src={@message.avatar_url}
              alt=""
              loading="lazy"
              class="size-full object-cover"
            />
            <span :if={!@message.avatar_url}>
              {profile_initials(initials_name(@message.author))}
            </span>
          </span>
          <span class="truncate font-semibold">{Profile.display_name(@message.author)}</span>
          <.local_time
            id={"value-link-message-at-#{@item_id}"}
            datetime={@message.at}
            class="shrink-0 tabular-nums opacity-75"
          />
        </span>
        <span
          :if={@message.text}
          id={"value-link-message-text-#{@item_id}"}
          class="mt-1 line-clamp-4 text-sm leading-snug wrap-break-word"
        >
          {@message.text}
        </span>
      </span>
      <img
        :if={@message.picture_id}
        id={"value-link-message-image-#{@item_id}"}
        src={~p"/files/#{@message.picture_id}"}
        alt=""
        loading="lazy"
        decoding="async"
        class={[
          "size-16 shrink-0 self-center rounded-xl border object-cover shadow-sm sm:size-20",
          if(@mine, do: "border-primary-content/25", else: "border-base-300")
        ]}
      />
    </span>
    """
  end

  defp message_link_classes(mine) do
    [
      "block w-full overflow-hidden rounded-2xl border border-l-4 transition duration-150 ease-out hover:-translate-y-px hover:shadow-md",
      if(mine,
        do:
          "border-primary-content/25 border-l-primary-content/60 bg-primary-content/10 text-primary-content hover:bg-primary-content/15",
        else:
          "border-base-300 border-l-primary bg-base-200/60 text-base-content hover:bg-base-200"
      )
    ]
  end

  # The kind of a group a card names (`PotokIdeWeb.FormLinks`): only a form's
  # for now, and never read from anything a link could set.
  defp link_kind_mark(%{"kind" => "questionnaire"}), do: CreateMenu.mark(:questionnaire)
  defp link_kind_mark(_preview), do: nil

  attr :id, :string, required: true
  attr :file, ValueAttachment, required: true
  attr :mine, :boolean, default: false

  # Ignored by LiveView once mounted, so re-rendering the value (a reaction,
  # an edit) does not stop or rewind what is playing.
  defp audio_player(assigns) do
    ~H"""
    <div
      id={@id}
      phx-hook=".AudioPlayer"
      phx-update="ignore"
      class={[
        "flex min-w-0 items-center gap-3 rounded-2xl border py-2 pr-2 pl-2 sm:min-w-72",
        if(@mine,
          do: "border-primary-content/25 bg-primary-content/10 text-primary-content",
          else: "border-base-300 bg-base-200/60 text-base-content"
        )
      ]}
    >
      <audio src={~p"/files/#{@file.id}"} preload="none"></audio>
      <button
        type="button"
        data-audio-toggle
        aria-pressed="false"
        aria-label={gettext("Play")}
        data-label-play={gettext("Play")}
        data-label-pause={gettext("Pause")}
        class={[
          "group/toggle inline-flex size-9 shrink-0 items-center justify-center rounded-full shadow-sm transition duration-150 ease-out hover:scale-105 active:scale-95 disabled:opacity-50",
          if(@mine,
            do: "bg-primary-content text-primary",
            else: "bg-primary text-primary-content"
          )
        ]}
      >
        <.icon
          name="hero-play-solid"
          class="size-4 translate-x-px group-aria-pressed/toggle:hidden"
        />
        <.icon name="hero-pause-solid" class="hidden size-4 group-aria-pressed/toggle:block" />
      </button>
      <div class="min-w-0 flex-1">
        <div class="flex items-baseline gap-2">
          <span class="min-w-0 flex-1 truncate text-sm font-medium" title={@file.filename}>
            {@file.filename}
          </span>
          <span
            data-audio-time
            class={[
              "shrink-0 text-xs tabular-nums",
              if(@mine, do: "text-primary-content/90", else: "text-base-content/65")
            ]}
          >
            {format_bytes(@file.byte_size)}
          </span>
        </div>
        <input
          type="range"
          data-audio-seek
          min="0"
          max="1000"
          step="1"
          value="0"
          aria-label={gettext("Playback position")}
          class={[
            "audio-seek mt-1.5 block w-full",
            if(@mine, do: "text-primary-content", else: "text-primary")
          ]}
        />
      </div>
      <a
        href={MediaViewer.download_path(@file)}
        title={gettext("Download")}
        aria-label={gettext("Download")}
        class="inline-flex size-8 shrink-0 items-center justify-center rounded-full opacity-60 transition duration-150 ease-out hover:bg-current/10 hover:opacity-100"
      >
        <.icon name="hero-arrow-down-tray" class="size-4" />
      </a>
    </div>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".AudioPlayer">
      const formatTime = seconds => {
        const total = Math.max(Math.floor(seconds), 0)
        const hours = Math.floor(total / 3600)
        const minutes = Math.floor((total % 3600) / 60)
        const rest = String(total % 60).padStart(2, "0")

        return hours > 0
          ? `${hours}:${String(minutes).padStart(2, "0")}:${rest}`
          : `${minutes}:${rest}`
      }

      export default {
        mounted() {
          const audio = (this.audio = this.el.querySelector("audio"))
          const toggle = this.el.querySelector("[data-audio-toggle]")
          const seek = this.el.querySelector("[data-audio-seek]")
          const time = this.el.querySelector("[data-audio-time]")
          const size = time.textContent.trim()
          let seeking = false
          let pendingSeek = null

          const knownDuration = () => Number.isFinite(audio.duration) && audio.duration > 0

          const showTime = position => {
            time.textContent = knownDuration()
              ? `${formatTime(position)} / ${formatTime(audio.duration)}`
              : size
          }

          const fill = () => seek.style.setProperty("--progress", `${seek.value / 10}%`)

          const render = () => {
            if (seeking) return
            seek.value = knownDuration() ? Math.round((audio.currentTime / audio.duration) * 1000) : 0
            fill()
            showTime(audio.currentTime)
          }

          const renderPlaying = () => {
            const playing = !audio.paused
            toggle.setAttribute("aria-pressed", String(playing))
            toggle.setAttribute(
              "aria-label",
              playing ? toggle.dataset.labelPause : toggle.dataset.labelPlay
            )
          }

          toggle.addEventListener("click", () => {
            if (audio.paused) audio.play()?.catch(() => {})
            else audio.pause()
          })

          seek.addEventListener("input", () => {
            seeking = true
            fill()
            if (knownDuration()) showTime((seek.value / 1000) * audio.duration)
          })

          // Seeking before the first play loads the metadata first.
          seek.addEventListener("change", () => {
            seeking = false

            if (knownDuration()) {
              audio.currentTime = (seek.value / 1000) * audio.duration
            } else {
              pendingSeek = seek.value / 1000
              audio.preload = "metadata"
              audio.load()
            }
          })

          audio.addEventListener("loadedmetadata", () => {
            if (pendingSeek !== null && knownDuration()) {
              audio.currentTime = pendingSeek * audio.duration
              pendingSeek = null
            }

            render()
          })

          audio.addEventListener("timeupdate", render)
          audio.addEventListener("durationchange", render)
          audio.addEventListener("play", renderPlaying)
          audio.addEventListener("pause", renderPlaying)
          audio.addEventListener("ended", renderPlaying)
          audio.addEventListener("error", () => {
            toggle.disabled = true
            seek.disabled = true
            renderPlaying()
          })
        },

        destroyed() {
          this.audio?.pause()
        },
      }
    </script>
    """
  end

  @doc """
  A heroicon name for a file of the given content type: the icon of its kind
  (`ValueAttachment.kind/1`), which the Files tab also narrows by.
  """
  def file_icon(type), do: kind_icon(ValueAttachment.kind(type))

  @doc "The icon of a kind of file (`ValueAttachment.kind/1`)."
  def kind_icon(:image), do: "hero-photo"
  def kind_icon(:video), do: "hero-film"
  def kind_icon(:audio), do: "hero-musical-note"
  def kind_icon(:document), do: "hero-document-text"
  def kind_icon(:sheet), do: "hero-table-cells"
  def kind_icon(:archive), do: "hero-archive-box"
  def kind_icon(:other), do: "hero-document"

  @doc "A byte count in decimal units: `840 B`, `2.4 MB`, `100 MB`."
  def format_bytes(bytes) when is_integer(bytes) and bytes < 1000, do: "#{bytes} B"

  def format_bytes(bytes) when is_integer(bytes) do
    {size, unit} =
      Enum.find([{1.0e9, "GB"}, {1.0e6, "MB"}, {1.0e3, "kB"}], fn {size, _unit} ->
        bytes >= size
      end)

    value = bytes / size

    number =
      if value < 10,
        do: :erlang.float_to_binary(value, decimals: 1),
        else: Integer.to_string(round(value))

    "#{number} #{unit}"
  end

  def format_bytes(_bytes), do: ""

  defp reply_parent(%Value{parent: %Value{creator: %Profile{}} = parent}), do: parent
  defp reply_parent(_value), do: nil

  defp value_thread(%Value{thread: %Group{} = thread}), do: thread
  defp value_thread(_value), do: nil

  @doc """
  The pills of a reaction broadcast (`reactions`, whose `mine?` says nothing
  of a viewer) with the viewer's own marked: as they were on the page, but
  for the emoji whose `change` was the viewer's.
  """
  def keep_own_reactions(previous, reactions, %{actor_id: actor_id} = change, viewer) do
    own = for %{mine?: true, emoji: emoji} <- previous, into: MapSet.new(), do: emoji

    own =
      case viewer do
        %{id: ^actor_id} ->
          if change.added?,
            do: MapSet.put(own, change.emoji),
            else: MapSet.delete(own, change.emoji)

        _other ->
          own
      end

    Enum.map(reactions, &%{&1 | mine?: MapSet.member?(own, &1.emoji)})
  end

  # Labels for emoji-picker-element; the shape follows its `i18n/en.js`.
  defp emoji_picker_i18n do
    %{
      categoriesLabel: pgettext("emoji picker", "Categories"),
      emojiUnsupportedMessage:
        pgettext("emoji picker", "Your browser does not support color emoji."),
      favoritesLabel: pgettext("emoji picker", "Favorites"),
      loadingMessage: pgettext("emoji picker", "Loading…"),
      networkErrorMessage: pgettext("emoji picker", "Could not load emoji."),
      regionLabel: pgettext("emoji picker", "Emoji picker"),
      searchDescription:
        pgettext(
          "emoji picker",
          "When search results are available, press up or down to select and enter to choose."
        ),
      searchLabel: pgettext("emoji picker", "Search"),
      searchResultsLabel: pgettext("emoji picker", "Search results"),
      skinToneDescription:
        pgettext("emoji picker", "When expanded, press up or down to select and enter to choose."),
      # `{skinTone}` is filled in by the picker, not by Gettext.
      skinToneLabel: pgettext("emoji picker", "Choose a skin tone (currently {skinTone})"),
      skinTonesLabel: pgettext("emoji picker", "Skin tones"),
      skinTones: [
        pgettext("emoji skin tone", "Default"),
        pgettext("emoji skin tone", "Light"),
        pgettext("emoji skin tone", "Medium-Light"),
        pgettext("emoji skin tone", "Medium"),
        pgettext("emoji skin tone", "Medium-Dark"),
        pgettext("emoji skin tone", "Dark")
      ],
      categories: %{
        "custom" => pgettext("emoji category", "Custom"),
        "smileys-emotion" => pgettext("emoji category", "Smileys and emoticons"),
        "people-body" => pgettext("emoji category", "People and body"),
        "animals-nature" => pgettext("emoji category", "Animals and nature"),
        "food-drink" => pgettext("emoji category", "Food and drink"),
        "travel-places" => pgettext("emoji category", "Travel and places"),
        "activities" => pgettext("emoji category", "Activities"),
        "objects" => pgettext("emoji category", "Objects"),
        "symbols" => pgettext("emoji category", "Symbols"),
        "flags" => pgettext("emoji category", "Flags")
      }
    }
  end

  # App groups get the richer html5 allow-list for chat values; their scripts
  # only ever run inside the sandboxed `app_frame/1`.
  # Mentions are wrapped after sanitizing, which would drop their attributes.
  # The event the value announced, when it was loaded with it.
  defp value_event(%Value{event: %PotokIde.Events.Event{} = event}), do: event
  defp value_event(_value), do: nil

  @doc """
  Whether `value` announces an event only members see, and the viewer is outside
  the group. Its text holds the event's title, time and place.
  """
  def event_hidden?(%Value{event: %PotokIde.Events.Event{is_public: false}}, true = _outsider?),
    do: true

  def event_hidden?(%Value{}, _outsider?), do: false

  defp hide_members_events(%{outsider: false} = assigns),
    do: assign(assigns, :event_hidden?, false)

  defp hide_members_events(%{value: value, can_reply: can_reply} = assigns) do
    hidden? = event_hidden?(value, true)
    value = if hidden?, do: %{value | content: "", event: nil, link_preview: nil}, else: value

    assigns
    |> assign(:value, hide_quoted_event(value))
    |> assign(:event_hidden?, hidden?)
    |> assign(:can_reply, can_reply and not hidden?)
  end

  defp hide_quoted_event(%Value{parent: %Value{} = parent} = value) do
    if event_hidden?(parent, true),
      do: %{value | parent: %{parent | content: gettext("Event for members only"), event: nil}},
      else: value
  end

  defp hide_quoted_event(%Value{} = value), do: value

  # One sanitizer for every group, one with an app too: this HTML stands on
  # Potok's own page. An app's code never comes here, only into `app_frame/1`.
  defp render_formatted_content(%{content: content, content_format: :html} = params) do
    content
    |> sanitize_html()
    |> UTF8.replace_invalid()
    |> Mentions.highlight(params.mentions)
    |> raw()
  end

  defp render_formatted_content(%{content: content, content_format: :markdown} = params) do
    content
    |> markdown_to_html()
    |> sanitize_html()
    |> UTF8.replace_invalid()
    |> Mentions.highlight(params.mentions)
    |> raw()
  end

  defp render_formatted_content(%{content: content}) when is_binary(content),
    do: UTF8.replace_invalid(content)

  defp sanitize_html(content) when is_binary(content) do
    content
    |> UTF8.replace_invalid()
    |> HtmlSanitizeEx.Scrubber.scrub(PotokIdeWeb.RichContentScrubber)
    |> UTF8.replace_invalid()
  end

  # Compact output: no indentation between tags to show up as stray spaces.
  defp markdown_to_html(content) when is_binary(content) do
    content
    |> UTF8.replace_invalid()
    |> String.trim()
    |> Earmark.as_html!(breaks: true, compact_output: true)
  end

  defp datetime_to_iso8601(datetime) do
    datetime
    |> datetime_to_utc_datetime()
    |> DateTime.to_iso8601()
  end

  defp datetime_to_utc_datetime(%DateTime{} = datetime),
    do: DateTime.shift_zone!(datetime, "Etc/UTC")

  defp datetime_to_utc_datetime(%NaiveDateTime{} = datetime) do
    DateTime.from_naive!(datetime, "Etc/UTC")
  end

  defp value_expandable?(%{content: content}) when is_binary(content) do
    (String.contains?(content, "\n") and length(String.split(content, ~r/\R/, trim: false)) > 5) or
      String.length(content) > 320
  end

  defp value_expandable?(_), do: false

  defp profile_picture_url(profile), do: Avatars.profile_avatar_url(profile)

  defp group_identity_picture_url(%{is_direct: true} = group, current_profile) do
    case direct_group_other_member(group, current_profile) do
      nil -> group_picture_url(group)
      profile -> profile_picture_url(profile) || group_picture_url(group)
    end
  end

  defp group_identity_picture_url(group, _current_profile), do: group_picture_url(group)

  @doc """
  The name a group goes by for the profile: a direct conversation is named
  after the other side.
  """
  def group_identity_name(%{is_direct: true} = group, current_profile) do
    case direct_group_other_member(group, current_profile) do
      %Profile{kind: :deleted} = profile -> Profile.display_name(profile)
      %{username: username} when is_binary(username) and username != "" -> username
      _ -> group.name
    end
  end

  def group_identity_name(group, _current_profile), do: group.name

  defp highlighted_text_segments(text, query)

  defp highlighted_text_segments(text, _query) when not is_binary(text),
    do: [%{text: to_string(text), match?: false}]

  defp highlighted_text_segments(text, query) when is_binary(text) and not is_binary(query),
    do: [%{text: text, match?: false}]

  # Matched as the searches match (`NameSearch`, `Social.search_group_values/3`):
  # "cacak" lights up "Čačak" and "Чачак".
  defp highlighted_text_segments(text, query), do: PotokIde.TextFold.segments(text, query)

  # Form preview: the field value is the raw URL/data URL the user entered.
  defp group_picture_url(url) when is_binary(url) do
    case String.trim(url) do
      "" -> nil
      trimmed_url -> trimmed_url
    end
  end

  defp group_picture_url(%{id: _} = group), do: Avatars.group_avatar_url(group)
  defp group_picture_url(_), do: nil

  defp direct_group_other_member(%{members: members}, %{id: current_profile_id}) do
    if Ecto.assoc_loaded?(members) do
      Enum.find(members, &(&1.id != current_profile_id))
    else
      nil
    end
  end

  defp direct_group_other_member(_group, _current_profile), do: nil

  defp profile_initials(username) when is_binary(username) do
    username
    |> String.split(~r/[\s_-]+/, trim: true)
    |> Enum.take(2)
    |> Enum.map_join(fn part ->
      part
      |> String.first()
      |> to_string()
    end)
    |> case do
      "" -> "?"
      initials -> String.upcase(initials)
    end
  end

  defp profile_initials(_), do: "?"

  # A deleted person keeps no initials of theirs (`PotokIde.Accounts.Deletion`).
  defp initials_name(%Profile{kind: :deleted}), do: nil
  defp initials_name(%{username: username}), do: username

  defp group_initials(name) when is_binary(name) do
    name
    |> String.split(~r/[\s_-]+/, trim: true)
    |> Enum.take(2)
    |> Enum.map_join(fn part ->
      part
      |> String.first()
      |> to_string()
    end)
    |> case do
      "" -> "?"
      initials -> String.upcase(initials)
    end
  end

  defp group_initials(_), do: "?"

  attr :label, :any, required: true
  attr :value, :any, required: true

  defp inspect_tree_node(assigns) do
    case classify_tree_value(assigns.value) do
      {:leaf, rendered_value} ->
        assigns = assign(assigns, :rendered_value, rendered_value)

        ~H"""
        <div class="flex items-start gap-2 leading-5">
          <span class="font-semibold text-primary/80">{format_tree_label(@label)}</span>
          <span class="break-all text-base-content/70">{@rendered_value}</span>
        </div>
        """

      {:container, kind, entries} ->
        assigns = assigns |> assign(:kind, kind) |> assign(:entries, entries)

        ~H"""
        <details open class="tree-node">
          <summary class="cursor-pointer select-none leading-5">
            <span class="font-semibold text-primary/80">{format_tree_label(@label)}</span>
            <span class="ml-2 text-base-content/65">{@kind}</span>
          </summary>

          <ul class="ml-3 mt-2 border-l border-base-300/70 pl-3">
            <li :for={{entry_label, entry_value} <- @entries} class="mt-2">
              <.inspect_tree_node label={entry_label} value={entry_value} />
            </li>
          </ul>
        </details>
        """
    end
  end

  defp classify_tree_value(value) when is_struct(value) do
    struct_name = value.__struct__ |> Module.split() |> List.last()

    {:container, "%#{struct_name}{}", value |> Map.from_struct() |> tree_map_entries()}
  end

  defp classify_tree_value(value) when is_map(value) do
    {:container, "%{}", tree_map_entries(value)}
  end

  defp classify_tree_value(value) when is_list(value) do
    {:container, "list(#{length(value)})",
     Enum.with_index(value) |> Enum.map(fn {item, index} -> {"[#{index}]", item} end)}
  end

  defp classify_tree_value(value) when is_tuple(value) do
    entries =
      value
      |> Tuple.to_list()
      |> Enum.with_index()
      |> Enum.map(fn {item, index} -> {"[#{index}]", item} end)

    {:container, "tuple(#{tuple_size(value)})", entries}
  end

  defp classify_tree_value(value) do
    {:leaf, inspect(value, pretty: true, limit: :infinity, printable_limit: :infinity)}
  end

  defp tree_map_entries(map) do
    map
    |> Enum.map(fn {key, value} -> {format_tree_key(key), value} end)
    |> Enum.sort_by(fn {key, _value} -> key end)
  end

  defp format_tree_key(key) when is_atom(key), do: Atom.to_string(key)
  defp format_tree_key(key) when is_binary(key), do: inspect(key)
  defp format_tree_key(key), do: inspect(key)

  defp format_tree_label(label) when is_binary(label), do: label <> ":"
  defp format_tree_label(label), do: inspect(label) <> ":"

  defp value_from_current_profile?(%{id: current_profile_id}, %{creator_id: creator_id}) do
    current_profile_id == creator_id
  end

  defp value_from_current_profile?(_, _), do: false
end
