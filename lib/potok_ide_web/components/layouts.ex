defmodule PotokIdeWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use PotokIdeWeb, :html

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc """
  Renders your app layout.

  This function is typically invoked from every template,
  and it often contains your application menu, sidebar,
  or similar.

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://hexdocs.pm/phoenix/scopes.html)"

  attr :current_profile, :map, default: nil, doc: "the current profile when available"
  attr :current_locale, :string, default: nil, doc: "the active locale"
  attr :available_locales, :list, default: PotokIdeWeb.Locale.supported_locales()
  attr :pending_invitations_count, :integer, default: 0
  attr :pending_group_join_requests_count, :integer, default: 0
  attr :root_group_unread_count, :integer, default: 0
  attr :unread_notices_count, :integer, default: 0

  attr :operator_reports_count, :integer,
    default: nil,
    doc: "the open reports for system administrators, when the page keeps them live"

  attr :full_width, :boolean,
    default: false,
    doc:
      "lets the page's scroll area span the whole width, so its scrollbar sits at the window's edge"

  attr :collapse_nav, :boolean,
    default: false,
    doc:
      "drops the top bar on short screens and while the page's bars are folded away (`group-bars-hidden:`), for pages with a header of their own to go back by"

  attr :group_sidebar, :boolean,
    default: false,
    doc:
      "widens the page on a wide screen while it shows the column of the viewer's groups (`GroupSidebar`)"

  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <%!--
      App shell: one flex column per screen height. The top bar never scrolls,
      `#main-content` is the only flexible region and pages put their own
      `min-h-0 flex-1 overflow-y-auto` scroll area inside it. On lg+ the drawer
      is a permanent sidebar; below that it slides in from the menu button.
    --%>
    <div
      id="app-shell"
      class={["drawer h-dvh overflow-hidden", @current_scope && "lg:drawer-open"]}
      phx-hook="HeaderDrawer"
    >
      <%!-- Ignored by patches, otherwise every re-render would reset `checked` and close the drawer. --%>
      <input id="app-drawer-toggle" type="checkbox" class="drawer-toggle" phx-update="ignore" />
      <%!-- `--app-visual-height` is set where the keyboard does not shorten the page (app.js). --%>
      <div class="drawer-content flex h-[var(--app-visual-height,100dvh)] min-w-0 flex-col overflow-hidden pt-(--app-safe-area-top) pr-(--app-safe-area-right) pb-(--app-safe-area-bottom) pl-(--app-safe-area-left) keyboard-open:pb-0">
        <%!-- `#app-bar` names this bar alone: `Components.group_path` is a `<nav>`
         too, and app.css folds only this one at once when the keyboard opens. --%>
        <nav
          id="app-bar"
          class={[
            "relative z-100 shrink-0 keyboard-open:hidden",
            @collapse_nav && "cramped:hidden group-bars-hidden:hidden fold-bars"
          ]}
        >
          <div class="mx-auto flex items-center justify-between gap-3 border-b border-base-300/70 bg-base-100/85 px-2 py-1.5 backdrop-blur sm:rounded-[2rem] sm:border sm:px-5 sm:py-3 sm:shadow-lg sm:shadow-primary/5">
            <%!-- Opens the menu over the page on a phone. It comes first: the help pictures press it. --%>
            <label
              for="app-drawer-toggle"
              aria-label={gettext("Open menu")}
              class={[icon_button_class("secondary", "md"), @current_scope && "lg:hidden"]}
            >
              <.icon name="hero-bars-3" class="size-5" />
            </label>
            <%!-- Brings back the menu hidden at the side of a wide screen. --%>
            <button
              :if={@current_scope}
              id="app-sidebar-show"
              type="button"
              phx-click={JS.dispatch("phx:toggle-sidebar")}
              aria-label={gettext("Open menu")}
              title={gettext("Open menu")}
              class={[icon_button_class("secondary", "md"), "max-lg:hidden lg:sidebar-shown:hidden"]}
            >
              <.icon name="hero-bars-3" class="size-5" />
            </button>
            <.link
              id="nav-root-group-link"
              navigate={home_path(@current_scope, @current_profile)}
              alt={gettext("Groups")}
              aria-label={gettext("Groups")}
              class="relative"
            >
              <.icon name="hero-home" class="size-6" />
              <.count_badge
                id="nav-root-group-unread-badge"
                count={@root_group_unread_count}
                hidden={@root_group_unread_count <= 0}
                class="absolute -right-1 -top-1"
              />
            </.link>
            <%!-- Notices of the groups the profile follows, counted apart from messages. --%>
            <.link
              id="nav-notices-link"
              navigate={~p"/notices"}
              alt={gettext("Notices")}
              aria-label={gettext("Notices")}
              class="relative"
              hidden={is_nil(@current_profile)}
            >
              <.icon name="hero-bell" class="size-6" />
              <.count_badge
                id="nav-notices-count-badge"
                count={@unread_notices_count}
                max={999}
                hidden={@unread_notices_count <= 0}
                class="absolute -right-1 -top-1"
              />
            </.link>
            <%!-- Takes no room. Its `ml-auto` and the next one share the free space,
                 so the drop stands in the middle between the two groups of buttons. --%>
            <span class="relative ml-auto h-10 w-0 shrink-0">
              <.page_loader
                id="nav-page-loader"
                class="absolute top-1/2 left-1/2 size-10 -translate-x-1/2 -translate-y-1/2"
              />
            </span>
            <div class="ml-auto flex min-w-0 items-center gap-4">
              <%!-- The phone app has no address bar: this shares or copies the
                   page's link as it is at the click (`longpress.js`). --%>
              <button
                id="nav-share-page"
                type="button"
                data-share-current
                aria-label={gettext("Share this page's link")}
                title={gettext("Share this page's link")}
                class="flex cursor-pointer transition-transform duration-150 active:scale-90"
                hidden={is_nil(@current_profile)}
              >
                <.icon name="hero-share" class="size-6" />
              </button>
              <.link
                id="nav-tags-link"
                navigate={~p"/tags"}
                alt={gettext("Tags")}
                aria-label={gettext("Tags")}
                hidden={is_nil(@current_profile)}
              >
                <.icon name="hero-hashtag" class="size-6" />
              </.link>
              <.link
                id="nav-invitations-link"
                navigate={~p"/invitations"}
                alt={gettext("Invitations")}
                class="relative"
                aria-label={gettext("Invitations")}
                hidden={is_nil(@current_profile)}
              >
                <.icon name="hero-inbox-arrow-down" class="size-6" />
                <.count_badge
                  id="nav-invitations-count-badge"
                  count={@pending_invitations_count}
                  hidden={@pending_invitations_count <= 0}
                  class="absolute -right-1 -top-1"
                />
              </.link>
              <.link
                id="nav-requests-link"
                navigate={~p"/requests"}
                alt={gettext("Requests")}
                class="relative"
                aria-label={gettext("Requests")}
                hidden={is_nil(@current_profile)}
              >
                <.icon name="hero-hand-raised" class="size-6" />
                <.count_badge
                  id="nav-requests-count-badge"
                  count={@pending_group_join_requests_count}
                  hidden={@pending_group_join_requests_count <= 0}
                  class="absolute -right-1 -top-1"
                />
              </.link>
              <.link
                navigate={~p"/profiles"}
                class="flex min-w-0 items-center flex-row gap-3 self-start"
              >
                <span class="min-w-0 text-right max-sm:hidden">
                  <span class="block font-brand text-xs font-bold uppercase tracking-[0.18em] text-base-content/65">
                    Potok
                  </span>
                  <span
                    id="nav-brand-title"
                    data-default-title=""
                    class="block truncate text-sm font-semibold text-base-content"
                  >
                    <%= if @current_profile do %>
                      {@current_profile.username}
                    <% else %>
                      {gettext("Welcome!")}
                    <% end %>
                  </span>
                </span>
                <span class="flex size-10 items-center justify-center rounded-2xl border border-base-300 bg-gradient-to-br from-primary/15 via-base-100 to-secondary/10 shadow-sm">
                  <%= if @current_profile do %>
                    <img
                      id="nav-brand-profile-avatar"
                      src={PotokIdeWeb.Avatars.profile_avatar_url(@current_profile)}
                      alt={@current_profile.username}
                      class="size-10 rounded-2xl object-cover"
                    />
                  <% else %>
                    <img
                      id="nav-brand-logo"
                      src={~p"/images/pwa/icon-512.png"}
                      width="34"
                      alt="Potok"
                      class="rounded-2xl object-cover"
                    />
                  <% end %>
                </span>
              </.link>
            </div>
          </div>
        </nav>

        <main
          id="main-content"
          class={[
            "relative z-0 mx-auto flex min-h-0 w-full flex-1 flex-col overflow-y-auto overscroll-contain",
            !@full_width && "max-w-6xl",
            !@full_width && @group_sidebar && "xl:group-sidebar-shown:max-w-[91rem]"
          ]}
        >
          {render_slot(@inner_block)}
        </main>
      </div>

      <div class="drawer-side z-4000 lg:z-auto">
        <label
          for="app-drawer-toggle"
          aria-label={gettext("close")}
          class="drawer-overlay bg-black/25 backdrop-blur-[2px] dark:bg-black/60"
        />
        <%!--
          On a wide screen the menu folds to nothing (`#app-sidebar` in app.css)
          and the page takes the room. Its content keeps its width meanwhile, so
          nothing wraps while it folds.
        --%>
        <aside
          id="app-sidebar"
          class={[
            "relative isolate h-full w-[min(18rem,calc(100vw-1.25rem))] overflow-hidden bg-base-100 sm:w-80",
            "max-lg:rounded-r-[1.75rem] max-lg:shadow-2xl max-lg:shadow-potok-deep/20",
            "lg:w-72 lg:border-r lg:border-base-content/8"
          ]}
        >
          <div
            aria-hidden="true"
            class="app-sidebar-glow pointer-events-none absolute inset-x-0 top-0 -z-10 h-72"
          />
          <div class="flex h-full w-full flex-col pt-[calc(var(--app-safe-area-top)+0.875rem)] pr-3 pb-[calc(var(--app-safe-area-bottom)+1rem)] pl-[calc(var(--app-safe-area-left)+0.75rem)] lg:w-72">
            <div class="mb-3 flex shrink-0 items-center justify-between gap-3 pl-2">
              <.link
                id="app-sidebar-home-link"
                navigate={home_path(@current_scope, @current_profile)}
                data-drawer-close
                aria-label="Potok"
                class="group flex items-center gap-2.5 rounded-full focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-primary"
              >
                <%!-- A picture, not `mark/1`: every page sends its menu again
                     when it joins, and the drawn mark is 3 KB of it. --%>
                <img
                  id="app-sidebar-mark"
                  src={~p"/images/mark.svg"}
                  alt=""
                  class="size-8 transition-transform duration-500 group-hover:-rotate-6"
                />
                <span class="font-brand text-xl font-bold text-base-content">potok</span>
              </.link>

              <label
                for="app-drawer-toggle"
                class={[icon_button_class("ghost", "md"), @current_scope && "lg:hidden"]}
              >
                <span class="sr-only">{gettext("close")}</span>
                <.icon name="hero-x-mark" class="size-5" />
              </label>
              <button
                :if={@current_scope}
                id="app-sidebar-hide"
                type="button"
                phx-click={JS.dispatch("phx:toggle-sidebar")}
                aria-label={gettext("Hide menu")}
                title={gettext("Hide menu")}
                class={[icon_button_class("ghost", "md"), "max-lg:hidden"]}
              >
                <.icon name="hero-chevron-double-left" class="size-5" />
              </button>
            </div>

            <div class="flex min-h-0 flex-1 flex-col overflow-y-auto overscroll-contain *:shrink-0">
              <div
                :if={@current_scope}
                id="app-sidebar-account"
                class="mb-4 flex items-center gap-3 rounded-2xl border border-primary/15 bg-base-100/70 p-2 shadow-xs shadow-potok-deep/10"
              >
                <%= if @current_profile do %>
                  <img
                    src={PotokIdeWeb.Avatars.profile_avatar_url(@current_profile)}
                    alt=""
                    class="size-10 shrink-0 rounded-xl object-cover"
                  />
                <% else %>
                  <span class="grid size-10 shrink-0 place-items-center rounded-xl bg-primary/10 text-primary">
                    <.icon name="hero-user" class="size-5" />
                  </span>
                <% end %>
                <div class="min-w-0 leading-tight">
                  <div :if={@current_profile} class="truncate text-sm font-semibold">
                    {@current_profile.username}
                  </div>
                  <div class="truncate text-xs text-base-content/65">
                    {@current_scope.account.email}
                  </div>
                </div>
              </div>

              <div class="mb-4">
                <.sidebar_heading>{gettext("Navigation")}</.sidebar_heading>

                <div class="flex flex-col gap-0.5" data-drawer-nav>
                  <%= if @current_scope do %>
                    <.sidebar_link
                      icon="hero-users"
                      navigate={~p"/profiles"}
                      data-nav-link
                      data-nav-target="/profiles"
                      data-nav-match="prefix"
                    >
                      {gettext("Profiles")}
                    </.sidebar_link>
                    <.sidebar_link
                      icon="hero-user-group"
                      navigate={~p"/groups"}
                      data-nav-link
                      data-nav-target="/groups"
                      data-nav-match="prefix"
                    >
                      {gettext("Groups")}
                    </.sidebar_link>
                    <.sidebar_link
                      icon="hero-bell"
                      navigate={~p"/notices"}
                      data-nav-link
                      data-nav-target="/notices"
                      data-nav-match="prefix"
                    >
                      {gettext("Notices")}
                    </.sidebar_link>
                    <.sidebar_link
                      icon="hero-clock"
                      navigate={~p"/activity"}
                      data-nav-link
                      data-nav-target="/activity"
                      data-nav-match="prefix"
                    >
                      {gettext("My activity")}
                    </.sidebar_link>
                    <.sidebar_link
                      icon="hero-inbox-arrow-down"
                      navigate={~p"/invitations"}
                      data-nav-link
                      data-nav-target="/invitations"
                      data-nav-match="prefix"
                    >
                      {gettext("Invitations")}
                    </.sidebar_link>
                    <.sidebar_link
                      icon="hero-hand-raised"
                      navigate={~p"/requests"}
                      data-nav-link
                      data-nav-target="/requests"
                      data-nav-match="prefix"
                    >
                      {gettext("Requests")}
                    </.sidebar_link>
                    <.sidebar_link
                      icon="hero-hashtag"
                      navigate={~p"/tags"}
                      data-nav-link
                      data-nav-target="/tags"
                      data-nav-match="prefix"
                    >
                      {gettext("Tags")}
                    </.sidebar_link>
                  <% else %>
                    <.sidebar_link
                      icon="hero-arrow-left-end-on-rectangle"
                      navigate={~p"/accounts/log-in"}
                      data-nav-link
                      data-nav-target="/accounts/log-in"
                      data-nav-match="exact"
                    >
                      {gettext("Log in")}
                    </.sidebar_link>
                  <% end %>
                  <%!-- A page of its own, outside the app's LiveViews. --%>
                  <.sidebar_link
                    id="app-help-link"
                    icon="hero-question-mark-circle"
                    href={~p"/pomoc"}
                    data-drawer-close
                  >
                    {gettext("Help")}
                  </.sidebar_link>
                  <.sidebar_link
                    :if={@current_scope}
                    id="app-costs-link"
                    icon="hero-banknotes"
                    href={~p"/troskovi"}
                    data-drawer-close
                  >
                    {gettext("Costs")}
                  </.sidebar_link>
                  <.sidebar_link
                    :if={@current_scope}
                    id="app-measures-link"
                    icon="hero-scale"
                    href={~p"/mere"}
                    data-drawer-close
                  >
                    {gettext("Measures")}
                  </.sidebar_link>
                  <.sidebar_link
                    :if={PotokIde.Operators.operator?(@current_scope)}
                    id="app-operator-link"
                    icon="hero-shield-check"
                    navigate={~p"/nadzor"}
                    data-nav-link
                    data-nav-target="/nadzor"
                    data-nav-match="prefix"
                    badge={@operator_reports_count || operator_reports_count(@current_scope)}
                  >
                    {gettext("Supervision")}
                  </.sidebar_link>
                </div>
              </div>

              <div :if={@current_scope} class="mb-4 border-t border-base-content/8 pt-4">
                <.sidebar_heading>{gettext("Account")}</.sidebar_heading>

                <div class="flex flex-col gap-0.5" data-drawer-nav>
                  <.sidebar_link
                    icon="hero-cog-6-tooth"
                    navigate={~p"/accounts/settings"}
                    data-nav-link
                    data-nav-target="/accounts/settings"
                    data-nav-match="prefix"
                  >
                    {gettext("Settings")}
                  </.sidebar_link>
                  <.sidebar_link
                    icon="hero-arrow-left-start-on-rectangle"
                    tone="danger"
                    href={~p"/accounts/log-out"}
                    method="delete"
                    data-clear-drafts
                    data-log-out
                  >
                    {gettext("Log out")}
                  </.sidebar_link>
                </div>
              </div>

              <%!-- At the foot of the menu when there is room for it. --%>
              <div class="mt-auto border-t border-base-content/8 pt-4">
                <.sidebar_heading>{gettext("Preferences")}</.sidebar_heading>

                <div class="space-y-3 px-1">
                  <.locale_switcher
                    current_locale={@current_locale}
                    available_locales={@available_locales}
                  /> <.theme_toggle />
                </div>
              </div>
            </div>
          </div>
        </aside>
      </div>
    </div>
    <.flash_group flash={@flash} />
    """
  end

  slot :inner_block, required: true

  defp sidebar_heading(assigns) do
    ~H"""
    <div class="mb-1.5 px-2 text-[11px] font-bold uppercase tracking-[0.08em] text-primary">
      {render_slot(@inner_block)}
    </div>
    """
  end

  # A row of the menu: the icon on a tile of the mark's blue, and the page the
  # menu stands on in the mark's gradient. app.js marks that one with
  # `aria-current` (as a sticky JS command, so LiveView patches keep it).
  # The look is `.sidebar-link` in app.css: classes given to `link/1` are sent
  # again for every row whenever a page joins, ~0.9 KB a row in utilities.
  attr :icon, :string, required: true
  attr :tone, :string, default: "default", values: ~w(default danger)
  attr :badge, :integer, default: 0, doc: "a count at the row's end, shown above 0"
  attr :rest, :global, include: ~w(navigate href method)
  slot :inner_block, required: true

  defp sidebar_link(assigns) do
    ~H"""
    <.link class="sidebar-link" data-tone={@tone == "danger" && "danger"} {@rest}>
      <span class="sidebar-link-tile">
        <.icon name={@icon} class="size-4.5" />
      </span>
      <span class="min-w-0 truncate">{render_slot(@inner_block)}</span>
      <span
        :if={@badge > 0}
        class="ml-auto inline-flex min-w-5 items-center justify-center rounded-full bg-error px-1.5 text-xs font-bold text-error-content"
      >
        {@badge}
      </span>
    </.link>
    """
  end

  # The reports that wait for the system administrators, beside their
  # menu row: counted when the page draws its menu, for them only. /nadzor
  # passes its own live count instead, so a measure updates the row too.
  defp operator_reports_count(scope) do
    if PotokIde.Operators.operator?(scope),
      do: PotokIde.Social.ValueReports.operator_open_count(),
      else: 0
  end

  @og_locales %{"en" => "en_US", "sr" => "sr_RS", "sr_Cyrl" => "sr_RS"}

  @doc """
  The tags other sites and apps read to show a link to this page as a card.
  Without a title, description or image of its own, a page shows Potok's card.
  Every picture is 1200x630: with its size in the tags Facebook shows it on the
  first share too, and without one that fits, WhatsApp shows none.
  """
  attr :title, :string, default: nil
  attr :description, :string, default: nil
  attr :image, :string, default: nil, doc: "the absolute URL of a card from `LinkCards`"
  attr :url, :string, required: true, doc: "the absolute URL the card stands for"
  attr :locale, :string, required: true
  attr :noindex, :boolean, default: false, doc: "keeps the page out of search engines"

  attr :site_name, :string,
    default: nil,
    doc: "the line over the title, such as an app's name for a link into it; Potok without one"

  def social_meta(assigns) do
    assigns =
      assigns
      |> assign(:site_name, assigns.site_name || "Potok")
      |> assign(:title, assigns.title || "Potok · " <> gettext("Society for society"))
      |> assign(
        :description,
        assigns.description ||
          gettext(
            "Conversations, events, files, roles, notifications, groups, sub-groups and apps. On your computer and on your phone."
          )
      )
      |> assign(:og_locale, @og_locales[assigns.locale])

    ~H"""
    <meta name="description" content={@description} />
    <meta :if={@noindex} name="robots" content="noindex" />
    <meta property="og:site_name" content={@site_name} />
    <meta property="og:type" content="website" />
    <meta property="og:url" content={@url} />
    <meta property="og:title" content={@title} />
    <meta property="og:description" content={@description} />
    <meta property="og:locale" content={@og_locale} />
    <%= if @image do %>
      <meta property="og:image" content={@image} />
      <meta property="og:image:type" content="image/jpeg" />
      <meta property="og:image:alt" content={@title} />
    <% else %>
      <meta property="og:image" content={url(~p"/images/og.png")} />
      <meta property="og:image:type" content="image/png" />
      <meta property="og:image:alt" content="Potok" />
    <% end %>
    <meta property="og:image:width" content="1200" />
    <meta property="og:image:height" content="630" />
    <meta name="twitter:card" content="summary_large_image" />
    """
  end

  @doc """
  Renders the layout of the pages for guests: the landing page, the log-in
  pages and the previews of public groups and events. Instead of the app's
  menu it has the landing page's own header and footer, and since the body
  never scrolls, the page is its own scroll area.

  A page may put a bar of its own in place of the header (`bar`), which
  stays at the top, and with `fill` its content takes the rest of the screen
  and scrolls itself, with no footer under it: an app in a public group's
  description.

  ## Examples

      <Layouts.guest flash={@flash} current_locale={@current_locale} centered>
        <Layouts.guest_card id="login" title={gettext("Log in")}>...</Layouts.guest_card>
      </Layouts.guest>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :current_locale, :string, default: nil, doc: "the active locale"
  attr :available_locales, :list, default: PotokIdeWeb.Locale.supported_locales()

  attr :centered, :boolean,
    default: false,
    doc: "centers the content (a single card) between the header and the footer"

  attr :about_link, :boolean,
    default: false,
    doc:
      "links the header back to the landing page, for pages without a `header_action`; with a signed-in `current_scope`, back to the app"

  attr :current_scope, :map,
    default: nil,
    doc: "the visitor's scope: a signed-in one turns `about_link` into a way back to the app"

  attr :fill, :boolean,
    default: false,
    doc:
      "with a `bar`, the content takes the screen under the bar and scrolls itself, with no footer"

  slot :inner_block, required: true
  slot :header_action, doc: "a link at the right end of the header"

  slot :bar,
    doc:
      "a bar of the page's own instead of the header: it stays at the top and takes the safe area there"

  def guest(assigns) do
    assigns = assign(assigns, :fill, assigns.fill and assigns.bar != [])

    ~H"""
    <div
      id="guest"
      data-fill={@fill && "true"}
      class={[
        "landing h-dvh overscroll-contain bg-base-100 text-base-content",
        if(@fill, do: "overflow-hidden", else: "overflow-y-auto")
      ]}
    >
      <div class={[
        "relative isolate flex min-h-full flex-col overflow-x-clip pr-(--app-safe-area-right) pb-(--app-safe-area-bottom) pl-(--app-safe-area-left)",
        @bar == [] && "pt-(--app-safe-area-top)",
        @fill && "h-full overflow-y-clip"
      ]}>
        <div class="lp-glow absolute inset-x-0 top-0 -z-10 h-[42rem]" aria-hidden="true"></div>

        <header
          :if={@bar == []}
          id="guest-header"
          class="mx-auto flex w-full max-w-5xl items-center justify-between gap-4 px-5 py-5 sm:px-8"
        >
          <a href={~p"/"} class="group flex items-center gap-2.5" aria-label="Potok">
            <.mark
              id="guest-header-mark"
              class="size-9 transition-transform duration-500 group-hover:-rotate-6"
            />
            <span class="font-brand text-xl font-bold">potok</span>
          </a>
          {render_slot(@header_action)}
          <%!-- The phone app has no browser bar to go back with, so a signed-in
           visitor gets a way back into the app. --%>
          <.link
            :if={@about_link && @header_action == [] && signed_in?(@current_scope)}
            id="guest-back-link"
            href={~p"/groups"}
            class="inline-flex items-center gap-1.5 rounded-full border border-base-content/15 px-4 py-2 text-sm font-medium transition duration-200 hover:border-base-content/30 hover:bg-base-content/5 active:scale-[0.98]"
          >
            <.icon name="hero-arrow-left" class="size-4" /> {gettext("Back to Potok")}
          </.link>
          <.link
            :if={@about_link && @header_action == [] && !signed_in?(@current_scope)}
            id="guest-about-link"
            href={~p"/"}
            class="rounded-full border border-base-content/15 px-4 py-2 text-sm font-medium transition duration-200 hover:border-base-content/30 hover:bg-base-content/5 active:scale-[0.98]"
          >
            {gettext("What is Potok?")}
          </.link>
        </header>

        <%!-- The safe area above is the bar's, so the page does not show
         through it once the bar sticks. --%>
        <div
          :if={@bar != []}
          id="guest-bar"
          class="sticky top-0 z-20 shrink-0 border-b border-base-content/8 bg-base-100/85 pt-(--app-safe-area-top) backdrop-blur"
        >
          {render_slot(@bar)}
        </div>

        <main class={[
          "flex-1",
          @centered && "flex flex-col items-center justify-center px-5 py-10 sm:py-16",
          @fill && "flex min-h-0 flex-col"
        ]}>
          {render_slot(@inner_block)}
        </main>

        <footer :if={!@fill} id="guest-footer" class="border-t border-base-content/8">
          <div class="mx-auto flex max-w-5xl flex-col gap-6 px-5 py-10 sm:px-8 md:flex-row md:items-center md:justify-between">
            <div>
              <div class="flex items-center gap-2">
                <.mark id="guest-footer-mark" class="size-6" />
                <span class="font-brand font-bold">potok</span>
              </div>
              <p class="mt-2 text-sm text-base-content/65">
                {gettext("A social application platform")}
              </p>
              <p class="mt-1 text-xs text-base-content/65 hidden">
                {gettext(
                  "No ads, no tracking. The only cookie here is the one that keeps you logged in."
                )}
              </p>
            </div>
            <div class="flex flex-col gap-4 md:items-end">
              <div class="flex flex-wrap items-center gap-3 md:justify-end">
                <.locale_switcher
                  current_locale={@current_locale}
                  available_locales={@available_locales}
                />
                <.theme_toggle />
              </div>
              <div class="flex flex-wrap items-center gap-x-5 gap-y-2 md:justify-end">
                <.link
                  id="guest-help-link"
                  href={~p"/pomoc"}
                  class="text-sm text-base-content/65 underline-offset-4 transition hover:text-base-content hover:underline"
                >
                  {gettext("Help")}
                </.link>
                <.link
                  id="guest-terms-link"
                  href={~p"/terms"}
                  class="text-sm text-base-content/65 underline-offset-4 transition hover:text-base-content hover:underline"
                >
                  {gettext("Terms of use")}
                </.link>
                <.link
                  id="guest-privacy-link"
                  href={~p"/privacy-policy"}
                  class="text-sm text-base-content/65 underline-offset-4 transition hover:text-base-content hover:underline"
                >
                  {gettext("Privacy policy")}
                </.link>
              </div>
            </div>
          </div>
        </footer>
      </div>
      <%!-- Inside `.landing`, so its flashes take the mark's blue. --%>
      <.flash_group flash={@flash} />
    </div>
    """
  end

  @doc """
  The card of a log-in page inside a centered `guest/1` layout: the mark, a
  title and a line under it, then the page's form.
  """
  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  attr :image, :string, default: nil, doc: "a picture to show instead of the mark"

  attr :invitation_note, :boolean,
    default: false,
    doc: "tells visitors without an account, under the card, how to get one"

  attr :terms_note, :boolean,
    default: false,
    doc: "says under the card that logging in accepts the terms of use and the privacy policy"

  slot :inner_block, required: true

  def guest_card(assigns) do
    ~H"""
    <div id={@id} class="w-full max-w-md">
      <section class="lp-panel lp-rise px-6 py-8 sm:px-10 sm:py-10">
        <div class="text-center">
          <img
            :if={@image}
            id={"#{@id}-image"}
            src={@image}
            alt=""
            class="mx-auto size-20 rounded-full border border-base-300 bg-base-100 object-cover shadow-sm"
          />
          <.mark :if={!@image} id={"#{@id}-mark"} class="mx-auto size-12" />
          <h1 class="lp-serif mt-5 text-3xl tracking-tight text-balance wrap-break-word sm:text-4xl">
            {@title}
          </h1>
          <p :if={@subtitle} class="mt-3 leading-7 text-pretty wrap-break-word text-base-content/70">
            {@subtitle}
          </p>
        </div>
        <div class="mt-8">{render_slot(@inner_block)}</div>
      </section>
      <p
        :if={@invitation_note}
        id={"#{@id}-invitation-note"}
        class="lp-rise mt-6 text-center text-sm leading-6 text-pretty text-base-content/65"
      >
        {gettext("No account yet?")}
        <.link href={~p"/" <> "#landing-join"} class="lp-link">
          {gettext("Potok is invitation only for now.")}
        </.link>
      </p>
      <%!-- Accounts open only by invitation, so logging in is where one
           first uses Potok: the place to accept its terms. --%>
      <.terms_note
        :if={@terms_note}
        id={"#{@id}-terms-note"}
        lead={pgettext("login terms", "By logging in, you accept the")}
        class="lp-rise mt-4"
      />
    </div>
    """
  end

  @doc """
  A line on the guest pages that what one is about to do accepts the terms of
  use and the privacy policy, with links to both.
  """
  attr :id, :string, required: true
  attr :lead, :string, required: true, doc: "the words before the links"
  attr :class, :any, default: nil

  def terms_note(assigns) do
    ~H"""
    <p
      id={@id}
      class={[@class, "text-center text-xs leading-5 text-pretty text-base-content/60"]}
    >
      {@lead}
      <.link href={~p"/terms"} class="lp-link">{pgettext("login terms", "terms of use")}</.link>
      {pgettext("login terms", "and the")}
      <.link href={~p"/privacy-policy"} class="lp-link">{pgettext("login terms", "privacy policy")}</.link>.
    </p>
    """
  end

  @doc """
  The Potok mark: a drop that turns into a stream.
  """
  attr :id, :string, required: true, doc: "unique on the page, it names the mark's gradient"
  attr :class, :string, default: nil

  def mark(assigns) do
    ~H"""
    <svg id={@id} viewBox="247 142 540 540" class={@class} aria-hidden="true">
      <defs>
        <linearGradient id={"#{@id}-gradient"} x1="0" y1="0" x2="0" y2="1">
          <stop offset="0" stop-color="#69cbf5" />
          <stop offset="0.45" stop-color="#2e8fde" />
          <stop offset="1" stop-color="#0056c4" />
        </linearGradient>
      </defs>
      <path
        fill={"url(##{@id}-gradient)"}
        d="m 674.01932,396.85242 c 13.95963,29.86298 23.09625,60.54444 22.17121,93.28308 -1.24783,44.16177 -15.95191,83.43815 -45.36201,116.82792 -1.21933,1.38428 -2.23986,3.12007 -4.78685,3.41667 -2.0492,-1.99134 -1.66361,-4.97542 -2.00289,-7.47084 -1.41324,-10.39427 -4.47739,-20.24088 -9.70759,-29.27488 -2.05803,-3.55475 -1.54977,-6.02275 0.54542,-9.17186 19.18496,-28.83385 26.17573,-60.81065 22.42971,-94.87463 -2.4893,-22.63609 -10.53228,-43.83776 -21.20171,-63.9588 -2.3458,-4.42388 -4.15004,-9.18676 -7.64911,-13.42671 -3.30019,2.45154 -3.77863,6.22913 -5.34575,9.25239 -11.04301,21.3042 -29.26389,34.54261 -50.01774,45.02568 -16.6135,8.39178 -34.56829,13.73489 -51.01257,22.50524 -4.8732,2.59904 -9.45738,5.56441 -13.22676,9.6937 -9.5859,10.50103 -9.02495,22.13097 1.67155,31.56648 8.68296,7.65937 19.21129,12.24696 29.42853,17.29587 20.09622,9.93052 40.43073,19.44799 57.47596,34.44163 16.18059,14.23308 25.849,31.6426 25.44793,53.70051 -0.0801,4.40204 -0.90468,8.81345 -1.65648,13.17382 -0.71596,4.15229 -3.03101,7.17749 -6.74916,9.4477 -41.15822,25.13035 -85.51688,33.60119 -132.69468,23.90328 -61.91989,-12.72831 -105.34418,-49.04609 -129.91485,-107.03789 -18.07285,-42.6556 -17.60944,-86.26095 -3.07414,-130.03547 12.5374,-37.75766 33.5891,-70.9529 55.08947,-103.89645 35.01388,-53.6492 71.47927,-106.31244 108.56256,-158.54868 1.20508,-1.69745 2.19316,-3.60479 4.9947,-5.09971 5.55477,7.86459 11.17435,15.68595 16.65532,23.60328 32.60938,47.10486 65.83963,93.78652 97.12073,141.79867 15.4634,23.73422 30.66938,47.63637 42.8092,73.86 m -133.42186,33.60901 c 6.75783,-3.47983 13.68239,-6.67257 20.24607,-10.48655 39.43661,-22.91565 46.47756,-64.65151 23.51088,-98.70125 -17.59515,-26.08609 -35.24327,-52.13652 -52.90348,-78.17867 -4.55568,-6.71794 -9.24542,-13.34497 -14.16462,-20.43313 -1.68893,2.04684 -2.71047,3.11139 -3.53631,4.31058 -35.22802,51.15255 -70.79685,102.08616 -102.80711,155.36008 -13.20043,21.9692 -24.47739,44.91002 -30.37123,70.04082 -8.60746,36.70135 -4.48491,71.86335 14.83519,104.52985 22.45994,37.97527 56.01862,60.16661 99.44062,67.16133 14.15785,2.28059 26.7241,-6.15285 29.70012,-18.77018 2.51617,-10.66787 -2.49874,-18.85497 -9.42911,-26.10255 -9.71128,-10.15575 -21.68723,-17.48247 -32.95021,-25.68165 -9.75708,-7.10298 -19.60315,-14.13372 -26.8736,-23.93971 -7.15828,-9.65485 -11.0719,-20.29478 -8.56022,-32.6205 3.40424,-16.70615 14.87124,-27.02159 28.23744,-35.76031 20.13807,-13.16616 42.95835,-20.66646 65.62557,-30.72816 z"
      />
    </svg>
    """
  end

  @doc """
  A drop that falls into the stream and ripples it, while the next page
  loads. It shows while `<html>` has `data-page-loading`, which
  `assets/vendor/topbar.js` sets; the motion is in `app.css`.
  `assets/js/page_loader.js` keeps the fall going where it was when going
  to another page renders a new top bar.
  """
  attr :id, :string, required: true, doc: "unique on the page, it names the drop's gradient"
  attr :class, :any, default: nil

  def page_loader(assigns) do
    ~H"""
    <svg
      id={@id}
      viewBox="0 0 32 32"
      class={["page-loader pointer-events-none text-[#2e8fde] dark:text-[#69cbf5]", @class]}
      aria-hidden="true"
    >
      <defs>
        <linearGradient id={"#{@id}-gradient"} x1="0" y1="0" x2="0" y2="1">
          <stop offset="0" stop-color="#69cbf5" />
          <stop offset="0.45" stop-color="#2e8fde" />
          <stop offset="1" stop-color="#0056c4" />
        </linearGradient>
      </defs>
      <ellipse class="page-loader-ripple" cx="16" cy="25" rx="12" ry="3.6" />
      <ellipse class="page-loader-ripple" cx="16" cy="25" rx="7" ry="2.1" />
      <path
        class="page-loader-drop"
        fill={"url(##{@id}-gradient)"}
        d="M16 3.5C17.8 6.4 20 8.9 20 11.5A4 4 0 0 1 12 11.5C12 8.9 14.2 6.4 16 3.5Z"
      />
    </svg>
    """
  end

  # The home button goes straight to the page `PageController.home/2` would
  # redirect to, saving a round trip and allowing live navigation.
  defp home_path(_current_scope, %{} = _current_profile), do: ~p"/groups"
  defp home_path(%{account: %{}}, nil), do: ~p"/profiles"
  defp home_path(_current_scope, _current_profile), do: ~p"/accounts/log-in"

  defp signed_in?(%{account: %{}}), do: true
  defp signed_in?(_current_scope), do: false

  # The error pages (`Phoenix.Endpoint.RenderErrors`) come with their status in
  # the assigns: a search engine keeps none of them.
  defp error_status?(status), do: is_integer(status) and status >= 400

  # The error pages never ran the locale plug: their language is the one
  # `PotokIdeWeb.ErrorHTML` put into Gettext.
  defp page_locale(assigns),
    do: assigns[:current_locale] || Gettext.get_locale(PotokIdeWeb.Gettext)

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <%!-- An error stays long enough to be read on a phone, and until it is closed there. --%>
      <.flash kind={:error} flash={@flash} dismiss_after_ms={8000} />
      <.flash
        id="client-error"
        kind={:info}
        title={gettext("Reconnecting")}
        auto_dismiss={false}
        phx-disconnected={
          JS.show(to: ".phx-client-error #client-error") |> JS.remove_attribute("hidden")
        }
        phx-connected={hide_flash("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:info}
        title={gettext("Reconnecting")}
        auto_dismiss={false}
        phx-disconnected={
          JS.show(to: ".phx-server-error #server-error") |> JS.remove_attribute("hidden")
        }
        phx-connected={hide_flash("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  The flash of `GroupLive.Sheet`. It sits in a top-layer dialog over a map,
  which the page's own flash stays under.
  """
  attr :flash, :map, required: true

  def sheet_flash(assigns) do
    ~H"""
    <div id="group-sheet-flash" aria-live="polite">
      <.flash id="group-sheet-flash-info" kind={:info} flash={@flash} />
      <.flash id="group-sheet-flash-error" kind={:error} flash={@flash} dismiss_after_ms={8000} />
    </div>
    """
  end

  @doc """
  Provides dark vs light theme toggle based on themes defined in app.css.

  See <head> in root.html.heex which applies the theme before page load.
  """
  def theme_toggle(assigns) do
    ~H"""
    <div class="card relative inline-flex w-full max-w-[11rem] flex-row items-center rounded-full border-2 border-base-300 bg-base-300 sm:w-auto">
      <div class="absolute w-1/3 h-full rounded-full border-1 border-base-200 bg-base-100 brightness-200 left-0 [[data-theme=light]_&]:left-1/3 [[data-theme=dark]_&]:left-2/3 transition-[left]" />
      <button
        class="flex w-1/3 cursor-pointer justify-center p-2"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="system"
        aria-label={gettext("System theme")}
        title={gettext("System theme")}
      >
        <.icon name="hero-computer-desktop-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>
      <button
        class="flex w-1/3 cursor-pointer justify-center p-2"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
        aria-label={gettext("Light theme")}
        title={gettext("Light theme")}
      >
        <.icon name="hero-sun-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>
      <button
        class="flex w-1/3 cursor-pointer justify-center p-2"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
        aria-label={gettext("Dark theme")}
        title={gettext("Dark theme")}
      >
        <.icon name="hero-moon-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>
    </div>
    """
  end

  attr :current_locale, :string, default: nil
  attr :available_locales, :list, default: PotokIdeWeb.Locale.supported_locales()

  def locale_switcher(assigns) do
    assigns =
      assign(
        assigns,
        :current_locale,
        assigns.current_locale || PotokIdeWeb.Locale.default_locale()
      )

    ~H"""
    <nav
      aria-label={gettext("Language selector")}
      class="inline-flex w-full items-center justify-center gap-1 rounded-full border border-base-300 bg-base-200 p-1 shadow-sm sm:w-auto"
    >
      <%= for locale <- @available_locales do %>
        <.link
          href={~p"/locale/#{locale}"}
          class={[
            "min-w-[4.5rem] rounded-full px-2 py-1 text-center text-xs font-semibold tracking-[0.18em] uppercase transition-colors",
            if(locale == @current_locale,
              do: "bg-base-100 text-base-content shadow-sm",
              else: "text-base-content/65 hover:text-base-content"
            )
          ]}
          aria-current={locale == @current_locale && "true"}
        >
          {PotokIdeWeb.Locale.locale_name(locale)}
        </.link>
      <% end %>
    </nav>
    """
  end

  slot :inner_block, required: true

  # A stable id keeps the hook mounted (and the menu open) across re-renders.
  attr :id, :string, required: true
  attr :icon, :string, default: "hero-ellipsis-horizontal"
  attr :label, :string, default: nil
  attr :menu_class, :string, default: nil

  attr :open_event, :string,
    default: nil,
    doc:
      "pushed when the button takes the focus, which opens the menu: for a menu whose rows the page draws only once asked"

  def drop_down_menu(assigns) do
    ~H"""
    <div
      id={"#{@id}-container"}
      class="group/dropdown dropdown dropdown-end w-auto flex-none"
      phx-hook="DropdownMenu"
    >
      <%!-- The button keeps its frame dark while its menu is open. --%>
      <button
        id={@id}
        type="button"
        tabindex="0"
        phx-focus={@open_event}
        aria-label={@label || gettext("Actions")}
        class={[
          icon_button_class("secondary", "md"),
          "group-focus-within/dropdown:border-base-content/30 group-focus-within/dropdown:text-base-content"
        ]}
      >
        <span class="sr-only">{@label || gettext("Actions")}</span>
        <.icon name={@icon} class="size-5" />
      </button>
      <%!-- The card of the choice menus, whose rows are `menu_item/1`. Its
           background is solid: a group's header blurs what is behind it, so a
           blur of the card's own would stop at the header's edge and the page
           would show through the rows. --%>
      <div
        tabindex="0"
        data-dropdown-content
        class={[
          "dropdown-content z-40 mt-2 w-[min(18rem,calc(100vw-1.25rem))] rounded-2xl border border-base-300/70 bg-base-100 p-1.5 shadow-2xl shadow-primary/10",
          @menu_class
        ]}
      >
        {render_slot(@inner_block)}
      </div>
    </div>
    """
  end
end
