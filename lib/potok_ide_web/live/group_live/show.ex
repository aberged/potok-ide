defmodule PotokIdeWeb.GroupLive.Show do
  use PotokIdeWeb, :live_view

  alias PotokIde.Accounts
  alias PotokIde.Accounts.Account
  alias PotokIde.Events
  alias PotokIde.Social

  alias PotokIde.Social.{
    Access,
    AccessHistory,
    AccessOverview,
    AppBuilds,
    AppData,
    AppProcesses,
    Group,
    GroupAltDescription,
    GroupAreas,
    GroupPlaces,
    GroupPresets,
    GroupRole,
    GroupRoutes,
    PinnedGroups,
    Discovery,
    EmailInvitations,
    Profile,
    ProfileBlocks,
    ProfileDetails,
    ProfileFacts,
    ScheduledValue,
    Value,
    ValueAttachment,
    ValueReports,
    ValueRules
  }

  alias PotokIde.LinkPreviews
  alias PotokIde.Notices
  alias PotokIde.Polls.Effects
  alias PotokIde.Social.GroupRequests
  alias PotokIde.Social.ReadMarkers
  alias PotokIde.RateLimit
  alias PotokIde.Storage
  alias PotokIde.Tags

  alias PotokIdeWeb.GroupLive.Show.{
    AccessPreview,
    AccessTab,
    HistoryState,
    HistoryTab,
    CalendarState,
    CalendarTab,
    Components,
    CreateGroupTab,
    EditGroupTab,
    FilesTab,
    GroupDeletionDialog,
    GroupDescriptionTab,
    GroupMenu,
    GroupSidebar,
    InviteProfileTab,
    MediaViewer,
    MembersTab,
    NoticesState,
    NoticesTab,
    PageRules,
    PinnedStrip,
    PollCard,
    PollForm,
    PollsState,
    PollsTab,
    ProcessEditorState,
    ProcessForm,
    ProcessesState,
    ProcessesTab,
    ReportDialog,
    RequestDialogs,
    RequestRules,
    RolesTab,
    RootMapState,
    RootMapTab,
    Scheduling,
    SubGroupsTab,
    SubGroupTree,
    TemplatesState,
    ValueSearch,
    ValuesTab
  }

  alias PotokIdeWeb.Distance
  alias PotokIdeWeb.MessageLinks
  alias PotokIdeWeb.NoticeComponents
  alias PotokIdeWeb.PostTemplates
  alias PotokIdeWeb.ProfileAuth
  alias PotokIdeWeb.PushClear
  alias PotokIdeWeb.ProfileCard
  alias PotokIdeWeb.PublicPreview
  alias PotokIdeWeb.RateLimited
  alias PotokIdeWeb.{TagComponents, TagEditor}

  alias PotokIdeWeb.GroupLive.Show.{
    AppApi,
    AppDecision,
    AppHost,
    AppLive,
    AppValues,
    Components,
    CreateMenu,
    GroupSheet,
    KindMenu
  }

  @children_page_size 20
  @members_page_size 20
  @values_page_size 20
  @files_page_size 30
  # A jump to a value (a `?value=` link or a reply quote) loads this many
  # values before and after it, however far back it is.
  @values_window_older 10
  @values_window_newer 20
  # The feed holds at most this many values: a page loaded at one end drops
  # as many from the other, which load again when scrolled back to.
  @values_max_loaded 200
  # How long a page collects the values it shows before it writes the read
  # marker once (see `mark_value_read/2`); 0 (the test config) writes at once.
  @read_marker_delay_ms Application.compile_env(:potok_ide, :read_marker_delay_ms, 5_000)

  # What the browser sends is already shrunk (see `description_picture_picker`).
  @max_description_picture_size 5 * 1024 * 1024

  # The cards of the edit and create tabs (`sections/0` of each), and the
  # form fields of each card, so a save that fails opens the card with the
  # error.
  @edit_group_sections ~w(basics access home description alt_descriptions templates location danger)
  @create_group_sections ~w(basics access home description)
  @group_form_section_fields [
    {"basics", [:name, :group_picture_url]},
    {"access",
     [
       :is_public,
       :is_root_public,
       :description_for_guests,
       :has_public_chat,
       :inherits_members,
       :inherit_role_keys
     ]},
    {"home", [:home_page, :home_alt_description_id]},
    {"description", [:description_name, :description, :description_format, :uses_api]},
    {"location", [:latitude, :longitude, :pin_icon, :area, :route]}
  ]

  # Bursts of `group_updated` / unread broadcasts are coalesced into one
  # reload. 0 (the test config) applies them inline.
  @refresh_debounce_ms Application.compile_env(:potok_ide, :live_refresh_debounce_ms, 100)
  # A value fans an unread refresh out to every member online. Each page waits
  # a random part of this on top of the debounce, so a big group's members do
  # not all recount or re-render in the same instant.
  @unread_refresh_spread_ms 1_000
  # Values posted by others only add to badges, so their pages wait longer:
  # a run of posts in a big group becomes one render per page, spread over a
  # few seconds, instead of one per post from every member online at once.
  # The chat on screen does not wait: its values come as `:value_created`.
  @unread_values_spread_ms 5_000
  # A sub-group that changed reloads the list on every page showing it: on
  # the root that can be every user's, so they spread over a second too.
  @children_refresh_spread_ms 1_000
  # A change to the group itself (its settings, roles) reads the whole page
  # again, on every page open on it: they spread over two seconds. Lists of
  # members and requests, read only where they are on screen, over one.
  @group_refresh_spread_ms 2_000
  @members_refresh_spread_ms 1_000

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      current_profile={@current_profile}
      current_locale={@current_locale}
      available_locales={@available_locales}
      pending_invitations_count={@pending_invitations_count}
      pending_group_join_requests_count={@pending_group_join_requests_count}
      root_group_unread_count={@root_group_unread_count}
      unread_notices_count={@unread_notices_count}
      collapse_nav
      group_sidebar={!@group.is_root and not is_nil(@current_profile)}
    >
      <%!-- Online indicators are toggled by this rule set instead of re-rendering streamed items. --%>
      <style id="group-presence-style">
        <%= Components.presence_css(@online_profile_ids) %>
      </style>
      <%!-- Unread counts on the chat's thread links work the same way. --%>
      <style id="group-thread-unread-style">
        <%= Components.thread_unread_css(@thread_unread_counts) %>
      </style>
      <%!-- So do the numbers of polls: a vote changes these rules and no message. --%>
      <style id="group-poll-tally-style">
        <%= Components.poll_tally_css(@poll_tallies) %>
      </style>

      <%!-- On a wide screen the viewer's groups stand beside the page (`GroupSidebar`);
       a narrower one opens them in a panel from the header. --%>
      <div id="group-page" class="flex min-h-0 flex-1 xl:gap-3">
        <GroupSidebar.panel
          :if={!@group.is_root and @current_profile}
          sidebar={@sidebar}
          current_profile={@current_profile}
          group_id={@group.id}
          sheet?={@sidebar_sheet?}
          status={@pinned_status}
        />
        <GroupSidebar.sheet
          :if={!@group.is_root and @current_profile}
          open?={@sidebar_sheet?}
          sidebar={@sidebar}
          current_profile={@current_profile}
          group_id={@group.id}
          status={@pinned_status}
        />
        <div id="group-page-main" class="flex min-h-0 min-w-0 flex-1 flex-col">
          <%!-- On a phone the buttons take a row of their own under the words. --%>
          <div
            :if={@access_preview}
            id="access-preview-banner"
            role="status"
            class="mx-2 mb-2 flex flex-col gap-2 rounded-2xl border border-amber-500/40 bg-amber-500/10 px-3 py-2 sm:flex-row sm:items-center sm:gap-3"
          >
            <div class="flex min-w-0 flex-1 items-start gap-2">
              <.icon
                name="hero-eye"
                class="mt-0.5 size-4 shrink-0 text-amber-700 dark:text-amber-300"
              />
              <p class="min-w-0">
                <span class="block text-sm font-semibold">
                  {gettext("You see the group as: %{who}", who: @access_preview.label)}
                </span>
                <span class="block text-xs text-base-content/70">
                  {gettext(
                    "Only a preview: nothing changes. Your own messages and unread counts stay yours."
                  )}
                </span>
              </p>
            </div>
            <div class="flex shrink-0 items-center justify-end gap-3">
              <.link
                id="access-preview-change"
                navigate={~p"/groups/#{@group.id}/access"}
                class="text-xs font-semibold text-primary underline-offset-2 hover:underline"
              >
                {gettext("Change")}
              </.link>
              <.button
                id="access-preview-exit"
                type="button"
                phx-click="access_preview_exit"
                size="sm"
              >
                {gettext("Leave the preview")}
              </.button>
            </div>
          </div>
          <%!-- The back link, the name and the menu share a row; in a narrower header (a narrower
           screen, or the column of groups beside it) the sections take a row of their own. On phones the header is flat and the sections are
           equal columns, and neither they nor the path stay while typing. A flat header
           starts at the top of <main>, which cuts what stands above it, so the counts on
           the avatar stay inside the row. --%>
          <div
            id="group-header"
            class="fold-bars @container relative z-50 shrink-0 border-b border-base-300/70 bg-base-100/85 backdrop-blur group-bars-hidden:hidden sm:mt-1 sm:rounded-4xl sm:border sm:px-3 sm:py-1.5 sm:shadow-lg sm:shadow-primary/5"
          >
            <div class="flex flex-wrap items-center gap-x-1 px-1 sm:gap-x-2 sm:px-0">
              <button
                :if={!@group.is_root and @current_profile}
                id="group-sidebar-show"
                type="button"
                phx-click={JS.dispatch("phx:toggle-group-sidebar")}
                aria-label={gettext("Show your groups")}
                title={gettext("Show your groups")}
                class="hidden size-11 shrink-0 items-center justify-center rounded-full text-base-content/70 transition-colors duration-150 hover:bg-base-200 hover:text-base-content focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40 xl:group-sidebar-hidden:inline-flex"
              >
                <.icon name="hero-queue-list" class="size-5" />
              </button>
              <%!-- A narrower screen has no room for the column: the same opens in a panel. --%>
              <button
                :if={!@group.is_root and @current_profile}
                id="group-sidebar-sheet-show"
                type="button"
                phx-click={JS.dispatch("potok:group-sidebar-sheet")}
                aria-label={gettext("Show your groups")}
                aria-haspopup="dialog"
                title={gettext("Show your groups")}
                class="inline-flex size-11 shrink-0 items-center justify-center rounded-full text-base-content/70 transition duration-150 hover:bg-base-200 hover:text-base-content focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40 active:scale-95 cramped:size-9 xl:hidden"
              >
                <.icon name="hero-queue-list" class="size-5" />
              </button>
              <div :if={!@group.is_root and @group.parent_id} class="shrink-0">
                <%!-- Goes back like the browser does. With no page of this site
                 behind (opened from a notification, a link or a new tab) it
                 goes to the parent; a thread to the chat it was started from. --%>
                <.link
                  id="group-back-link"
                  phx-hook=".HistoryBack"
                  navigate={back_path(@group, @group_path)}
                  aria-label={gettext("Back")}
                  class="inline-flex size-11 items-center justify-center rounded-full text-base-content/70 transition-colors duration-150 hover:bg-base-200 hover:text-base-content focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40 cramped:size-9"
                >
                  <.icon name="hero-chevron-left" class="size-5" />
                </.link>
                <script :type={Phoenix.LiveView.ColocatedHook} name=".HistoryBack">
                  const hasAppPageBehind = () => {
                    // The Navigation API lists only this site's entries in this tab.
                    if (window.navigation) return window.navigation.canGoBack
                    if (window.history.length < 2) return false
                    // LiveView numbers the entries of a tab from 0, the first page.
                    if ((window.history.state?.position ?? 0) > 0) return true

                    // A full page load that this site opened in the same tab.
                    try {
                      return new URL(document.referrer).origin === window.location.origin
                    } catch (_error) {
                      return false
                    }
                  }

                  export default {
                    mounted() {
                      this.el.addEventListener("click", event => {
                        const newTab =
                          event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey

                        if (newTab || !hasAppPageBehind()) return

                        event.preventDefault()
                        // LiveView's own link handler on window ignores defaultPrevented.
                        event.stopPropagation()
                        window.history.back()
                      })
                    },
                  }
                </script>
              </div>

              <div class="min-w-0 flex-1 py-1 cramped:py-0.5">
                <div :if={!@group.is_root} class="flex items-center gap-3">
                  <Components.group_identity
                    group={@group}
                    current_profile={@current_profile}
                    avatar_size="size-9 sm:size-10"
                    badge_top="-top-1 sm:-top-2 cramped:-top-0.5"
                    text_class="text-sm sm:text-base"
                    pending_join_requests_count={@pending_join_requests_count}
                    unread_count={Map.get(@group_unread_counts, @group.id, 0)}
                    muted?={not is_nil(@group_muted_until)}
                  >
                    <:subtitle>
                      <div class="flex min-w-0 items-center gap-2 cramped:hidden">
                        <Components.group_path
                          path={@group_path}
                          group={@group}
                          current_profile={@current_profile}
                        />
                        <TagComponents.tag_chips
                          id="group-tag-list"
                          tags={@group_tags}
                          size={:sm}
                          max={3}
                          class="max-sm:hidden"
                        />
                        <TagComponents.tag_count
                          id="group-tag-count"
                          tags={@group_tags}
                          kind={:group}
                          item_id={@group.id}
                          class="shrink-0 sm:hidden"
                        />
                      </div>
                    </:subtitle>
                  </Components.group_identity>
                </div>

                <div
                  :if={@group.is_root}
                  id="group-sub-groups-kind-tabs"
                  class="inline-flex w-fit max-w-full items-center gap-0.5 rounded-full border border-base-300 bg-base-200/70 p-0.5"
                >
                  <button
                    id="group-sub-groups-kind-direct"
                    type="button"
                    phx-click="switch_sub_groups_kind"
                    phx-value-kind="direct"
                    aria-pressed={to_string(@sub_groups_kind == "direct")}
                    aria-label={gettext("Conversations")}
                    title={gettext("Conversations")}
                    class={root_kind_class(@sub_groups_kind == "direct")}
                  >
                    <.icon name="hero-users" class="size-5 shrink-0" />
                    <.count_badge
                      :if={@direct_sub_groups_unread_count > 0}
                      id="group-sub-groups-kind-direct-unread-badge"
                      count={@direct_sub_groups_unread_count}
                    />
                  </button>
                  <button
                    id="group-sub-groups-kind-other"
                    type="button"
                    phx-click="switch_sub_groups_kind"
                    phx-value-kind="other"
                    aria-pressed={to_string(@sub_groups_kind == "other")}
                    aria-label={gettext("Groups")}
                    title={gettext("Groups")}
                    class={root_kind_class(@sub_groups_kind == "other")}
                  >
                    <.icon name="hero-user-group" class="size-5 shrink-0" />
                    <.count_badge
                      :if={@other_sub_groups_unread_count > 0}
                      id="group-sub-groups-kind-other-unread-badge"
                      count={@other_sub_groups_unread_count}
                    />
                  </button>
                </div>
              </div>

              <%!-- On phones only the icon, a circle like the bell's, so it fits in
               the row next to the name; the words stay for screen readers. --%>
              <div
                :if={!@group.is_root and !@is_member and !@access.blocked?}
                id="group-join-request-callout"
                class="flex shrink-0 items-center"
              >
                <.button
                  :if={is_nil(@pending_join_request)}
                  id="group-request-access"
                  type="button"
                  phx-click="request_dialog_open"
                  phx-value-kind="join"
                  variant="soft"
                  class="max-sm:w-10 max-sm:px-0"
                >
                  <.icon name="hero-hand-raised" class="size-5 sm:hidden" />
                  <span class="max-sm:sr-only">{gettext("Request access")}</span>
                </.button>
                <div
                  :if={!is_nil(@pending_join_request)}
                  id="group-request-access-pending"
                  title={pending_request_label(@pending_join_request)}
                  class="inline-flex items-center justify-center rounded-full bg-sky-900 text-sm font-medium text-sky-50 max-sm:size-10 sm:px-3 sm:py-2"
                >
                  <.icon name="hero-clock" class="size-5 sm:hidden" />
                  <span class="max-sm:sr-only">{pending_request_label(@pending_join_request)}</span>
                </div>
              </div>

              <Components.group_tabs
                tabs={
                  header_tabs(
                    @group,
                    @is_member,
                    @active_tab,
                    %{
                      calendar?: @calendar_tab?,
                      polls?: @polls_section?,
                      notices?: @notice_state.notices?
                    },
                    {@current_group_unread_count, @sub_groups_unread_count,
                     @pending_join_requests_count}
                  )
                }
                class="@max-[70rem]:order-last @max-[70rem]:basis-full cramped:hidden"
              />

              <button
                :if={@calendar_tab? and @group.is_root}
                id="group-calendar-summary"
                type="button"
                phx-click="switch_tab"
                phx-value-tab="calendar"
                aria-label={gettext("Open calendar tab")}
                aria-current={@active_tab == "calendar" && "true"}
                class={header_shortcut_class(@active_tab == "calendar")}
              >
                <.icon name="hero-calendar-days" class="size-6 shrink-0" />
              </button>
              <button
                :if={@group.is_root}
                id="group-map-summary"
                type="button"
                phx-click="switch_tab"
                phx-value-tab="map"
                aria-label={gettext("Open the map of groups")}
                aria-current={@active_tab == "map" && "true"}
                class={header_shortcut_class(@active_tab == "map")}
              >
                <.icon name="hero-map" class="size-6 shrink-0" />
              </button>
              <button
                :if={@group.is_root and @group.is_public}
                id="group-subgroups-summary"
                type="button"
                phx-click="switch_tab"
                phx-value-tab="sub_groups"
                aria-label={gettext("Open sub-groups tab")}
                aria-current={needs_children?(@group, @active_tab) && "true"}
                class={header_shortcut_class(needs_children?(@group, @active_tab))}
              >
                <.icon name="hero-folder-open" class="size-6 shrink-0" />
                <.count_badge
                  :if={@sub_groups_unread_count > 0}
                  id="group-sub-groups-unread-badge"
                  count={@sub_groups_unread_count}
                  class="absolute right-0 top-0"
                />
              </button>
              <button
                :if={@group.parent_id == nil && @is_member}
                id="group-invite-account"
                type="button"
                phx-click="invite_account"
                aria-label={gettext("Open invite account tab")}
                class="-my-1 cursor-pointer rounded-full p-1 transition-opacity hover:opacity-85 focus:outline-none focus:ring-2 focus:ring-primary/40"
              >
                <.icon
                  name="hero-user-plus"
                  class="size-6 shrink-0 rounded-full border p-1 shadow-sm"
                />
              </button>

              <%!-- Faces of the members where there is room for them; phones have the section. --%>
              <button
                :if={@group.parent_id != nil && @is_member}
                id="group-members-stack"
                type="button"
                phx-click="switch_tab"
                phx-value-tab="members"
                aria-label={gettext("Members")}
                class="avatar-group relative hidden -space-x-6 cursor-pointer rounded-full transition hover:opacity-85 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40 sm:inline-flex"
              >
                <div :for={m <- @first3_members} class="">
                  <Components.profile_identity
                    profile={m}
                    avatar_size="size-6"
                    text_class="hidden"
                    sharing_badge_text_class="hidden"
                  />
                </div>

                <div :if={@members_count > 3} class="avatar avatar-placeholder border-3">
                  <div class="bg-neutral text-neutral-content size-5 text-xs">
                    <span>+{@members_count - length(@first3_members)}</span>
                  </div>
                </div>
              </button>

              <%!-- What the group's processes wait for the viewer to decide or fill
               in, from every tab but the one that lists it. --%>
              <button
                :if={@processes_waiting > 0 and @active_tab != "processes"}
                id="group-waiting"
                type="button"
                phx-click="switch_tab"
                phx-value-tab="processes"
                aria-label={gettext("Waiting for you: %{count}", count: @processes_waiting)}
                title={gettext("Waiting for you: %{count}", count: @processes_waiting)}
                class="inline-flex h-8 shrink-0 cursor-pointer items-center gap-1.5 rounded-full border border-amber-500/40 bg-amber-500/15 px-2.5 text-xs font-semibold text-amber-900 shadow-xs transition duration-150 hover:bg-amber-500/25 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-amber-500/50 active:scale-95 dark:text-amber-100"
              >
                <span class="relative flex size-2 shrink-0">
                  <span class="absolute inline-flex size-full animate-ping rounded-full bg-amber-400 opacity-60 motion-reduce:hidden" />
                  <span class="relative inline-flex size-2 rounded-full bg-amber-500" />
                </span>
                <span class="max-sm:hidden">{gettext("Waiting for you")}</span>
                <span id="group-waiting-count" class="tabular-nums">{@processes_waiting}</span>
              </button>

              <%!-- Following the group, for its notices: one tap follows, and a
               followed group's bell opens what can be changed. --%>
              <.icon_button
                :if={@can_follow_group? and !@notice_state.following?}
                id="group-follow-button"
                type="button"
                phx-click="notice_follow"
                icon="hero-bell"
                label={gettext("Follow the group")}
              />
              <Layouts.drop_down_menu
                :if={@can_follow_group? and @notice_state.following?}
                id="group-follow-menu"
                icon={
                  if(@notice_state.push? and @current_profile.notice_push,
                    do: "hero-bell-solid",
                    else: "hero-bell-slash"
                  )
                }
                label={gettext("You follow the group")}
              >
                <div class="flex min-w-56 flex-col gap-0.5">
                  <%!-- What is not a row keeps the rows' left edge. --%>
                  <div class="flex flex-col gap-1 px-2.5 pt-1.5 pb-1">
                    <p class="text-sm font-semibold text-base-content">
                      {gettext("You follow the group")}
                    </p>
                    <NoticeComponents.push_switch
                      id="group-follow-push"
                      checked={@notice_state.push?}
                      disabled={!@current_profile.notice_push}
                      label={gettext("Push notifications")}
                      phx-click="notice_follow_push"
                      phx-value-push={to_string(!@notice_state.push?)}
                    />
                    <NoticeComponents.push_off_note
                      :if={!@current_profile.notice_push}
                      id="group-follow-push-off"
                    />
                  </div>
                  <div class="mx-2 my-1 border-t border-base-300/70" aria-hidden="true"></div>
                  <Components.group_tab_button
                    id="group-follow-notices"
                    tab="notices"
                    active_tab={@active_tab}
                    label={gettext("Notices")}
                    icon="hero-bell-alert"
                  />
                  <.menu_item
                    id="group-unfollow"
                    icon="hero-bell-slash"
                    label={gettext("Stop following")}
                    data-dropdown-close
                    phx-click="notice_unfollow"
                  />
                </div>
              </Layouts.drop_down_menu>

              <.icon_button
                :if={ValueSearch.available?(@group, @active_tab, @access)}
                id="group-search-messages"
                type="button"
                phx-click="value_search_open"
                icon="hero-magnifying-glass"
                label={gettext("Search messages")}
              />

              <%!-- Drawn when first opened: a page sends all of itself when it
                   joins, and this menu was most of its header. --%>
              <Layouts.drop_down_menu
                id="group-actions-menu"
                icon="hero-ellipsis-horizontal"
                open_event={if(!@group_menu_open?, do: "group_menu_open")}
              >
                <GroupMenu.loading :if={!@group_menu_open?} id="group-actions-menu-loading" />
                <GroupMenu.items
                  :if={@group_menu_open?}
                  group={@group}
                  access={@access}
                  active_tab={@active_tab}
                  mute={GroupMenu.mute_state(@group, @is_member, @group_muted_until)}
                  pin={GroupMenu.pin_state(@group, @current_profile, @group_pinned?)}
                >
                  <%!-- The root has no bar of sections. --%>
                  <Components.group_tab_button
                    :if={@group.is_root and @calendar_tab?}
                    id="group-tab-calendar"
                    tab="calendar"
                    active_tab={@active_tab}
                    label={gettext("My calendar")}
                    icon="hero-calendar-days"
                  />
                  <Components.group_tab_button
                    :if={@group.is_root}
                    id="group-tab-map"
                    tab="map"
                    active_tab={@active_tab}
                    label={gettext("Map of groups")}
                    icon="hero-map"
                  />
                  <%!-- Sections come with a group's first poll; this leads to starting one. --%>
                  <Components.group_tab_button
                    :if={@is_member and !@group.is_direct}
                    id="group-tab-polls"
                    tab="polls"
                    active_tab={@active_tab}
                    label={
                      if(@group.is_root,
                        do: dgettext("polls", "My polls"),
                        else: dgettext("polls", "Polls")
                      )
                    }
                    icon="hero-chart-bar"
                  />
                  <Components.group_tab_button
                    :if={@processes_tab?}
                    id="group-tab-processes"
                    tab="processes"
                    active_tab={@active_tab}
                    label={gettext("Processes")}
                    icon="hero-arrow-path-rounded-square"
                    badge={@processes_waiting}
                    badge_id="group-tab-processes-waiting"
                  />
                  <Components.group_tab_button
                    :if={@group.is_root}
                    id="group-tab-sub-groups"
                    tab="sub_groups"
                    active_tab={@active_tab}
                    label={gettext("Sub-groups")}
                    icon="hero-folder-open"
                  />
                </GroupMenu.items>
              </Layouts.drop_down_menu>
            </div>

            <%!-- Folds the top bar and this header away, so the content has the
             whole screen (`group-bars-hidden:`, kept per device by root.html.heex).
             It hangs from the middle of the lower edge, on every width, below
             the sections a phone puts in the header's last row. --%>
            <button
              id="group-bars-hide"
              type="button"
              phx-click={JS.dispatch("phx:toggle-group-bars")}
              aria-label={gettext("Hide the top bars")}
              title={gettext("Hide the top bars")}
              class={["absolute left-1/2 top-full -translate-x-1/2", group_bars_tab_class()]}
            >
              <.icon name="hero-chevron-up" class="size-4" />
            </button>
          </div>

          <%!-- While the bars are folded away, the same tab hangs from the top
           and brings them back. It stands where the header stood, under the
           banner of a preview, and takes no height. --%>
          <div class="relative z-50 hidden h-0 shrink-0 group-bars-hidden:block">
            <button
              id="group-bars-show"
              type="button"
              phx-click={JS.dispatch("phx:toggle-group-bars")}
              aria-label={gettext("Show the top bars")}
              title={gettext("Show the top bars")}
              class={["absolute left-1/2 top-0 -translate-x-1/2", group_bars_tab_class()]}
            >
              <.icon name="hero-chevron-down" class="size-4" />
            </button>
          </div>

          <%!-- The root's own pages lead back to its overview from here. --%>
          <Components.group_path
            :if={@group.is_root and !needs_children?(@group, @active_tab)}
            path={@group_path}
            group={@group}
            current_profile={@current_profile}
            class="shrink-0 px-4 py-2 text-sm fold-bars group-bars-hidden:hidden"
          />

          <div class="flex min-h-0 flex-1 flex-col overflow-clip">
            <%!-- The first HTML only carries the header; the panel arrives once the socket connects. --%>
            <div
              :if={!@loaded?}
              id="group-panel-loading"
              aria-busy="true"
              class="flex min-h-0 flex-1 flex-col gap-3 p-2"
            >
              <span class="sr-only">{gettext("Loading…")}</span>
              <div :for={_row <- 1..4} class="h-14 animate-pulse rounded-3xl bg-base-200/70" />
            </div>

            <div :if={@loaded?} class="flex min-h-0 flex-1 flex-col gap-2">
              <SubGroupsTab.panel
                :if={
                  @active_tab == "sub_groups" or (@group.parent_id == nil and @active_tab == "values")
                }
                group={@group}
                current_profile={@current_profile}
                children={@streams.children}
                pagination={@children_pagination}
                pending_join_request_counts={@child_pending_join_request_counts}
                unread_counts={@group_unread_counts}
                muted_unread_counts={@group_muted_unread_counts}
                muted_group_ids={@muted_group_ids}
                waiting_counts={@group_waiting_counts}
                time_zone={@calendar_time_zone}
                is_member={@is_member}
                can_create_subgroups={Access.can?(@access, :create_subgroups)}
                sub_groups_kind={@sub_groups_kind}
                direct_sub_groups_unread_count={@direct_sub_groups_unread_count}
                other_sub_groups_unread_count={@other_sub_groups_unread_count}
                children_search_query={@children_search_query}
                children_preset={@children_preset}
                children_relation={@children_relation}
                show_thread_sub_groups={@show_thread_sub_groups}
                thread_sub_groups_count={@thread_sub_groups_count}
                thread_sub_groups_unread_count={@thread_sub_groups_unread_count}
                show_public_sub_groups={@show_public_sub_groups}
                sub_groups_view={@sub_groups_view}
                parent={
                  parent_sub_groups(
                    @group,
                    @group_path,
                    [sub_groups_view: @sub_groups_view, relation: @children_relation],
                    @current_profile
                  )
                }
                tree={@sub_group_tree}
                row_menu={@group_row_menu}
              >
                <:before_list :if={
                  @group.is_root and @sub_groups_kind != "direct" and @root_pins not in [nil, []] and
                    String.trim(@children_search_query) == ""
                }>
                  <PinnedStrip.strip
                    pins={@root_pins}
                    unread_counts={@group_unread_counts}
                    muted_unread_counts={@group_muted_unread_counts}
                    muted_group_ids={@muted_group_ids}
                    waiting_counts={@group_waiting_counts}
                    status={@pinned_status}
                  />
                </:before_list>
              </SubGroupsTab.panel>
              <MembersTab.panel
                :if={@active_tab == "members"}
                members={@streams.members}
                processes={@group_processes}
                pagination={@members_pagination}
                role_filter={@members_role}
                current_profile={@current_profile}
                group={@group}
                access={@access}
                join_requests={@pending_join_requests}
                role_requests={@role_requests}
                pending_join_requests_count={@pending_join_requests_count}
                blocks={@group_blocks}
              />
              <ValuesTab.panel
                :if={
                  @active_tab == "values" and @group.parent_id != nil and
                    Access.can_read_chat?(@access, @group)
                }
                values={@streams.values}
                has_more={@values_has_more?}
                has_newer={@values_has_newer?}
                group={@group}
                current_profile={@current_profile}
                editing_value_id={@editing_value && @editing_value.id}
                editing_value={@editing_value}
                edit_value_form={@edit_value_form}
                new_value_form={@new_value_form}
                replying_to_value={@replying_to_value}
                schedule_at={@schedule_at}
                scheduled_values={@scheduled_values}
                time_zone={@calendar_time_zone}
                thread_origin={@thread_origin}
                focus_value_id={@focus_value_id}
                unread_divider={@unread_divider}
                is_member={@is_member}
                access={@access}
                direct_blocked_id={@direct_blocked_id}
                attachments={@uploads.attachments}
                can_attach={can_attach?(@access)}
                keyboard_media={
                  if(can_send_keyboard_media?(@current_profile, @group, @access),
                    do: @uploads.keyboard_media
                  )
                }
                share_id={@share_id}
              />
              <FilesTab.panel
                :if={@active_tab == "files"}
                group={@group}
                files={@streams.files}
                files_view={@files_view}
                files_count={@files_loaded_count}
                search_query={@files_search_query}
                kind={@files_kind}
                has_more={@files_has_more?}
                tree={@file_tree}
                tree_truncated={@file_tree_truncated?}
              />
              <RootMapTab.panel
                :if={@active_tab == "map"}
                filters={@root_map_filters}
                show_public={@show_public_sub_groups}
                extent={@root_map_extent}
                empty_closed={@root_map_empty_closed?}
                total={@root_map_total}
                truncated={@root_map_truncated?}
                spot={@root_map_spot}
                error={@root_map_error?}
                range_form={@root_map_range_form}
                layers={@root_map_layers}
                here={@root_map_here}
                area_options={@root_map_area_options || []}
                area_query={@root_map_area_query}
                area_chosen={@root_map_area_chosen}
                focus={@root_map_focus}
                focus_card={@root_map_focus_card?}
                time_zone={@calendar_time_zone}
              />
              <CalendarTab.panel
                :if={@active_tab == "calendar"}
                group={@group}
                current_profile={@current_profile}
                access={@access}
                time_zone={@calendar_time_zone}
                month={@calendar_month}
                mode={@calendar_mode}
                weeks={@calendar_weeks}
                by_day={@calendar_by_day}
                occurrences={@streams.calendar_occurrences}
                occurrences_empty={@calendar_occurrences_empty?}
                selected_date={@calendar_selected_date}
                include_subgroups={@calendar_include_subgroups?}
                show_groups={@calendar_show_groups?}
                show_public={@calendar_show_public?}
                event={@calendar_event}
                occurrence={@calendar_occurrence}
                occurrence_cancelled={@calendar_occurrence_cancelled?}
                summary={@calendar_summary}
                can_manage={@calendar_can_manage?}
                event_member={@calendar_event_member?}
                my_reminders={@calendar_my_reminders}
                form={@calendar_form}
                form_values={@calendar_form_values}
                announce={@calendar_announce?}
                notify={@calendar_notify?}
                place_group={@calendar_place_group}
                place_map={@calendar_place_map?}
                place_center={@calendar_place_center}
                place_options={@calendar_place_options}
                place_query={@calendar_place_query}
                place_mode={@calendar_place_mode}
                place_start={@calendar_place_start}
                event_place={@calendar_event_place}
                event_map_path={@calendar_event_map_path}
              />
              <PollsTab.panel
                :if={@active_tab == "polls"}
                group={@group}
                access={@access}
                status={@polls_status}
                rows={@streams.polls}
                empty={@polls_empty?}
                more={@polls_more?}
                detail={@polls_detail}
                include_subgroups={@polls_include_subgroups?}
                show_groups={@polls_show_groups?}
                show_public={@polls_show_public?}
              />
              <ProcessesTab.panel
                :if={@active_tab == "processes"}
                group={@group}
                access={@access}
                current_profile={@current_profile}
                apps={@processes_apps}
                tasks={@processes_tasks}
                fields={@processes_fields}
                entities={@processes_entities}
                entity={@processes_entity}
                can_draw?={@processes_can_draw?}
                editor={@process_editor}
                editor_form={@process_editor_form}
                editor_meta={@process_editor_meta}
              />
              <NoticesTab.panel
                :if={@active_tab == "notices"}
                group={@group}
                access={@access}
                current_profile={@current_profile}
                state={@notice_state}
                can_follow={@can_follow_group?}
                can_send={@can_send_notices?}
                form={@notice_form}
                notices={@streams.group_notices}
                empty={@notices_empty?}
                more={@notices_more?}
                focus_id={@notice_focus_id}
              />
              <GroupDescriptionTab.panel
                :if={
                  @active_tab == "group_home" or
                    (@active_tab == "values" and @group.parent_id != nil and
                       !Access.can_read_chat?(@access, @group))
                }
                group={@group}
                current_profile={@current_profile}
                is_member={@is_member}
                viewer_roles={Enum.join(@access.role_keys, ",")}
                pending_join_request={@pending_join_request}
                alt_descriptions={@visible_alt_descriptions}
                active_alt_description={@active_alt_description}
                can_edit={Access.can?(@access, :edit_group) and !@group.is_root}
                reactions={@group_reactions}
                can_react={@can_react_to_group}
                app_upload={if(@current_profile, do: @uploads.app_file)}
                host="page"
                location={@group_location}
                preview={@access_preview != nil}
              />
              <CreateGroupTab.panel
                :if={Access.can?(@access, :create_subgroups) and @active_tab == "create_group"}
                section={@create_group_section}
                new_group_form={@new_group_form}
                format_options={@format_options}
                home_page_options={@home_page_options}
                value_parent_options={@value_parent_options}
                group={@group}
                inherit_roles={own_inheritable_roles(@access)}
              />
              <EditGroupTab.panel
                :if={Access.can?(@access, :edit_group) and @active_tab == "edit_group"}
                edit_group_form={@edit_group_form}
                link_card={@link_card}
                location_mode={location_mode(@edit_group_form, @edit_group_location_mode)}
                location_within={@edit_group_location_within}
                shape_error={@edit_group_shape_error}
                dirty={edit_group_dirty?(@edit_group_form)}
                section={@edit_group_section}
                inherits_members_option={@inherits_members_option?}
                inherit_roles={@inherit_role_options}
                can_delete_group={@access.admin?}
                description_details_open={@description_details_open}
                format_options={@format_options}
                home_page_options={@home_page_options}
                group={@group}
                alt_descriptions={@alt_descriptions}
                alt_description_form={@alt_description_form}
                editing_alt_description={@editing_alt_description}
                roles={if(@access.manifest, do: @access.manifest.roles, else: [])}
                max_alt_descriptions={Social.max_alt_descriptions()}
                template_list={@template_list}
                template_catalog={@template_catalog}
                own_templates={@own_templates}
                inherited_templates={@inherited_templates}
                template_form={@template_form}
                template_editing={@template_editing}
                template_rows={@template_rows}
                template_preview={@template_preview}
                picture_upload={
                  if(can_post_description_picture?(@group, @access), do: @uploads.description_picture)
                }
                video_upload={
                  if(can_post_description_picture?(@group, @access), do: @uploads.description_video)
                }
                everyone_can_post={Access.everyone_can?(@access, :post_values)}
                elections={elections_option(@group, @access)}
                join_rule={join_rule_option(@group, @access)}
              />
              <InviteProfileTab.panel
                :if={Access.can?(@access, :invite_members) and @active_tab == "invite_profile"}
                invite_form={@invite_form}
                invite_form_version={@invite_form_version}
                invite_profile_suggestions={@invite_profile_suggestions}
                group={@group}
              />
              <RolesTab.panel
                :if={@is_member and !@group.is_direct and @active_tab == "roles"}
                group={@group}
                access={@access}
                manifest_owner={@manifest_owner}
                new_role_form={@new_role_form}
                role_member_counts={@role_member_counts}
                members_count={@members_count}
              />
              <AccessTab.panel
                :if={@active_tab == "access"}
                group={@group}
                access={@access}
                current_profile={@current_profile}
                overview={@access_overview}
                view={@access_view}
              />
              <HistoryTab.panel
                :if={@active_tab == "history"}
                group={@group}
                access={@access}
                history={@history}
                at={@history_at}
                entries={@streams.history_entries}
              />
            </div>
          </div>
        </div>
      </div>

      <MediaViewer.viewer />
      <TagComponents.tag_editor editor={@tag_editor} />
      <CreateMenu.menu menu={@group_create_menu} />
      <KindMenu.dialog menu={@group_kind_menu} />
      <PollForm.dialog state={@poll_form} />
      <Scheduling.time_dialog form={@schedule_form} time_zone={@calendar_time_zone} />
      <Scheduling.list_dialog
        list={@scheduled_list}
        scheduled={@scheduled_values}
        time_zone={@calendar_time_zone}
      />
      <RequestDialogs.ask_dialog state={@request_dialog} />
      <RequestDialogs.decide_dialog
        state={@decision_dialog}
        current_profile={@current_profile}
        card={:dialog}
      />
      <ProfileCard.dialog card={@profile_card} />
      <ReportDialog.dialog report={@report_dialog} />
      <GroupDeletionDialog.dialog state={@group_deletion} />
      <HistoryTab.dialog open={@history_open} manifest={@access.manifest} />
      <ProcessForm.dialog state={@process_form} />
      <AppDecision.dialog state={@app_decision} />
      <ProcessesTab.start_dialog start={@processes_start} />
      <ProcessesTab.runs_dialog state={@processes_runs} manage?={@processes_can_draw?} />
      <ValueSearch.dialog
        state={@value_search}
        results={@streams.value_search_results}
        group={@group}
        member={@is_member}
        time_zone={@calendar_time_zone}
      />
      <PollCard.dialog view={@poll_dialog} />
      <GroupSheet.dialog
        :if={@group_sheet}
        sheet={@group_sheet}
        socket={@socket}
        session={group_sheet_session(assigns)}
      />
    </Layouts.app>
    """
  end

  @impl true
  def mount(%{"id" => id} = params, _session, socket) do
    current_profile = socket.assigns.current_profile
    group = Social.get_group!(id)

    # Opening a thread takes a member of its group in (`Social.join_thread/2`),
    # before its access is read: in a private group a thread is closed to
    # those who are not in it.
    :ok = if current_profile, do: Social.join_thread(current_profile, group), else: :ok

    access = Social.get_group_access(current_profile, group)
    is_member = access.member?
    # An admin may look at the page as others would (`AccessPreview`): the
    # tabs follow the access shown, whether the page opens follows their own.
    preview = AccessPreview.parse(params["as"], group, access)
    shown_access = if preview, do: AccessPreview.access(preview, access.manifest), else: access
    active_tab = normalize_active_tab(Map.get(params, "tab"), group, shown_access)
    sub_groups_kind = normalize_sub_groups_kind(Map.get(params, "sub_groups_kind"), group)

    cond do
      path = public_event_path(params, access, active_tab, current_profile) ->
        {:ok, push_navigate(socket, to: path)}

      can_view_group?(group, is_member) ->
        if connected?(socket) do
          Social.subscribe_group(group)
          AppData.subscribe(group)
        end

        {:ok,
         socket
         |> stream_configure(:children, dom_id: &"child-group-#{&1.id}")
         |> stream_configure(:members, dom_id: &"member-#{&1.id}")
         |> stream_configure(:values, dom_id: &"value-#{&1.id}")
         |> stream_configure(:files, dom_id: &"file-#{&1.id}")
         |> assign(:children_pagination, default_pagination(@children_page_size))
         |> assign(:members_pagination, default_pagination(@members_page_size))
         # Read here, as the tab's first load comes before `handle_params`.
         |> assign(:members_role, members_role_param(params["role"], active_tab, access))
         |> assign(:access_overview, nil)
         |> assign(:access_view, :self)
         |> assign(:access_preview, preview && AccessPreview.state(preview, access.manifest))
         |> guard_preview()
         |> assign(:values_has_more?, false)
         |> assign(:values_has_newer?, false)
         |> assign(:oldest_value_id, nil)
         |> assign(:newest_value_id, nil)
         |> assign(:loaded_value_ids, MapSet.new())
         |> assign(:focus_value_id, parse_focus_value_id(Map.get(params, "value")))
         |> assign(:unread_divider, nil)
         |> ValueSearch.init()
         # Empty until the list loads: the tab may open on the folders.
         |> stream(:files, [])
         |> assign(:files_view, connect_files_view(socket))
         |> assign(:files_search_query, "")
         |> assign(:files_kind, nil)
         |> assign(:files_has_more?, false)
         |> assign(:files_loaded_count, 0)
         |> assign(:oldest_file_id, nil)
         |> assign(:file_tree, nil)
         |> assign(:file_tree_truncated?, false)
         |> allow_attachments_upload()
         |> allow_description_picture_upload()
         |> allow_description_video_upload()
         |> allow_keyboard_media_upload()
         |> AppHost.allow("page")
         |> assign(:template_list, nil)
         |> assign(:group_row_menu, nil)
         |> assign(:group_menu_open?, false)
         |> GroupSidebar.init()
         |> assign(:muted_group_ids, MapSet.new())
         |> assign(:group_muted_until, nil)
         |> assign(:group_pinned?, false)
         |> assign(:group_muted_unread_counts, %{})
         |> assign(:loaded_children, [])
         |> assign(:unloaded_shortcut_targets, [])
         # What waits for the next refresh is kept out of the assigns: no
         # template reads it, and a change of an assign draws the page again,
         # which every broadcast in a busy group would do for nothing.
         |> put_private(:pending_refresh, MapSet.new())
         |> put_private(:refresh_due_at, nil)
         |> assign(:unread_overview, nil)
         |> put_private(:pending_unread_values, [])
         |> put_private(:child_preview_ids, MapSet.new())
         |> assign(:app_api_bucket, AppApi.new_bucket())
         |> assign(:child_pending_join_request_counts, %{})
         |> assign(:group_unread_counts, %{})
         |> assign(:current_group_unread_count, 0)
         |> assign(:sub_groups_unread_count, 0)
         |> assign(:direct_sub_groups_unread_count, 0)
         |> assign(:other_sub_groups_unread_count, 0)
         |> assign(:thread_unread_counts, %{})
         |> assign(:thread_sub_groups_unread_count, 0)
         |> assign(:group_waiting_counts, %{})
         |> assign(:children_search_query, "")
         |> assign(:children_preset, nil)
         # Read here, as the tab's first load comes before `handle_params`:
         # a list loaded without it would keep its rows in the stream.
         |> assign(
           :children_relation,
           route_relation(params, group, active_tab, sub_groups_kind, nil)
         )
         |> assign(:children_news_extra, nil)
         |> assign(:children_news_ids, nil)
         |> assign(:show_thread_sub_groups, connect_show_threads?(socket))
         |> assign(:show_public_sub_groups, connect_show_public_groups?(socket))
         |> assign(:thread_sub_groups_count, 0)
         |> assign(:sub_groups_kind, sub_groups_kind)
         |> assign(
           :sub_groups_view,
           normalize_sub_groups_view(Map.get(params, "view"), sub_groups_kind)
         )
         |> assign(:sub_group_tree, nil)
         |> assign(:root_pins, nil)
         |> assign(:pinned_status, nil)
         |> assign(:members_count, 0)
         |> assign(:first3_members, [])
         |> assign(:online_profile_ids, MapSet.new())
         |> assign(:presence_watched, MapSet.new())
         |> assign(:presence_profile_id, nil)
         |> assign(:description_param, Map.get(params, "d"))
         |> assign(:alt_descriptions, [])
         |> TemplatesState.init()
         |> assign(:visible_alt_descriptions, [])
         |> assign(:active_alt_description, nil)
         |> assign(:alt_description_form, nil)
         |> assign(:editing_alt_description, nil)
         |> assign_access(access, group)
         |> assign(:group, group)
         |> assign(:active_tab, active_tab)
         |> assign(:manifest_owner, nil)
         |> assign(:new_role_form, nil)
         |> assign(:role_member_counts, %{})
         |> assign(:group_processes, [])
         |> assign(:editing_value, nil)
         |> assign(:edit_value_form, nil)
         |> assign(:replying_to_value, nil)
         |> assign(:thread_origin, nil)
         |> assign(:format_options, [{gettext("Markdown"), :markdown}, {gettext("HTML"), :html}])
         |> assign(:home_page_options, home_page_options())
         |> assign(:value_parent_options, [])
         |> assign(:new_value_form, nil)
         |> assign(:new_group_form, nil)
         |> assign_tab_forms(active_tab)
         |> assign(:edit_group_form, edit_group_form(group, active_tab))
         |> assign(:group_location, nil)
         |> assign(:map_place_focus, nil)
         |> reset_location_draft(false)
         |> assign(:link_card, link_card(group, active_tab))
         |> assign(:edit_group_section, opening_edit_section(params))
         |> assign(:create_group_section, "basics")
         |> assign_inherits_members_option(active_tab == "edit_group")
         |> assign(:description_details_open, true)
         |> assign(:invite_form, empty_invite_form())
         |> assign(:invite_form_version, 0)
         |> assign(:invite_profile_suggestions, [])
         |> assign(:pending_join_request, nil)
         |> assign(:pending_join_requests, [])
         |> assign(:role_requests, [])
         |> assign(:pending_join_requests_count, 0)
         |> assign(:request_dialog, nil)
         |> assign(:decision_dialog, nil)
         |> assign(:profile_card, nil)
         |> assign(:report_dialog, nil)
         |> GroupDeletionDialog.init()
         |> assign(:group_tags, [])
         |> assign(:group_reactions, [])
         |> assign(:can_react_to_group, false)
         |> TagEditor.init()
         |> CreateMenu.init()
         |> assign(:group_kind_menu, nil)
         |> CalendarState.init(params)
         |> RootMapState.init()
         |> PollForm.init()
         |> Scheduling.init()
         |> ProcessForm.init()
         |> AppDecision.init()
         |> PollsState.init(params)
         |> NoticesState.init(params)
         |> ProcessesState.init(params)
         |> HistoryState.init(params)
         |> GroupSheet.init()
         |> load_group_data(group, active_tab)
         |> sync_group_presence()}

      true ->
        {:ok,
         socket
         |> put_flash(:error, gettext("You do not have access to that group."))
         |> push_navigate(to: ~p"/groups")}
    end
  end

  @impl true
  def handle_params(params, uri, socket) do
    # A new tab or app puts the page in or out of an app's live room.
    {:noreply, socket} = handle_route(params, uri, socket)

    {:noreply,
     socket
     |> assign_map_place_focus(params)
     |> AppLive.sync()}
  end

  # A link from a place's page opens the map of its parent on it (`?place=`):
  # the map app reads the place from `map_config`, frames it and marks its pin.
  # Only a map of Potok's newest build reads it, for a viewer signed in who sees
  # the place as a direct sub-group with a place; anything else leaves the map
  # as it was.
  defp assign_map_place_focus(socket, params) do
    place_param = Map.get(params, "place")

    if is_nil(place_param) and is_nil(socket.assigns[:map_place_focus]) do
      socket
    else
      focus = map_place_focus(socket, place_param)

      if focus == socket.assigns[:map_place_focus],
        do: socket,
        else: assign(socket, :map_place_focus, focus)
    end
  end

  defp map_place_focus(%{assigns: assigns}, place_param) do
    with %Group{} = group <- assigns.group,
         true <- group.uses_api == true,
         {:current, "potok-mapa"} <- AppBuilds.status(group.description),
         %Profile{} = profile <- assigns.current_profile,
         id when is_integer(id) <- parse_map_place_id(place_param),
         %Group{} = child <- GroupPlaces.child_with_place(profile, group, id) do
      shape = GroupPlaces.shape(child)

      %{id: child.id, lat: child.latitude, lng: child.longitude, shape: place_shape(shape)}
      |> Map.merge(place_bbox(child, shape))
    else
      _other -> nil
    end
  end

  defp parse_map_place_id(param) do
    case Integer.parse(to_string(param)) do
      {id, ""} when id > 0 -> id
      _invalid -> nil
    end
  end

  defp place_shape(:point), do: "point"
  defp place_shape(:area), do: "area"
  defp place_shape(:route), do: "route"

  defp place_bbox(%Group{} = group, :area), do: %{bbox: GroupAreas.bbox(group)}
  defp place_bbox(%Group{} = group, :route), do: %{bbox: GroupRoutes.bbox(group)}
  defp place_bbox(_group, :point), do: %{}

  defp handle_route(params, uri, socket) do
    asked = params["as"]

    case socket.assigns.access_preview do
      # Another `as` is another preview: the page mounts anew for it. Links
      # within the page drop `as` and keep the one it has.
      %{param: param} when is_binary(asked) and asked != param ->
        %URI{path: path, query: query} = URI.parse(uri)
        {:noreply, push_navigate(socket, to: if(query, do: path <> "?" <> query, else: path))}

      %{} ->
        route_params(params, uri, socket)

      nil ->
        # A link from the Requests page opens a form that waits for the viewer.
        {:noreply, socket} = route_params(params, uri, socket)
        {:noreply, ProcessForm.open_from_params(socket, params)}
    end
  end

  defp route_params(params, _uri, socket) do
    active_tab =
      normalize_active_tab(Map.get(params, "tab"), socket.assigns.group, socket.assigns.access)

    sub_groups_kind =
      normalize_sub_groups_kind(Map.get(params, "sub_groups_kind"), socket.assigns.group)

    sub_groups_view = normalize_sub_groups_view(Map.get(params, "view"), sub_groups_kind)

    relation =
      route_relation(
        params,
        socket.assigns.group,
        active_tab,
        sub_groups_kind,
        socket.assigns.children_relation
      )

    description_param = Map.get(params, "d")
    members_role = members_role_param(Map.get(params, "role"), active_tab, socket.assigns.access)
    socket = assign(socket, :share_id, parse_share_id(Map.get(params, "share")))

    cond do
      active_tab != socket.assigns.active_tab or
          sub_groups_kind != socket.assigns.sub_groups_kind ->
        {:noreply,
         socket
         |> assign(:description_param, description_param)
         |> assign(:active_tab, active_tab)
         |> assign(:focus_value_id, nil)
         |> assign(:values_has_newer?, false)
         |> forget_unread_start()
         |> assign(:value_search, nil)
         |> assign(:sub_groups_kind, sub_groups_kind)
         |> assign(:sub_groups_view, sub_groups_view)
         |> put_children_relation(relation)
         |> assign(:children_pagination, default_pagination(@children_page_size))
         |> put_members_role(members_role)
         |> maybe_reload_edit_group_form(active_tab)
         |> assign_tab_forms(active_tab)
         |> assign_new_tab_section(active_tab)
         |> CalendarState.assign_params(params)
         |> PollsState.assign_params(params)
         |> ProcessesState.assign_params(params)
         |> NoticesState.assign_params(params)
         |> RootMapState.assign_params(params)
         |> HistoryState.assign_params(params)
         |> load_group_data(socket.assigns.group, active_tab)}

      active_tab == "history" and HistoryState.params_changed?(socket, params) ->
        {:noreply, HistoryState.handle_params(socket, params)}

      active_tab == "calendar" and CalendarState.params_changed?(socket, params) ->
        {:noreply, CalendarState.handle_params(socket, params)}

      active_tab == "polls" and PollsState.params_changed?(socket, params) ->
        {:noreply, PollsState.handle_params(socket, params)}

      active_tab == "processes" and ProcessesState.params_changed?(socket, params) ->
        {:noreply, ProcessesState.handle_params(socket, params)}

      active_tab == "map" and RootMapState.params_changed?(socket, params) ->
        {:noreply, RootMapState.handle_params(socket, params)}

      active_tab == "members" and members_role != socket.assigns.members_role ->
        {:noreply,
         socket
         |> put_members_role(members_role)
         |> maybe_load_members(socket.assigns.group, active_tab)}

      sub_groups_view != socket.assigns.sub_groups_view or
          relation != socket.assigns.children_relation ->
        {:noreply,
         socket
         |> assign(:sub_groups_view, sub_groups_view)
         |> put_children_relation(relation)
         |> assign(:children_pagination, default_pagination(@children_page_size))
         |> reload_children()}

      description_param != socket.assigns.description_param ->
        {:noreply,
         socket
         |> assign(:description_param, description_param)
         |> put_active_alt_description()}

      true ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_event("value_search_" <> _ = event, params, socket),
    do: ValueSearch.handle_event(event, params, socket)

  def handle_event("calendar_" <> _ = event, params, socket),
    do: CalendarState.handle_event(event, params, socket)

  def handle_event("poll_form_" <> _ = event, params, socket),
    do: PollForm.handle_event(event, params, socket)

  def handle_event("schedule_" <> _ = event, params, socket),
    do: Scheduling.handle_event(event, params, socket)

  def handle_event("root_map_" <> _ = event, params, socket),
    do: RootMapState.handle_event(event, params, socket)

  def handle_event("group_sheet_close", _params, socket),
    do: {:noreply, GroupSheet.close(socket)}

  def handle_event("poll" <> _ = event, params, socket),
    do: PollsState.handle_event(event, params, socket)

  def handle_event("tag_editor_" <> _ = event, params, socket),
    do: TagEditor.handle_event(event, params, socket)

  def handle_event("group_create_menu_" <> _ = event, params, socket),
    do: CreateMenu.handle_event(event, params, socket)

  def handle_event("notice_" <> _ = event, params, socket),
    do: NoticesState.handle_event(event, params, socket)

  def handle_event("processes_" <> _ = event, params, socket),
    do: ProcessesState.handle_event(event, params, socket)

  def handle_event("process_form_" <> _ = event, params, socket),
    do: ProcessForm.handle_event(event, params, socket)

  def handle_event("app_decision_" <> _ = event, params, socket),
    do: AppDecision.handle_event(event, params, socket)

  def handle_event("process_editor_" <> _ = event, params, socket),
    do: ProcessEditorState.handle_event(event, params, socket)

  def handle_event("history_" <> _ = event, params, socket),
    do: HistoryState.handle_event(event, params, socket)

  def handle_event("group_deletion_" <> _ = event, params, socket),
    do: GroupDeletionDialog.handle_event(event, params, socket)

  def handle_event("group_template_" <> _ = event, params, socket) do
    if Access.can?(socket.assigns.access, :edit_group),
      do: TemplatesState.handle_event(event, params, socket),
      else: {:noreply, socket}
  end

  def handle_event("validate_value", %{"value" => attrs}, socket) do
    current_profile = socket.assigns.current_profile
    group = socket.assigns.group

    attrs =
      attrs
      |> Map.put_new("creator_id", current_profile.id)
      |> Map.put_new("group_id", group.id)

    changeset =
      %Value{}
      |> Value.changeset_for_update(attrs)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, :new_value_form, to_form(changeset))}
  end

  def handle_event("create_value", %{"value" => attrs}, socket) do
    group = socket.assigns.group

    if not Access.can_read_chat?(socket.assigns.access, group) do
      {:noreply,
       put_flash(socket, :error, gettext("You must be a group member to post messages."))}
    else
      # The chat composer only posts chat values, in Markdown; app data goes
      # through `app_api`, and html is for the messages processes write.
      # The replied-to value comes from the server-side reply state, never the form.
      attrs =
        attrs
        |> Map.drop(["is_data", "data", "parent_id", "content_format"])
        |> maybe_put_reply_parent(socket.assigns.replying_to_value)

      with :ok <- Scheduling.still_ahead(socket),
           {:ok, attachments} <- consume_attachments(socket),
           {:ok, posted} <- post_or_drop_files(socket, attrs, attachments) do
        socket =
          socket
          |> assign(:active_tab, "values")
          |> assign(:replying_to_value, nil)
          |> assign(:new_value_form, empty_new_value_form())
          |> push_event("value_composer_reset", %{})
          |> apply_posted(posted)

        {:noreply, socket}
      else
        {:error, %Ecto.Changeset{data: %ScheduledValue{}}} ->
          {:noreply, put_flash(socket, :error, gettext("Could not create message."))}

        {:error, %Ecto.Changeset{} = changeset} ->
          {:noreply, assign(socket, :new_value_form, to_form(changeset))}

        {:error, :not_permitted} ->
          {:noreply, put_flash(socket, :error, access_error_message(:not_permitted))}

        {:error, :too_many_attachments} ->
          {:noreply,
           put_flash(
             socket,
             :error,
             gettext("Attach at most %{count} files.", count: Storage.max_files())
           )}

        {:error, :too_many_values} ->
          {:noreply, put_flash(socket, :error, too_many_values_message())}

        {:error, message} when is_binary(message) ->
          {:noreply, put_flash(socket, :error, message)}

        {:error, reason} ->
          text = Scheduling.error_text(reason) || gettext("Could not create message.")
          {:noreply, put_flash(socket, :error, text)}
      end
    end
  end

  # A picture for a template's field starts uploading as soon as it is picked.
  def handle_event("validate_description_picture", _params, socket), do: {:noreply, socket}

  def handle_event("validate_description_video", _params, socket) do
    rejected = Enum.reject(socket.assigns.uploads.description_video.entries, & &1.valid?)

    if rejected == [] do
      {:noreply, socket}
    else
      socket = Enum.reduce(rejected, socket, &cancel_upload(&2, :description_video, &1.ref))

      {:noreply,
       put_flash(
         socket,
         :error,
         gettext("Choose an MP4, WebM or MOV video of up to %{size}.",
           size: format_megabytes(Storage.max_file_size())
         )
       )}
    end
  end

  # A file the app's frame sends goes up on its own (`AppHost`).
  def handle_event("validate_app_file", _params, socket),
    do: {:noreply, AppHost.validate_file(socket)}

  def handle_event("description_picture_invalid", _params, socket) do
    {:noreply, put_flash(socket, :error, gettext("Choose a valid image file."))}
  end

  # What the keyboard sends uploads by itself; all that is left here is a file
  # the upload would not take.
  def handle_event("validate_keyboard_media", _params, socket) do
    rejected = Enum.reject(socket.assigns.uploads.keyboard_media.entries, & &1.valid?)
    socket = Enum.reduce(rejected, socket, &cancel_upload(&2, :keyboard_media, &1.ref))

    {:noreply, if(rejected == [], do: socket, else: put_keyboard_media_error(socket))}
  end

  def handle_event("keyboard_media_failed", _params, socket),
    do: {:noreply, put_keyboard_media_error(socket)}

  def handle_event("keyboard_media_refused", _params, socket) do
    %{current_profile: profile, group: group, access: access} = socket.assigns

    message =
      if can_send_keyboard_media?(profile, group, access),
        do: gettext("Pictures from the keyboard go out from the message field."),
        else: gettext("You cannot send pictures in this group.")

    {:noreply, put_flash(socket, :error, message)}
  end

  def handle_event("cancel_attachment", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :attachments, ref)}
  end

  # Shared files the `ShareComposer` hook left out of the composer, by reason.
  def handle_event("share_files_skipped", params, socket) do
    too_large = skipped_share_names(params["too_large"])
    too_many = skipped_share_names(params["too_many"])
    not_allowed = skipped_share_names(params["not_allowed"])
    failed = skipped_share_names(params["failed"])

    message =
      [
        too_large != "" &&
          gettext("Larger than %{size}: %{names}.",
            size: Components.format_bytes(Storage.max_file_size()),
            names: too_large
          ),
        too_many != "" &&
          gettext("Only %{count} files fit in a message: %{names} left out.",
            count: Storage.max_files(),
            names: too_many
          ),
        not_allowed != "" &&
          gettext("You cannot attach files in this group: %{names} left out.",
            names: not_allowed
          ),
        failed != "" && gettext("Could not read %{names}.", names: failed)
      ]
      |> Enum.filter(&is_binary/1)
      |> Enum.join(" ")

    {:noreply, if(message == "", do: socket, else: put_flash(socket, :error, message))}
  end

  # The shared content is posted (or no longer on the device): drop `?share`.
  def handle_event("share_done", _params, socket) do
    {:noreply,
     push_patch(socket, to: ~p"/groups/#{socket.assigns.group.id}/#{socket.assigns.active_tab}")}
  end

  # The browser keeps the view for the next pages (`files_view` in app.js).
  def handle_event("set_files_view", %{"view" => view}, socket) when view in ["list", "tree"] do
    {:noreply,
     socket
     |> assign(:files_view, view)
     |> reload_files()
     |> push_event("files_view", %{view: view})}
  end

  def handle_event("load_more_files", _params, socket) do
    {:noreply, load_more_files(socket)}
  end

  # The search and the kind hold only while the viewer stays on the group,
  # in both views, like the search of sub-groups.
  def handle_event("search_files", %{"files_search" => %{"q" => query}}, socket) do
    query = normalize_children_search_query(query)

    if query == socket.assigns.files_search_query,
      do: {:noreply, socket},
      else: {:noreply, socket |> assign(:files_search_query, query) |> reload_files()}
  end

  def handle_event("search_files", _params, socket), do: {:noreply, socket}

  def handle_event("clear_files_search", _params, socket) do
    {:noreply, socket |> assign(:files_search_query, "") |> reload_files()}
  end

  def handle_event("filter_files_kind", %{"kind" => kind}, socket) do
    {:noreply, socket |> assign(:files_kind, ValueAttachment.parse_kind(kind)) |> reload_files()}
  end

  def handle_event("clear_files_filters", _params, socket) do
    {:noreply,
     socket |> assign(:files_search_query, "") |> assign(:files_kind, nil) |> reload_files()}
  end

  # Single entry point for the sandboxed app frame (see `AppApi`). The client
  # hook only forwards whitelisted methods; the server checks them again.
  def handle_event("app_api", %{"method" => method} = params, socket) when is_binary(method) do
    {reply, socket} =
      AppApi.call(method, Map.get(params, "params") || %{}, AppApi.sender(params), socket)

    {:reply, reply, socket}
  end

  def handle_event("app_api", _params, socket) do
    {:reply, %{ok: false, error: "unknown_method"}, socket}
  end

  def handle_event("start_edit_value", %{"id" => id}, socket) do
    current_profile = socket.assigns.current_profile
    previous_editing_value = socket.assigns.editing_value

    case loaded_value(socket, id) do
      nil ->
        {:noreply, put_flash(socket, :error, gettext("Message not found."))}

      value when value.creator_id != current_profile.id ->
        {:noreply, put_flash(socket, :error, gettext("You can only edit your own messages."))}

      value ->
        # Re-insert both items so their edit buttons reflect the new editing state.
        {:noreply,
         socket
         |> assign(:replying_to_value, nil)
         |> assign(:editing_value, value)
         |> assign(:edit_value_form, to_form(Value.changeset(value, %{})))
         |> restream_value(previous_editing_value)
         |> restream_value(value)}
    end
  end

  def handle_event("validate_edit_value", %{"value" => attrs}, socket) do
    case socket.assigns.editing_value do
      nil ->
        {:noreply, socket}

      value ->
        changeset =
          value
          |> Value.changeset(attrs)
          |> Map.put(:action, :validate)

        {:noreply, assign(socket, :edit_value_form, to_form(changeset))}
    end
  end

  def handle_event("save_edit_value", %{"value" => attrs}, socket) do
    current_profile = socket.assigns.current_profile

    case socket.assigns.editing_value do
      nil ->
        {:noreply, put_flash(socket, :error, gettext("Message not found."))}

      value ->
        case Social.update_value(current_profile, value, Map.take(attrs, ["content"])) do
          {:ok, updated_value} ->
            {:noreply,
             socket
             |> put_flash(:info, gettext("Message updated."))
             |> assign(:editing_value, nil)
             |> assign(:edit_value_form, nil)
             |> apply_value_updated(updated_value)}

          {:error, :not_value_creator} ->
            {:noreply, put_flash(socket, :error, gettext("You can only edit your own messages."))}

          {:error, :too_many_values} ->
            {:noreply, put_flash(socket, :error, too_many_values_message())}

          {:error, %Ecto.Changeset{} = changeset} ->
            {:noreply,
             assign(socket, :edit_value_form, to_form(Map.put(changeset, :action, :validate)))}

          {:error, _reason} ->
            {:noreply, put_flash(socket, :error, gettext("Could not update message."))}
        end
    end
  end

  def handle_event("cancel_edit_value", _params, socket) do
    {:noreply, clear_edit_value(socket)}
  end

  # Inline reply: the composer shows the value and the next post quotes it.
  def handle_event("start_reply_value", %{"id" => id}, socket) do
    %{access: access, group: group, current_profile: current_profile} = socket.assigns

    cond do
      not Access.can_read_chat?(access, group) ->
        {:noreply,
         put_flash(socket, :error, gettext("You must be a group member to post messages."))}

      not Access.can_post_in_chat?(current_profile, access, group) ->
        {:noreply, put_flash(socket, :error, access_error_message(:not_permitted))}

      value = replyable_value(socket, id) ->
        {:noreply,
         socket
         |> clear_edit_value()
         |> assign(:replying_to_value, value)
         |> push_event("value_composer_focus", %{})}

      true ->
        {:noreply, put_flash(socket, :error, gettext("Message not found."))}
    end
  end

  def handle_event("cancel_reply_value", _params, socket) do
    {:noreply, assign(socket, :replying_to_value, nil)}
  end

  # In-thread reply: opens (creating on first use) the value's thread group.
  def handle_event("open_value_thread", %{"id" => id}, socket) do
    with true <- socket.assigns.is_member,
         %Value{} = value <- loaded_value(socket, id),
         {:ok, thread} <-
           Social.get_or_create_value_thread(
             socket.assigns.current_profile,
             socket.assigns.group,
             value,
             %{"name" => Value.excerpt(value, 60) || gettext("Thread")}
           ) do
      {:noreply, push_navigate(socket, to: ~p"/groups/#{thread.id}/values")}
    else
      _ -> {:noreply, put_flash(socket, :error, gettext("Could not open thread."))}
    end
  end

  def handle_event("delete_value", %{"id" => id}, socket) do
    current_profile = socket.assigns.current_profile

    case loaded_value(socket, id) do
      nil ->
        {:noreply, put_flash(socket, :error, gettext("Message not found."))}

      value ->
        case Social.delete_value(current_profile, value) do
          {:ok, _deleted_value} ->
            {:noreply,
             socket
             |> put_flash(:info, gettext("Message deleted."))
             |> remove_value(value.id)}

          {:error, :not_value_creator} ->
            {:noreply,
             put_flash(socket, :error, gettext("You can only delete your own messages."))}

          {:error, :decision} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               gettext("A decision that changes roles stays once it has a vote.")
             )}

          {:error, _reason} ->
            {:noreply, put_flash(socket, :error, gettext("Could not delete message."))}
        end
    end
  end

  # Sent by the reaction pills (`phx-click`) and by the emoji picker hook.
  def handle_event("toggle_reaction", %{"id" => id, "emoji" => emoji}, socket) do
    if not Access.can_read_chat?(socket.assigns.access, socket.assigns.group) do
      {:noreply, put_flash(socket, :error, gettext("You must be a group member to react."))}
    else
      case loaded_value(socket, id) do
        nil ->
          {:noreply, put_flash(socket, :error, gettext("Message not found."))}

        value ->
          case Social.toggle_value_reaction(
                 socket.assigns.current_profile,
                 socket.assigns.group,
                 value,
                 emoji
               ) do
            # The broadcast comes back to this page too, with whose it was.
            {:ok, _updated_value} ->
              {:noreply, socket}

            {:error, _reason} ->
              {:noreply, put_flash(socket, :error, gettext("Could not update reaction."))}
          end
      end
    end
  end

  # Sent by the reaction pills under a description and by the emoji picker hook.
  def handle_event("toggle_group_reaction", %{"emoji" => emoji}, socket) do
    %{current_profile: profile, group: group} = socket.assigns

    case profile && Social.toggle_group_reaction(profile, group, emoji) do
      {:ok, reactions} ->
        {:noreply, assign(socket, :group_reactions, reactions)}

      _refused ->
        {:noreply, put_flash(socket, :error, gettext("Could not update reaction."))}
    end
  end

  def handle_event("dismiss_link_preview", %{"id" => id}, socket) do
    case loaded_value(socket, id) do
      nil ->
        {:noreply, put_flash(socket, :error, gettext("Message not found."))}

      value ->
        case Social.dismiss_value_link_preview(socket.assigns.current_profile, value) do
          {:ok, updated_value} ->
            {:noreply, apply_value_updated(socket, updated_value)}

          {:error, _reason} ->
            {:noreply, put_flash(socket, :error, gettext("Could not remove the preview."))}
        end
    end
  end

  def handle_event("switch_tab", %{"tab" => "group_home"}, socket) do
    {:noreply,
     redirect(
       socket,
       to:
         group_tab_path(
           socket.assigns.group,
           normalize_active_tab("group_home", socket.assigns.group, socket.assigns.access),
           sub_groups_kind: socket.assigns.sub_groups_kind,
           sub_groups_view: socket.assigns.sub_groups_view,
           relation: socket.assigns.children_relation
         )
     )}
  end

  def handle_event("switch_tab", %{"tab" => tab}, socket) do
    {:noreply,
     push_patch(
       socket,
       to:
         group_tab_path(
           socket.assigns.group,
           normalize_active_tab(tab, socket.assigns.group, socket.assigns.access),
           sub_groups_kind: socket.assigns.sub_groups_kind,
           sub_groups_view: socket.assigns.sub_groups_view,
           relation: socket.assigns.children_relation
         )
     )}
  end

  def handle_event("set_sub_groups_view", %{"view" => view}, socket)
      when view in ["list", "tree"] do
    {:noreply, push_patch(socket, to: children_path(socket, sub_groups_view: view))}
  end

  def handle_event("load_more_children", _params, socket) do
    {:noreply, load_more_children(socket)}
  end

  def handle_event("toggle_sub_group_folder", %{"id" => id}, socket) do
    case Integer.parse(id) do
      {group_id, ""} ->
        profile = socket.assigns.current_profile
        {:noreply, update_sub_group_tree(socket, &SubGroupTree.toggle(&1, group_id, profile))}

      _invalid ->
        {:noreply, socket}
    end
  end

  # Without an id, the next page of the top level.
  def handle_event("load_more_sub_group_folders", params, socket) do
    profile = socket.assigns.current_profile

    case Integer.parse(Map.get(params, "id", "")) do
      {group_id, ""} ->
        {:noreply, update_sub_group_tree(socket, &SubGroupTree.load_more(&1, group_id, profile))}

      _top_level ->
        {:noreply, update_sub_group_tree(socket, &SubGroupTree.load_more(&1, nil, profile))}
    end
  end

  def handle_event("search_children", %{"children_search" => %{"q" => query}}, socket) do
    next_query = normalize_children_search_query(query)

    if next_query == socket.assigns.children_search_query do
      {:noreply, socket}
    else
      {:noreply,
       socket
       |> assign(:children_search_query, next_query)
       |> assign(:children_pagination, default_pagination(@children_page_size))
       |> reload_children()}
    end
  end

  def handle_event("search_children", _params, socket), do: {:noreply, socket}

  def handle_event("clear_children_search", _params, socket) do
    {:noreply,
     socket
     |> assign(:children_search_query, "")
     |> assign(:children_pagination, default_pagination(@children_page_size))
     |> reload_children()}
  end

  # One kind at a time, or all of them (""). Like the search, it holds only
  # while the viewer stays on the group.
  def handle_event("filter_children_preset", %{"preset" => preset}, socket) do
    next_preset = if preset in GroupPresets.filter_keys(), do: preset

    if next_preset == socket.assigns.children_preset do
      {:noreply, socket}
    else
      {:noreply,
       socket
       |> assign(:children_preset, next_preset)
       |> assign(:children_pagination, default_pagination(@children_page_size))
       |> reload_children()}
    end
  end

  def handle_event("filter_children_preset", _params, socket), do: {:noreply, socket}

  # The viewer's memberships ("member"), its own groups ("creator"), the
  # groups it follows ("follower"), those with something new ("news"), or all
  # (""). It goes into the address (`route_relation/4` reads it), so going
  # back to the list finds it again.
  def handle_event("filter_children_relation", %{"relation" => relation}, socket) do
    next_relation = if relation in Social.child_group_relations(), do: relation

    if next_relation == socket.assigns.children_relation do
      {:noreply, socket}
    else
      {:noreply, push_patch(socket, to: children_path(socket, relation: next_relation))}
    end
  end

  def handle_event("filter_children_relation", _params, socket), do: {:noreply, socket}

  # Takes off the kind and the membership filters; the search keeps its own reset.
  def handle_event("clear_children_filters", _params, socket) do
    socket =
      socket
      |> assign(:children_preset, nil)
      |> assign(:children_pagination, default_pagination(@children_page_size))

    if socket.assigns.children_relation,
      do: {:noreply, push_patch(socket, to: children_path(socket, relation: nil))},
      else: {:noreply, reload_children(socket)}
  end

  # The browser keeps the choice for the next pages (`show_threads` in app.js).
  def handle_event("toggle_thread_sub_groups", _params, socket) do
    show? = not socket.assigns.show_thread_sub_groups

    {:noreply,
     socket
     |> assign(:show_thread_sub_groups, show?)
     |> assign(:children_pagination, default_pagination(@children_page_size))
     |> reload_children()
     |> push_event("sub_groups_threads", %{shown: show?})}
  end

  # Only the root has this switch; the browser keeps the choice for the next
  # pages (`show_public_groups` in app.js).
  def handle_event(
        "toggle_public_sub_groups",
        _params,
        %{assigns: %{group: %Group{is_root: true}}} = socket
      ) do
    show? = not socket.assigns.show_public_sub_groups

    {:noreply,
     socket
     |> assign(:show_public_sub_groups, show?)
     |> assign(:children_pagination, default_pagination(@children_page_size))
     |> reload_children()
     |> push_event("sub_groups_public", %{shown: show?})}
  end

  def handle_event("toggle_public_sub_groups", _params, socket), do: {:noreply, socket}

  # The switch stands in the root's header on every tab; on one that does not
  # list the sub-groups it opens the list of the kind picked.
  def handle_event("switch_sub_groups_kind", %{"kind" => kind}, socket) do
    group = socket.assigns.group
    next_kind = normalize_sub_groups_kind(kind, group)

    cond do
      not needs_children?(group, socket.assigns.active_tab) ->
        {:noreply,
         push_patch(
           socket,
           to:
             group_tab_path(group, "sub_groups",
               sub_groups_kind: next_kind,
               sub_groups_view: socket.assigns.sub_groups_view,
               relation: socket.assigns.children_relation
             )
         )}

      next_kind == socket.assigns.sub_groups_kind ->
        {:noreply, socket}

      true ->
        {:noreply, push_patch(socket, to: children_path(socket, sub_groups_kind: next_kind))}
    end
  end

  def handle_event("load_more_members", _params, socket) do
    {:noreply, load_more_members(socket)}
  end

  # The access overview, seen as a ready pick or as roles picked by hand.
  # Everything is worked out from the manifest, with no query.
  def handle_event("access_view_preset", %{"preset" => key}, socket) do
    case AccessTab.preset_spec(socket.assigns.group, key) do
      nil -> {:noreply, socket}
      spec -> {:noreply, assign(socket, :access_view, spec)}
    end
  end

  # Leaving a preview mounts the page anew, as the one who looks.
  def handle_event("access_preview_exit", _params, socket),
    do: {:noreply, push_navigate(socket, to: preview_exit_path(socket))}

  # Older changes of the access history, after the last one on screen.
  def handle_event("access_history_more", _params, socket) do
    case socket.assigns.access_overview do
      %{data: %{history: [_ | _] = history} = data} = overview ->
        last = List.last(history)

        older =
          AccessHistory.list(socket.assigns.group, socket.assigns.access,
            before: {last.inserted_at, last.id}
          )

        data = %{data | history: history ++ older, history_end?: older == []}
        {:noreply, assign(socket, :access_overview, %{overview | data: data})}

      _other ->
        {:noreply, socket}
    end
  end

  def handle_event("access_view_roles", params, socket) do
    known = MapSet.new(socket.assigns.access.manifest.roles, & &1.key)

    keys =
      params
      |> Map.get("roles", [])
      |> List.wrap()
      |> Enum.filter(&(is_binary(&1) and &1 != "everyone" and MapSet.member?(known, &1)))
      |> Enum.uniq()

    {:noreply, assign(socket, :access_view, {:member, keys})}
  end

  # The address carries the role, so the narrowed list can be shared and
  # comes back with the browser's Back.
  def handle_event("filter_members_role", %{"role" => key}, socket) do
    path =
      if key in [nil, ""],
        do: ~p"/groups/#{socket.assigns.group.id}/members",
        else: ~p"/groups/#{socket.assigns.group.id}/members?#{[role: key]}"

    {:noreply, push_patch(socket, to: path)}
  end

  # Asking to join (`kind` "join") or, as a member, for roles ("roles").
  def handle_event("request_dialog_open", params, socket) do
    %{group: group, access: access, current_profile: profile} = socket.assigns
    kind = if params["kind"] == "roles", do: :roles, else: :join

    held =
      if kind == :roles do
        %{
          waiting: (GroupRequests.roles_request_of(group, profile) || %{role_keys: []}).role_keys,
          voting: GroupRequests.voting_role_keys(group, profile)
        }
      else
        %{waiting: [], voting: []}
      end

    case RequestDialogs.ask_state(group, access, kind, held) do
      nil -> {:noreply, put_flash(socket, :info, gettext("There is no role to ask for here."))}
      state -> {:noreply, assign(socket, :request_dialog, state)}
    end
  end

  def handle_event("request_dialog_close", _params, socket),
    do: {:noreply, assign(socket, :request_dialog, nil)}

  def handle_event("request_send", %{"request" => params}, socket) do
    %{group: group, current_profile: profile, request_dialog: state} = socket.assigns

    case state &&
           RequestDialogs.ask(profile, socket.assigns.current_scope.account, group, state, params) do
      {:ok, message} ->
        {:noreply,
         socket
         |> assign(:request_dialog, nil)
         |> put_flash(:info, message)
         |> refresh_group_data()}

      {:error, message} ->
        {:noreply, assign(socket, :request_dialog, %{state | error: message})}

      nil ->
        {:noreply, socket}
    end
  end

  # Whoever decides opens a request: `kind` "join" or "roles".
  def handle_event("request_decision_open", %{"kind" => kind, "id" => id}, socket) do
    %{group: group, access: access} = socket.assigns

    with {id, ""} <- Integer.parse(id),
         ref = if(kind == "roles", do: {:roles, id}, else: {:join, id}),
         request when not is_nil(request) <- GroupRequests.get_request(group, ref),
         state when not is_nil(state) <- RequestDialogs.decide_state(group, access, request) do
      {:noreply, assign(socket, :decision_dialog, state)}
    else
      _none -> {:noreply, put_flash(socket, :error, gettext("Access request not found."))}
    end
  end

  def handle_event("request_decision_close", _params, socket),
    do: {:noreply, assign(socket, :decision_dialog, nil)}

  # A profile's card, for a member, an author in the chat, someone asking to
  # join or someone blocked here (`ProfileDetails.card_in_group?/3`). Any
  # other id opens nothing, as if there were no such profile.
  def handle_event("open_profile_card", %{"id" => id}, socket) do
    %{group: group, access: access, current_profile: viewer} = socket.assigns

    with {id, ""} <- Integer.parse(to_string(id)),
         %Profile{} = target <- Social.get_profile(id),
         true <- ProfileDetails.card_in_group?(access, group, target) do
      card = ProfileDetails.card(socket.assigns.current_scope.account, viewer, target)
      {:noreply, assign(socket, :profile_card, card)}
    else
      _none -> {:noreply, socket}
    end
  end

  def handle_event("profile_card_close", _params, socket),
    do: {:noreply, assign(socket, :profile_card, nil)}

  def handle_event("profile_card_message", _params, socket) do
    case socket.assigns.profile_card do
      %{can_message?: true, profile: target} ->
        case Social.get_or_create_direct_group(socket.assigns.current_profile, target) do
          {:ok, direct} ->
            {:noreply, push_navigate(socket, to: ~p"/groups/#{direct.id}/values")}

          {:error, reason} ->
            {:noreply,
             socket
             |> assign(:profile_card, nil)
             |> put_flash(:error, ProfileCard.direct_error(reason))}
        end

      _closed ->
        {:noreply, socket}
    end
  end

  # The composer of a direct conversation the viewer closed lifts the block;
  # the page hears of it and reads its access again (`ProfileBlocks`).
  def handle_event("unblock_direct", _params, socket) do
    case socket.assigns do
      %{direct_blocked_id: blocked_id, current_profile: viewer} when is_integer(blocked_id) ->
        :ok = ProfileBlocks.unblock(viewer, blocked_id)
        {:noreply, put_flash(socket, :info, gettext("Profile unblocked."))}

      _assigns ->
        {:noreply, socket}
    end
  end

  def handle_event(event, _params, socket)
      when event in ["profile_card_block", "profile_card_unblock"] do
    %{profile_card: card, current_profile: viewer, current_scope: %{account: account}} =
      socket.assigns

    case card && ProfileCard.apply_block(event, card, viewer) do
      {kind, message} ->
        {:noreply,
         socket
         |> assign(:profile_card, ProfileDetails.card(account, viewer, card.profile))
         |> put_flash(kind, message)}

      nil ->
        {:noreply, socket}
    end
  end

  def handle_event("request_decide", %{"decision" => params}, socket) do
    %{group: group, current_profile: profile, decision_dialog: state} = socket.assigns

    case state && RequestDialogs.decide(profile, group, state, params) do
      {:ok, message} ->
        {:noreply,
         socket
         |> assign(:decision_dialog, nil)
         |> put_flash(:info, message)
         |> refresh_group_data()}

      {:error, message} ->
        {:noreply, assign(socket, :decision_dialog, %{state | error: message})}

      nil ->
        {:noreply, socket}
    end
  end

  def handle_event("request_join", _params, socket) do
    current_profile = socket.assigns.current_profile
    group = socket.assigns.group

    case Social.request_group_access(current_profile, group) do
      {:ok, _request} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Access request sent."))
         |> refresh_group_data()}

      {:error, :group_not_public} ->
        {:noreply,
         put_flash(socket, :error, gettext("Only public groups accept access requests."))}

      {:error, :already_a_member} ->
        {:noreply, put_flash(socket, :error, gettext("You are already a group member."))}

      {:error, :already_invited} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("You already have a pending invitation to this group.")
         )}

      {:error, :blocked} ->
        {:noreply, put_flash(socket, :error, gettext("You are blocked in this group."))}

      {:error, %Ecto.Changeset{}} ->
        {:noreply, put_flash(socket, :error, gettext("Access request already pending."))}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, gettext("Could not send access request."))}
    end
  end

  # The author of a value in an open chat: a member goes with the block.
  def handle_event("block_value_author", %{"id" => id}, socket) do
    %{current_profile: current_profile, group: group} = socket.assigns

    case loaded_value(socket, id) do
      nil ->
        {:noreply, put_flash(socket, :error, gettext("Message not found."))}

      value ->
        case Social.block_from_group(current_profile, group, value.creator) do
          {:ok, _block} ->
            {:noreply,
             socket
             |> put_flash(:info, gettext("Blocked in this group."))
             |> refresh_group_data()}

          {:error, reason}
          when reason in [:not_permitted, :last_admin, :inherited_member, :process_profile] ->
            {:noreply, put_flash(socket, :error, access_error_message(reason))}

          {:error, _reason} ->
            {:noreply, put_flash(socket, :error, gettext("Could not block."))}
        end
    end
  end

  # Someone else's message, to the admins who handle reports here
  # (`ValueReports`): the dialog asks why first.
  def handle_event("report_value_open", %{"id" => id}, socket) do
    %{current_profile: profile, access: access, group: group} = socket.assigns

    with %Value{} = value <- loaded_value(socket, id),
         true <- ValueReports.can_report?(profile, access, group, value) do
      if ValueReports.reported?(profile, value.id) do
        {:noreply,
         put_flash(
           socket,
           :info,
           gettext("Your report of this message is with the admins already.")
         )}
      else
        form = to_form(ValueReports.change_report(), as: :report)
        {:noreply, assign(socket, :report_dialog, %{value: value, form: form})}
      end
    else
      _none -> {:noreply, put_flash(socket, :error, gettext("Message not found."))}
    end
  end

  def handle_event("report_value_close", _params, socket),
    do: {:noreply, assign(socket, :report_dialog, nil)}

  def handle_event("report_value_submit", %{"report" => params}, socket) do
    %{current_profile: profile, report_dialog: dialog} = socket.assigns

    case dialog && ValueReports.report(profile, dialog.value, params) do
      {:ok, report} ->
        # Sent to the system administrators without being asked: no group
        # up the chain has an admin.
        thanks =
          cond do
            not report.to_operators ->
              gettext("Thank you. The admins of the group have your report.")

            params["to_operators"] == "true" ->
              gettext(
                "Thank you. The admins of the group and the system administrators have your report."
              )

            true ->
              gettext(
                "Thank you. The group has no admin, so the system administrators have your report."
              )
          end

        {:noreply,
         socket
         |> assign(:report_dialog, nil)
         |> put_flash(:info, thanks)}

      {:error, :already_reported} ->
        {:noreply,
         socket
         |> assign(:report_dialog, nil)
         |> put_flash(:info, gettext("Your report of this message is with the admins already."))}

      {:error, %Ecto.Changeset{} = changeset} ->
        form = to_form(Map.put(changeset, :action, :insert), as: :report)
        {:noreply, assign(socket, :report_dialog, %{dialog | form: form})}

      {:error, _reason} ->
        {:noreply,
         socket
         |> assign(:report_dialog, nil)
         |> put_flash(:error, gettext("Unable to report this message right now."))}

      nil ->
        {:noreply, socket}
    end
  end

  # In a direct conversation, the other person's message blocks them, which
  # closes the conversation for both (`ProfileBlocks`).
  def handle_event("block_value_profile", %{"id" => id}, socket) do
    %{current_profile: profile, group: group} = socket.assigns

    with true <- group.is_direct,
         %Value{creator: %Profile{kind: :person} = author} <- loaded_value(socket, id),
         true <- author.id != profile.id,
         :ok <- ProfileBlocks.block(profile, author) do
      {:noreply,
       put_flash(socket, :info, gettext("Profile blocked. Your direct conversation is closed."))}
    else
      _none ->
        {:noreply, put_flash(socket, :error, gettext("Unable to block this profile right now."))}
    end
  end

  def handle_event("unblock_profile", %{"id" => id}, socket) do
    %{current_profile: current_profile, group: group} = socket.assigns

    with {profile_id, ""} <- Integer.parse(id),
         :ok <- Social.unblock_from_group(current_profile, group, profile_id) do
      {:noreply,
       socket
       |> put_flash(:info, gettext("Block removed."))
       |> refresh_group_data()}
    else
      _ -> {:noreply, put_flash(socket, :error, gettext("Could not remove the block."))}
    end
  end

  # The id comes from the page, so the group must be one the viewer sees: the
  # menu of a sub-group's row offers it too. Leaving a private open group
  # leads to its parent, as the viewer no longer sees it.
  def handle_event("group_leave", %{"id" => id}, socket) do
    profile = socket.assigns.current_profile

    with %Profile{} <- profile,
         {group_id, ""} <- Integer.parse(to_string(id)),
         %Group{} = group <- Social.get_visible_group(profile, group_id) do
      case Social.leave_group(profile, group) do
        {:ok, _profile} ->
          socket = put_flash(socket, :info, gettext("You are no longer a member of the group."))

          cond do
            group.id != socket.assigns.group.id ->
              {:noreply, refresh_group_data(socket)}

            group.is_public ->
              {:noreply, push_navigate(socket, to: ~p"/groups/#{group.id}")}

            true ->
              {:noreply, push_navigate(socket, to: ~p"/groups/#{group.parent_id}")}
          end

        {:error, :inherited_member} ->
          {:noreply,
           put_flash(
             socket,
             :error,
             gettext("You are a member through the group above. Leave that group instead.")
           )}

        {:error, :last_admin} ->
          {:noreply, put_flash(socket, :error, access_error_message(:last_admin))}

        {:error, _reason} ->
          {:noreply, put_flash(socket, :error, gettext("You cannot leave this group."))}
      end
    else
      _not_visible -> {:noreply, socket}
    end
  end

  def handle_event("remove_member", %{"id" => id}, socket) do
    current_profile = socket.assigns.current_profile
    group = socket.assigns.group

    case Integer.parse(id) do
      {member_id, ""} ->
        case Social.remove_group_member(current_profile, group, member_id) do
          {:ok, _member} ->
            {:noreply,
             socket
             |> put_flash(:info, gettext("Member removed."))
             |> refresh_group_data()}

          {:error, reason}
          when reason in [
                 :not_permitted,
                 :last_admin,
                 :elected_admin,
                 :direct_group,
                 :inherited_member,
                 :process_profile
               ] ->
            {:noreply, put_flash(socket, :error, access_error_message(reason))}

          {:error, :not_a_group_member} ->
            {:noreply, put_flash(socket, :error, gettext("That profile is not a group member."))}

          {:error, :member_not_found} ->
            {:noreply, put_flash(socket, :error, gettext("Profile not found."))}

          {:error, :cannot_remove_root_group_members} ->
            {:noreply,
             put_flash(socket, :error, gettext("Root group members cannot be removed."))}

          {:error, _reason} ->
            {:noreply, put_flash(socket, :error, gettext("Could not remove member."))}
        end

      _ ->
        {:noreply, put_flash(socket, :error, gettext("Profile not found."))}
    end
  end

  def handle_event("accept_join_request", %{"id" => id}, socket) do
    handle_join_request_action(
      socket,
      id,
      &Social.accept_group_join_request/3,
      gettext("Access request accepted.")
    )
  end

  def handle_event("reject_join_request", %{"id" => id}, socket) do
    handle_join_request_action(
      socket,
      id,
      &Social.reject_group_join_request/3,
      gettext("Access request rejected.")
    )
  end

  def handle_event("load_more_values", _params, socket) do
    {:noreply, load_more_values(socket)}
  end

  def handle_event("load_newer_values", _params, socket) do
    {:noreply, load_newer_values(socket)}
  end

  # A reply quote whose value is not in the feed: the chat reloads around it.
  def handle_event("show_value", %{"id" => id}, socket) do
    with true <- needs_values?(socket.assigns.group, socket.assigns.active_tab),
         {value_id, ""} <- Integer.parse(to_string(id)) do
      if MapSet.member?(socket.assigns.loaded_value_ids, value_id) do
        {:noreply, push_event(socket, "show_value", %{id: value_id})}
      else
        case load_values_around(socket, value_id) do
          {:ok, socket} ->
            {:noreply,
             socket
             |> assign(:focus_value_id, nil)
             |> push_event("show_value", %{id: value_id})}

          :error ->
            {:noreply,
             put_flash(socket, :error, gettext("The original message is no longer available."))}
        end
      end
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("jump_to_latest_values", _params, socket) do
    if needs_values?(socket.assigns.group, socket.assigns.active_tab) do
      {:noreply,
       socket
       |> assign(:focus_value_id, nil)
       |> load_latest_values(socket.assigns.group)
       |> push_event("scroll_values_to_latest", %{force: true})}
    else
      {:noreply, socket}
    end
  end

  def handle_event("validate_group", %{"group" => attrs}, socket) do
    current_profile = socket.assigns.current_profile
    parent = socket.assigns.group

    attrs =
      attrs
      |> Map.put_new("creator_id", current_profile.id)
      |> Map.put_new("parent_id", parent.id)
      |> Map.put_new("is_root", false)

    changeset =
      %Group{}
      |> Group.changeset(attrs)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, :new_group_form, to_form(changeset))}
  end

  def handle_event("create_group", %{"group" => attrs}, socket) do
    current_profile = socket.assigns.current_profile
    parent = socket.assigns.group

    if not Access.can?(socket.assigns.access, :create_subgroups) do
      {:noreply,
       put_flash(socket, :error, gettext("You must be a group member to create sub-groups."))}
    else
      attrs =
        attrs
        |> normalize_select_nil("parent_value_id")
        |> Map.put("is_root", false)

      case Social.create_group(current_profile, parent, attrs) do
        {:ok, child} ->
          {:noreply,
           socket
           |> put_flash(:info, gettext("Group created."))
           |> push_navigate(to: ~p"/groups/#{child.id}")}

        {:error, %Ecto.Changeset{} = changeset} ->
          {:noreply,
           socket
           |> assign(:new_group_form, to_form(changeset))
           |> assign(
             :create_group_section,
             group_form_error_section(changeset) || socket.assigns.create_group_section
           )}

        {:error, :not_permitted} ->
          {:noreply, put_flash(socket, :error, access_error_message(:not_permitted))}

        {:error, _reason} ->
          {:noreply, put_flash(socket, :error, gettext("Could not create group."))}
      end
    end
  end

  # Changes are taken against the group the form was built from, which has
  # its picture loaded, so an untouched picture is no change and the save
  # bar only shows for real edits.
  def handle_event("validate_edit_group", %{"group" => attrs} = params, socket) do
    if Access.can?(socket.assigns.access, :edit_group) do
      group = edit_group_data(socket)
      template = params["description_template"]

      {attrs, _missing} =
        PostTemplates.Form.prepare(
          attrs,
          template,
          group.description,
          socket.assigns.template_catalog
        )

      changeset =
        group
        |> Group.update_changeset(put_shape_draft(attrs, socket.assigns.edit_group_shape))
        |> add_shape_draft_error(socket.assigns.edit_group_shape)
        |> Map.put(:action, :validate)

      {:noreply,
       socket
       |> assign(:edit_group_form, to_form(changeset))
       |> close_template_list(template)}
    else
      {:noreply, put_flash(socket, :error, access_error_message(:not_permitted))}
    end
  end

  def handle_event("set_edit_group_section", %{"section" => section}, socket)
      when section in @edit_group_sections,
      do: {:noreply, assign(socket, :edit_group_section, section)}

  def handle_event("set_edit_group_section", _params, socket), do: {:noreply, socket}

  def handle_event("set_create_group_section", %{"section" => section}, socket)
      when section in @create_group_sections,
      do: {:noreply, assign(socket, :create_group_section, section)}

  def handle_event("set_create_group_section", _params, socket), do: {:noreply, socket}

  # "Change kind" on the Basics card (`KindMenu`). The dialog shows what the
  # change does as `Social.change_group_preset/4` will do it, and saving sets
  # the edit form anew, as a form built before would write the old
  # description back.
  def handle_event("group_kind_open", _params, socket) do
    with_edit_group(socket, fn socket ->
      group = socket.assigns.group
      facts = Social.group_kind_facts(socket.assigns.current_profile, group)

      menu =
        KindMenu.open(group, facts.parent,
          dirty: edit_group_dirty?(socket.assigns.edit_group_form),
          not_here: not GroupPresets.kind_here?(group, facts)
        )

      assign(socket, :group_kind_menu, menu)
    end)
  end

  def handle_event("group_kind_close", _params, socket),
    do: {:noreply, assign(socket, :group_kind_menu, nil)}

  def handle_event("group_kind_back", _params, socket) do
    case socket.assigns.group_kind_menu do
      %{} = menu ->
        {:noreply, assign(socket, :group_kind_menu, %{menu | picked: nil, plan: nil, error: nil})}

      nil ->
        {:noreply, socket}
    end
  end

  def handle_event("group_kind_pick", %{"kind" => kind}, socket) do
    with_edit_group(socket, fn socket ->
      with %{tiles: tiles} = menu <- socket.assigns.group_kind_menu,
           true <- Enum.any?(tiles, &(&1.key == kind)) do
        group = socket.assigns.group

        {plan, error} =
          case Social.preview_group_preset_change(
                 socket.assigns.current_profile,
                 group,
                 kind_key(kind),
                 KindMenu.park_name(group)
               ) do
            {:ok, plan} -> {plan, nil}
            {:error, reason} -> {nil, KindMenu.error_message(reason)}
          end

        assign(socket, :group_kind_menu, %{menu | picked: kind, plan: plan, error: error})
      else
        _not_a_tile -> socket
      end
    end)
  end

  def handle_event("group_kind_apply", _params, socket) do
    with_edit_group(socket, fn socket ->
      case socket.assigns.group_kind_menu do
        %{picked: kind, plan: %{}} = menu when is_binary(kind) ->
          apply_group_kind(socket, menu, kind)

        _nothing_picked ->
          socket
      end
    end)
  end

  # "Refresh to the newest" in an app's box (`Components.app_archive`): the
  # default description ("") or an alternative. A form with unsaved changes
  # comes first, as it would write the old app back.
  def handle_event("refresh_app", params, socket) do
    with_edit_group(socket, fn socket ->
      case params["alt"] do
        id when id in [nil, ""] ->
          if edit_group_dirty?(socket.assigns.edit_group_form),
            do: put_flash(socket, :error, unsaved_first_message()),
            else: refresh_app(socket, nil)

        id ->
          with_refreshable_alt(socket, id)
      end
    end)
  end

  def handle_event("discard_edit_group", _params, socket) do
    with_edit_group(socket, fn socket ->
      socket
      |> assign(:edit_group_form, edit_group_form(socket.assigns.group, "edit_group"))
      |> reset_location_draft(true)
    end)
  end

  # The Location card: a point, an area or a route. A point drops the shape,
  # and so does the other kind of shape: an area for a route and the other
  # way round. Its map sends what it holds for the new mode.
  def handle_event("set_location_mode", %{"mode" => mode}, socket)
      when mode in ["point", "area", "route"] do
    with_edit_group(socket, fn socket ->
      kind = shape_kind(socket)

      socket =
        if mode == "point" or (kind != nil and kind != mode),
          do: socket |> assign(:edit_group_shape, nil) |> assign(:edit_group_shape_error, nil),
          else: socket

      socket
      |> assign(:edit_group_location_mode, mode)
      |> rebuild_edit_group_form()
      |> push_event("location_mode", %{mode: mode})
    end)
  end

  # The border the map of the Location card holds, outside the form (a
  # border would go with every key typed): checked at once, with the pin it
  # gets and the areas around that pin.
  def handle_event("edit_group_area", params, socket) do
    if Access.can?(socket.assigns.access, :edit_group) and socket.assigns.edit_group_form do
      {draft, reply} =
        case params["area"] do
          nil ->
            {nil, %{ok: true}}

          json ->
            with {:ok, area} <- GroupAreas.decode(json),
                 {:ok, {lat, lng}} <- GroupAreas.pin_inside(area) do
              {{:ok, area}, %{ok: true, lat: lat, lng: lng}}
            else
              {:error, reason} ->
                {{:error, :area, reason}, %{ok: false, error: shape_error_text(:area, reason)}}
            end
        end

      within =
        case {reply, draft} do
          {%{lat: lat, lng: lng}, {:ok, area}} ->
            location_within(socket, lat, lng, GroupAreas.size(area))

          _none ->
            []
        end

      {:reply, reply, put_location_draft(socket, draft, reply, within)}
    else
      {:reply, %{ok: false}, socket}
    end
  end

  # The route the map of the Location card holds, outside the form like a
  # border: checked at once, with its start (where the pin goes), its length
  # and the areas it passes through.
  def handle_event("edit_group_route", params, socket) do
    if Access.can?(socket.assigns.access, :edit_group) and socket.assigns.edit_group_form do
      {draft, reply, within} =
        case params["route"] && GroupRoutes.decode(params["route"]) do
          nil ->
            {nil, %{ok: true}, []}

          {:ok, route} ->
            {lat, lng} = GroupRoutes.start(route)
            meters = GroupRoutes.meters(route)

            {{:ok, route},
             %{
               ok: true,
               lat: lat,
               lng: lng,
               length: round(meters),
               length_text: Distance.text(meters)
             }, route_within(socket, route)}

          {:error, reason} ->
            {{:error, :route, reason}, %{ok: false, error: shape_error_text(:route, reason)}, []}
        end

      {:reply, reply, put_location_draft(socket, draft, reply, within)}
    else
      {:reply, %{ok: false}, socket}
    end
  end

  # Where the pin of the Location card stands now.
  def handle_event("edit_group_point_areas", %{"lat" => lat, "lng" => lng}, socket)
      when is_number(lat) and is_number(lng) do
    if Access.can?(socket.assigns.access, :edit_group) and abs(lat) <= 90 and abs(lng) <= 180,
      do:
        {:noreply, assign(socket, :edit_group_location_within, location_within(socket, lat, lng))},
      else: {:noreply, socket}
  end

  def handle_event("edit_group_point_areas", _params, socket),
    do: {:noreply, assign(socket, :edit_group_location_within, [])}

  # Rights differ from group to group, so a row's menu is worked out when it
  # is opened. The id comes from the page, so the group has to be one the
  # viewer can see. A shortcut's row names the shortcut too, which has to
  # lead to that group (`row_shortcut/3`).
  def handle_event("group_row_menu_open", %{"id" => id} = params, socket) do
    profile = socket.assigns.current_profile

    with %Profile{} <- profile,
         {group_id, ""} <- Integer.parse(to_string(id)),
         %Group{} = group <- Social.get_visible_group(profile, group_id) do
      access = Social.get_group_access(profile, group)

      sections =
        GroupMenu.sections(group, access.member?, %{
          calendar?: calendar_tab?(group, access),
          polls?: polls_section?(group, access)
        })

      menu = %{
        group: group,
        access: access,
        sections: sections,
        shortcut: row_shortcut(socket, group, params["shortcut"]),
        mute: GroupMenu.mute_state(group, access.member?, muted_until(socket, group)),
        pin: GroupMenu.pin_state(group, profile, Social.group_pinned?(profile, group.id))
      }

      {:noreply, assign(socket, :group_row_menu, menu)}
    else
      _invisible -> {:noreply, socket}
    end
  end

  def handle_event("group_shortcut_remove", %{"id" => id}, socket) do
    profile = socket.assigns.current_profile

    with %Profile{} <- profile,
         {shortcut_id, ""} <- Integer.parse(to_string(id)),
         {:ok, _shortcut} <- Social.delete_group_shortcut(profile, shortcut_id) do
      {:noreply,
       socket
       |> assign(:group_row_menu, nil)
       |> put_flash(:info, gettext("The shortcut is gone; the group stays where it is."))
       |> schedule_refresh(:children)}
    else
      _refused ->
        {:noreply,
         socket
         |> assign(:group_row_menu, nil)
         |> put_flash(:error, gettext("This shortcut can't be removed."))}
    end
  end

  def handle_event("group_row_menu_close", _params, socket),
    do: {:noreply, assign(socket, :group_row_menu, nil)}

  # The browser sends the folders of the column it remembers open.
  def handle_event("group_sidebar_load", params, socket),
    do: {:noreply, GroupSidebar.load(socket, current_unread_overview(socket), params)}

  # A narrower screen opens the column's contents in a panel, with the same
  # folders open.
  def handle_event("group_sidebar_sheet", params, socket),
    do: {:noreply, GroupSidebar.open_sheet(socket, params)}

  def handle_event("group_sidebar_sheet_close", _params, socket),
    do: {:noreply, GroupSidebar.close_sheet(socket)}

  def handle_event("group_sidebar_toggle", %{"id" => id}, socket) do
    case Integer.parse(id) do
      {group_id, ""} -> {:noreply, GroupSidebar.toggle(socket, group_id)}
      _invalid -> {:noreply, socket}
    end
  end

  # Without an id, the next page of the column's top level.
  def handle_event("group_sidebar_more", params, socket) do
    case Integer.parse(Map.get(params, "id", "")) do
      {group_id, ""} -> {:noreply, GroupSidebar.more(socket, group_id)}
      _top_level -> {:noreply, GroupSidebar.more(socket, nil)}
    end
  end

  def handle_event("group_sidebar_search", %{"group_sidebar_search" => %{"q" => query}}, socket),
    do: {:noreply, GroupSidebar.search(socket, query)}

  def handle_event("group_sidebar_search", _params, socket), do: {:noreply, socket}

  def handle_event("clear_group_sidebar_search", _params, socket),
    do: {:noreply, GroupSidebar.search(socket, "")}

  # Pins a group (the open one, a row's, or one of the column) at the top of
  # the viewer's column of groups, or takes the pin off. The pages of the
  # profile hear of it (`{:group_pins_changed, _}`).
  def handle_event("group_pin", %{"id" => id, "pin" => pin}, socket) do
    profile = socket.assigns.current_profile
    socket = assign(socket, :group_row_menu, nil)

    with %Profile{} <- profile,
         {group_id, ""} <- Integer.parse(to_string(id)) do
      if pin in [true, "true"] do
        case Social.pin_group(profile, group_id) do
          :ok ->
            {:noreply, put_flash(socket, :info, gettext("The group is pinned to your groups."))}

          {:error, :too_many} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               gettext("You can pin up to %{count} groups.", count: PinnedGroups.max())
             )}

          {:error, _refused} ->
            {:noreply, socket}
        end
      else
        :ok = Social.unpin_group(profile, group_id)
        {:noreply, put_flash(socket, :info, gettext("The group is unpinned from your groups."))}
      end
    else
      _invalid -> {:noreply, socket}
    end
  end

  # A drag of a pinned group in the root's strip or in the viewer's column put
  # it elsewhere: the order is the profile's, and its pages hear of it
  # (`{:group_pins_changed, _}`).
  def handle_event("pinned_reorder", %{"ids" => ids} = params, socket) do
    {:noreply, reorder_pins(socket, ids, Map.get(params, "id"))}
  end

  def handle_event("pinned_reorder", _params, socket), do: {:noreply, socket}

  # The arrows on a pinned group's grip move it one place along the strip, or
  # up and down the column, for whoever does not drag.
  def handle_event("pinned_move", params, socket) do
    with %Profile{} = profile <- socket.assigns.current_profile,
         {:ok, group_id} <- pinned_id(params["id"]),
         {:ok, step} <- pinned_step(params["axis"], params["key"]),
         ids = Social.list_pinned_groups(profile) |> Enum.map(& &1.group.id),
         {:ok, moved} <- move_pin(ids, group_id, step) do
      {:noreply, reorder_pins(socket, moved, group_id)}
    else
      _not_a_move -> {:noreply, socket}
    end
  end

  # The open group's menu is drawn once its button is first pressed, and stays
  # drawn while the page is open.
  def handle_event("group_menu_open", _params, socket) do
    {:noreply, assign(socket, :group_menu_open?, true)}
  end

  # Silences a group (the open one, or a row's) for a while, or lets it speak
  # again ("off"). The pages of the profile hear of it and count again.
  def handle_event("group_mute", %{"id" => id, "for" => duration}, socket) do
    profile = socket.assigns.current_profile
    duration = if duration == "off", do: nil, else: duration

    with %Profile{} <- profile,
         {group_id, ""} <- Integer.parse(to_string(id)),
         %Group{} = group <- Social.get_visible_group(profile, group_id),
         {:ok, until} <- Social.set_group_mute(profile, group, duration) do
      message =
        if until,
          do: gettext("The group is muted."),
          else: gettext("The group's notifications are on again.")

      {:noreply, socket |> assign(:group_row_menu, nil) |> put_flash(:info, message)}
    else
      _refused ->
        {:noreply,
         socket
         |> assign(:group_row_menu, nil)
         |> put_flash(:error, gettext("Only the group's members can mute it."))}
    end
  end

  def handle_event("toggle_template_list", %{"workspace" => workspace}, socket) do
    open = if socket.assigns.template_list != workspace, do: workspace
    {:noreply, assign(socket, :template_list, open)}
  end

  def handle_event("save_edit_group", %{"group" => attrs} = params, socket) do
    current_profile = socket.assigns.current_profile
    group = socket.assigns.group

    {attrs, missing} =
      PostTemplates.Form.prepare(
        attrs,
        params["description_template"],
        edit_group_data(socket).description,
        socket.assigns.template_catalog
      )

    cond do
      not Access.can?(socket.assigns.access, :edit_group) ->
        {:noreply, put_flash(socket, :error, access_error_message(:not_permitted))}

      missing != [] ->
        {:noreply, refuse_edit_group(socket, attrs, missing)}

      match?({:error, _kind, _reason}, socket.assigns.edit_group_shape) ->
        {:noreply, socket |> rebuild_edit_group_form() |> assign(:edit_group_section, "location")}

      true ->
        base = edit_group_data(socket)
        attrs = edited_attrs(base, put_shape_draft(attrs, socket.assigns.edit_group_shape))

        if description_moved?(base, attrs, group) do
          {:noreply,
           put_flash(
             socket,
             :error,
             gettext(
               "The description changed in the meantime, perhaps with the kind of the group. Discard your changes and make them again."
             )
           )}
        else
          save_edit_group(socket, current_profile, group, attrs)
        end
    end
  end

  def handle_event("delete_group_data_values", _params, socket) do
    current_profile = socket.assigns.current_profile
    group = socket.assigns.group

    if not Access.can?(socket.assigns.access, :edit_group) do
      {:noreply, put_flash(socket, :error, access_error_message(:not_permitted))}
    else
      case Social.delete_group_data_values(current_profile, group) do
        {:ok, 0} ->
          {:noreply, put_flash(socket, :info, gettext("No data values to delete."))}

        {:ok, deleted_count} ->
          {:noreply,
           socket
           |> refresh_group_data()
           |> put_flash(
             :info,
             ngettext(
               "Deleted 1 data value.",
               "Deleted %{count} data values.",
               deleted_count,
               count: deleted_count
             )
           )}

        {:error, :not_permitted} ->
          {:noreply, put_flash(socket, :error, access_error_message(:not_permitted))}

        {:error, _reason} ->
          {:noreply, put_flash(socket, :error, gettext("Could not delete data values."))}
      end
    end
  end

  def handle_event("new_alt_description", _params, socket) do
    with_edit_group(socket, fn socket ->
      open_alt_description_form(socket, %GroupAltDescription{})
    end)
  end

  def handle_event("edit_alt_description", %{"id" => id}, socket) do
    with_alt_description(socket, id, &open_alt_description_form/2)
  end

  def handle_event("cancel_alt_description", _params, socket) do
    {:noreply, close_alt_description_form(socket)}
  end

  def handle_event(
        "validate_alt_description",
        %{"group_alt_description" => attrs} = params,
        socket
      ) do
    case socket.assigns.editing_alt_description do
      %GroupAltDescription{} = editing ->
        template = params["description_template"]

        {attrs, _missing} =
          PostTemplates.Form.prepare(
            attrs,
            template,
            editing.description,
            socket.assigns.template_catalog
          )

        changeset =
          editing
          |> Social.change_alt_description(attrs)
          |> Map.put(:action, :validate)

        {:noreply,
         socket
         |> assign(:alt_description_form, to_form(changeset))
         |> close_template_list(template)}

      nil ->
        {:noreply, socket}
    end
  end

  def handle_event("save_alt_description", %{"group_alt_description" => attrs} = params, socket) do
    editing = socket.assigns.editing_alt_description
    saved = editing && editing.description

    catalog = socket.assigns.template_catalog

    case PostTemplates.Form.prepare(attrs, params["description_template"], saved, catalog) do
      {attrs, missing} when missing == [] or is_nil(editing) ->
        save_alt_description(socket, editing, attrs)

      {attrs, missing} ->
        changeset =
          editing
          |> Social.change_alt_description(attrs)
          |> add_template_error(missing)
          |> Map.put(:action, :validate)

        {:noreply, assign(socket, :alt_description_form, to_form(changeset))}
    end
  end

  def handle_event("delete_alt_description", %{"id" => id}, socket) do
    with_alt_description(socket, id, fn socket, alt_description ->
      case Social.delete_alt_description(
             socket.assigns.current_profile,
             socket.assigns.group,
             alt_description
           ) do
        {:ok, _deleted} ->
          socket
          |> maybe_close_alt_description_form(alt_description)
          |> reload_alt_descriptions()
          |> put_flash(:info, gettext("Description deleted."))

        {:error, reason} ->
          put_flash(socket, :error, alt_description_error_message(reason))
      end
    end)
  end

  def handle_event("move_alt_description", %{"id" => id, "direction" => direction}, socket)
      when direction in ["up", "down"] do
    with_alt_description(socket, id, fn socket, alt_description ->
      case Social.move_alt_description(
             socket.assigns.current_profile,
             socket.assigns.group,
             alt_description,
             if(direction == "up", do: :up, else: :down)
           ) do
        {:ok, _moved} -> reload_alt_descriptions(socket)
        {:error, reason} -> put_flash(socket, :error, alt_description_error_message(reason))
      end
    end)
  end

  def handle_event("promote_alt_description", %{"id" => id}, socket) do
    with_alt_description(socket, id, fn socket, alt_description ->
      case Social.promote_alt_description(
             socket.assigns.current_profile,
             socket.assigns.group,
             alt_description,
             gettext("Description"),
             # The confirm said so when only some roles saw it.
             open: true
           ) do
        {:ok, group, _demoted} ->
          socket
          |> close_alt_description_form()
          |> assign(:group, group)
          |> assign(:edit_group_form, edit_group_form(group, "edit_group"))
          |> reset_location_draft(true)
          |> reload_alt_descriptions()
          |> put_flash(:info, gettext("The description is now the default."))

        {:error, reason} ->
          put_flash(socket, :error, alt_description_error_message(reason))
      end
    end)
  end

  def handle_event("delete_alt_description_data_values", %{"id" => id}, socket) do
    with_alt_description(socket, id, fn socket, alt_description ->
      case Social.delete_group_data_values(
             socket.assigns.current_profile,
             socket.assigns.group,
             alt_description
           ) do
        {:ok, 0} ->
          put_flash(socket, :info, gettext("No data values to delete."))

        {:ok, deleted_count} ->
          put_flash(
            socket,
            :info,
            ngettext(
              "Deleted 1 data value.",
              "Deleted %{count} data values.",
              deleted_count,
              count: deleted_count
            )
          )

        {:error, reason} ->
          put_flash(socket, :error, alt_description_error_message(reason))
      end
    end)
  end

  def handle_event("set_edit_group_description_open", %{"open" => open}, socket) do
    {:noreply, assign(socket, :description_details_open, open == "true")}
  end

  def handle_event(
        "suggest_invite_profiles",
        %{"invite" => %{"identifier" => identifier}},
        socket
      ) do
    identifier = String.trim(identifier || "")
    profile = socket.assigns.current_profile

    # Past the limit the box only stops suggesting.
    suggestions =
      if profile && RateLimit.hit(:profile_search, profile.id) == :ok,
        do: invite_profile_suggestions(profile, socket.assigns.group, identifier),
        else: []

    {:noreply,
     socket
     |> assign(:invite_form, invite_form(identifier))
     |> assign(:invite_profile_suggestions, suggestions)}
  end

  def handle_event("select_invite_profile", %{"username" => username}, socket) do
    username = String.trim(username || "")

    {:noreply,
     socket
     |> assign(:invite_form, invite_form(username))
     |> assign(:invite_profile_suggestions, [])}
  end

  def handle_event("clear_invite_profile_suggestions", _params, socket) do
    {:noreply, assign(socket, :invite_profile_suggestions, [])}
  end

  def handle_event("invite", %{"invite" => %{"identifier" => identifier}}, socket) do
    current_profile = socket.assigns.current_profile
    group = socket.assigns.group

    if not socket.assigns.is_member do
      {:noreply, put_flash(socket, :error, gettext("You must be a member to invite."))}
    else
      identifier = String.trim(identifier || "")

      socket =
        socket
        |> assign(:invite_form, invite_form(identifier))
        |> assign(
          :invite_profile_suggestions,
          invite_profile_suggestions(current_profile, group, identifier)
        )

      account_id = socket.assigns.current_scope.account.id

      case invite_group_identifier(current_profile, account_id, group, identifier) do
        {:ok, message} ->
          {:noreply,
           socket
           |> assign(:invite_form, empty_invite_form())
           |> assign(:invite_profile_suggestions, [])
           |> update(:invite_form_version, &(&1 + 1))
           |> put_flash(:info, message)}

        {:error, :blank_identifier} ->
          {:noreply, put_flash(socket, :error, gettext("Username or email is required."))}

        {:error, :invalid_email} ->
          {:noreply, put_flash(socket, :error, gettext("Enter a valid email address."))}

        {:error, :profile_not_found} ->
          {:noreply, put_flash(socket, :error, gettext("No profile found with that username."))}

        {:error, :inviter_not_a_member} ->
          {:noreply, put_flash(socket, :error, gettext("You must be a member to invite."))}

        {:error, :cannot_invite_self} ->
          {:noreply, put_flash(socket, :error, gettext("You cannot invite yourself."))}

        {:error, :blocked} ->
          {:noreply, put_flash(socket, :error, gettext("That profile is blocked in this group."))}

        {:error, reason} when reason in [:not_permitted, :direct_group] ->
          {:noreply, put_flash(socket, :error, access_error_message(reason))}

        {:error, :rate_limited, retry_after} ->
          {:noreply, put_flash(socket, :error, RateLimited.message(retry_after))}

        {:error, %Ecto.Changeset{}} ->
          {:noreply, put_flash(socket, :error, gettext("An invitation is already pending."))}

        {:error, _reason} ->
          {:noreply, put_flash(socket, :error, gettext("Could not send invitation."))}
      end
    end
  end

  def handle_event("invite_account", _params, socket) do
    {:noreply, push_navigate(socket, to: ~p"/accounts/register")}
  end

  # Replies to the composer's `.MentionComposer` hook.
  def handle_event("suggest_mentions", %{"query" => query}, socket) when is_binary(query) do
    items =
      socket.assigns.current_profile
      |> Social.list_mention_candidates(socket.assigns.group, query)
      |> Enum.map(&mention_candidate_payload/1)

    {:reply, %{items: items}, socket}
  end

  def handle_event("suggest_mentions", _params, socket), do: {:reply, %{items: []}, socket}

  def handle_event("validate_role", %{"group_role" => attrs}, socket) do
    form =
      %GroupRole{}
      |> Social.change_group_role(attrs)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, :new_role_form, form)}
  end

  def handle_event("create_role", %{"group_role" => attrs}, socket) do
    case Social.create_group_role(socket.assigns.current_profile, socket.assigns.group, attrs) do
      {:ok, role} ->
        {:noreply,
         socket
         |> assign(:new_role_form, empty_new_role_form())
         |> put_flash(:info, gettext("Role %{name} added.", name: role.name))
         |> reload_access()}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :new_role_form, to_form(Map.put(changeset, :action, :insert)))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, access_error_message(reason))}
    end
  end

  def handle_event("rename_role", %{"role" => %{"key" => key} = attrs}, socket) do
    case Social.rename_group_role(
           socket.assigns.current_profile,
           socket.assigns.group,
           key,
           attrs
         ) do
      {:ok, _role} ->
        {:noreply, socket |> put_flash(:info, gettext("Role renamed.")) |> reload_access()}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, put_flash(socket, :error, changeset_error_message(changeset))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, access_error_message(reason))}
    end
  end

  def handle_event("delete_role", %{"key" => key}, socket) do
    case Social.delete_group_role(socket.assigns.current_profile, socket.assigns.group, key) do
      {:ok, role} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Role %{name} deleted.", name: role.name))
         |> reload_access()}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, access_error_message(reason))}
    end
  end

  def handle_event(
        "set_role_permission",
        %{"key" => key, "permission" => permission, "state" => state},
        socket
      ) do
    with permission when not is_nil(permission) <- parse_permission(permission),
         state when not is_nil(state) <- parse_permission_state(state),
         {:ok, _role} <-
           Social.set_group_role_permission(
             socket.assigns.current_profile,
             socket.assigns.group,
             key,
             permission,
             state
           ) do
      {:noreply, reload_access(socket)}
    else
      {:error, reason} -> {:noreply, put_flash(socket, :error, access_error_message(reason))}
      _ -> {:noreply, put_flash(socket, :error, access_error_message(:invalid_permission))}
    end
  end

  # How a role is had, as an admin writes it in the statute.
  def handle_event("set_role_request_rule", %{"rule" => %{"key" => key} = rule}, socket) do
    case Social.set_role_request_rule(
           socket.assigns.current_profile,
           socket.assigns.group,
           key,
           RequestRules.params(:role, rule)
         ) do
      {:ok, _role} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Saved how the role is had."))
         |> reload_access()}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, put_flash(socket, :error, rule_error_message(changeset))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, access_error_message(reason))}
    end
  end

  # How a request to join is decided: the group's rule, set by an admin.
  def handle_event("set_join_rule", %{"rule" => rule}, socket) do
    case Social.set_join_rule(
           socket.assigns.current_profile,
           socket.assigns.group,
           RequestRules.params(:join, rule)
         ) do
      {:ok, group} ->
        {:noreply,
         socket
         |> assign(:group, group)
         |> put_flash(:info, gettext("Saved how a request to join is decided."))}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, put_flash(socket, :error, rule_error_message(changeset))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, access_error_message(reason))}
    end
  end

  def handle_event("create_own_manifest", _params, socket) do
    case Social.create_own_group_manifest(socket.assigns.current_profile, socket.assigns.group) do
      {:ok, _manifest} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("This group now has its own manifest."))
         |> reload_access()}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, access_error_message(reason))}
    end
  end

  def handle_event("revert_manifest", _params, socket) do
    case Social.revert_to_inherited_group_manifest(
           socket.assigns.current_profile,
           socket.assigns.group
         ) do
      {:ok, _manifest} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("This group uses its parent's roles again."))
         |> reload_access()}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, access_error_message(reason))}
    end
  end

  # An editor takes up again an instance of an app's process that failed.
  def handle_event("toggle_member_role", %{"profile-id" => profile_id, "key" => key}, socket) do
    current_profile = socket.assigns.current_profile
    group = socket.assigns.group

    with {profile_id, ""} <- Integer.parse(profile_id),
         :ok <- toggle_member_role(current_profile, group, profile_id, key) do
      {:noreply, socket |> reload_access() |> restream_member(profile_id)}
    else
      {:error, reason} -> {:noreply, put_flash(socket, :error, access_error_message(reason))}
      _ -> {:noreply, put_flash(socket, :error, gettext("Profile not found."))}
    end
  end

  # Admins come by election from now on: only an admin may say so.
  def handle_event("set_elects_admins", _params, socket) do
    case Social.set_elects_admins(socket.assigns.current_profile, socket.assigns.group, true) do
      {:ok, group} ->
        {:noreply,
         socket
         |> assign(:group, group)
         |> put_flash(:info, gettext("The group now elects its admins."))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, access_error_message(reason))}
    end
  end

  defp toggle_member_role(current_profile, group, profile_id, key) do
    role_keys = Map.get(Access.role_keys_by_profile(group, [profile_id]), profile_id, [])

    result =
      if key in role_keys,
        do: Social.unassign_group_member_role(current_profile, group, profile_id, key),
        else: Social.assign_group_member_role(current_profile, group, profile_id, key)

    case result do
      {:ok, _member_role} -> :ok
      other -> other
    end
  end

  @impl true
  def handle_info({:group_updated, _group_id}, %{assigns: %{current_profile: nil}} = socket) do
    {:noreply, socket}
  end

  def handle_info({:group_updated, group_id}, socket) when socket.assigns.group.id == group_id do
    {:noreply, schedule_refresh(socket, :group)}
  end

  def handle_info({:group_updated, _group_id}, socket), do: {:noreply, socket}

  # The group's own templates changed (`GroupTemplates`); those of the groups
  # above are read again when the edit tab opens.
  def handle_info({:group_templates_updated, group_id}, socket)
      when socket.assigns.group.id == group_id do
    {:noreply, TemplatesState.load(socket, socket.assigns.group, socket.assigns.active_tab)}
  end

  def handle_info({:group_templates_updated, _group_id}, socket), do: {:noreply, socket}

  # Who belongs to the group, asks to join or is blocked changed: the header
  # takes the numbers from the message, and only a list on screen is read
  # again (`Social.broadcast_group_members_changed/3`).
  def handle_info({:group_members_changed, group_id, change}, socket)
      when socket.assigns.group.id == group_id and not is_nil(socket.assigns.current_profile) do
    {:noreply, apply_members_changed(socket, change)}
  end

  def handle_info({:group_members_changed, _group_id, _change}, socket), do: {:noreply, socket}

  # The viewer itself joined or left this group (`ProfileAuth` passes it on):
  # what it may see and do changed, so the page reads itself again.
  def handle_info(
        {:group_membership_changed, profile_id, group_id, _change},
        %{assigns: %{current_profile: %{id: profile_id}, group: %{id: group_id}}} = socket
      ) do
    {:noreply, schedule_refresh(socket, :group)}
  end

  def handle_info({:group_membership_changed, _profile_id, _group_id, _change}, socket),
    do: {:noreply, socket}

  # A sub-group of this group was created, changed or deleted
  # (`Social.broadcast_child_group_changed/3`): only a list that shows it, or
  # could now, is read again.
  def handle_info({:child_group_changed, group_id, child}, socket)
      when socket.assigns.group.id == group_id and not is_nil(socket.assigns.current_profile) do
    socket = tell_app_children_changed(socket)

    if child_on_list?(socket, child),
      do: {:noreply, schedule_refresh(socket, :children)},
      else: {:noreply, socket}
  end

  def handle_info({:child_group_changed, _group_id, _child}, socket), do: {:noreply, socket}

  # The sheet over the app lost its group: deleted, or no longer the viewer's to see.
  def handle_info({:group_sheet_gone, group_id}, socket),
    do: {:noreply, GroupSheet.gone(socket, group_id)}

  def handle_info({:group_reactions_updated, group_id}, socket)
      when socket.assigns.group.id == group_id do
    {:noreply, schedule_refresh(socket, :group_reactions)}
  end

  def handle_info({:group_reactions_updated, _group_id}, socket), do: {:noreply, socket}

  # The pills come with the message; only whether they are the viewer's own
  # stays the page's (`Components.keep_own_reactions/3`).
  def handle_info(
        {:group_reactions_updated, group_id, %{reactions: reactions, change: change}},
        socket
      )
      when socket.assigns.group.id == group_id do
    {:noreply,
     assign(
       socket,
       :group_reactions,
       Components.keep_own_reactions(
         Map.get(socket.assigns, :group_reactions, []),
         reactions,
         change,
         socket.assigns.current_profile
       )
     )}
  end

  def handle_info({:group_reactions_updated, _group_id, _update}, socket), do: {:noreply, socket}

  # A manifest or role assignment changed: permissions are recomputed with the
  # group reload, which also re-renders streamed values and members.
  def handle_info(
        {:group_roles_updated, _group_id},
        %{assigns: %{current_profile: nil}} = socket
      ),
      do: {:noreply, socket}

  def handle_info({:group_roles_updated, group_id}, socket)
      when socket.assigns.group.id == group_id do
    {:noreply, schedule_refresh(socket, :group)}
  end

  def handle_info({:group_roles_updated, _group_id}, socket), do: {:noreply, socket}

  def handle_info({:group_description_updated, group_id}, socket)
      when socket.assigns.group.id == group_id do
    {:noreply, assign(socket, :group, Social.get_group!(group_id))}
  end

  def handle_info({:group_description_updated, _group_id}, socket), do: {:noreply, socket}

  # The group too: a promotion swaps its description and deleting the home
  # description clears its pointer.
  def handle_info({:alt_descriptions_updated, group_id}, socket)
      when socket.assigns.group.id == group_id do
    {:noreply,
     socket
     |> assign(:group, Social.get_group!(group_id))
     |> reload_alt_descriptions()}
  end

  def handle_info({:alt_descriptions_updated, _group_id}, socket), do: {:noreply, socket}

  def handle_info(:flush_refresh, socket) do
    {:noreply, flush_refresh(socket)}
  end

  def handle_info(:flush_read_marker, socket) do
    {:noreply, socket |> put_private(:read_marker_scheduled?, false) |> flush_read_marker()}
  end

  def handle_info({:calendar, message}, socket), do: CalendarState.handle_info(message, socket)

  # The group's own notices topic, and the profile's (`PotokIde.Notices`).
  def handle_info({:group_notices, message}, socket),
    do: NoticesState.handle_info(message, socket)

  def handle_info({:notices, message}, socket) do
    {:noreply, socket} = NoticesState.handle_profile_message(message, socket)
    {:noreply, socket |> follows_changed(message) |> notices_changed(message)}
  end

  def handle_info({:processes, message}, socket),
    do: ProcessesState.handle_info(message, socket)

  def handle_info({:polls, message}, socket) do
    {:noreply, socket} = PollsState.handle_info(message, socket)
    {:noreply, refresh_polls_section(socket, message)}
  end

  # From the tag editor, or a public tag changed by another member.
  def handle_info({:tags_changed, kind, item_id}, socket) do
    {:noreply,
     socket
     |> apply_tags_changed(kind, item_id)
     |> TagEditor.refresh(kind, item_id)}
  end

  def handle_info({:value_created, group_id, %Value{} = value}, socket)
      when socket.assigns.group.id == group_id do
    {:noreply, apply_value_created(socket, value)}
  end

  def handle_info({:value_created, _group_id, _value}, socket), do: {:noreply, socket}

  def handle_info({:data_value_created, group_id, %Value{} = value}, socket)
      when socket.assigns.group.id == group_id do
    {:noreply, AppHost.announce_new_data_value(socket, value)}
  end

  def handle_info({:data_value_created, _group_id, _value}, socket), do: {:noreply, socket}

  # An app's live room (`AppLive`): a message from another page, and who is in it.
  def handle_info({:app_live, topic, message}, socket),
    do: {:noreply, AppLive.deliver(socket, topic, message)}

  def handle_info(%Phoenix.Socket.Broadcast{event: "presence_diff", topic: topic}, socket),
    do: {:noreply, AppLive.presence_changed(socket, topic)}

  def handle_info({:app_value, group_id, event, payload}, socket)
      when socket.assigns.group.id == group_id do
    socket = AppValues.announce(socket, event, payload)

    # Saving an app's rules starts and stops its processes, editors draw
    # theirs, and their instances move.
    socket =
      if event in [:config, :process, :drawn_process],
        do: schedule_refresh(socket, :group_processes),
        else: socket

    # A run that came to ask the viewer a form opens it for them, and a
    # decision an app asks for goes away once someone made it.
    socket =
      if event == :process,
        do: socket |> ProcessForm.moved(payload) |> AppDecision.moved(payload),
        else: socket

    {:noreply, ProcessesState.app_value(socket, event, payload)}
  end

  def handle_info({:app_value, _group_id, _event, _payload}, socket), do: {:noreply, socket}

  def handle_info({:value_updated, group_id, %Value{} = value}, socket)
      when socket.assigns.group.id == group_id do
    {:noreply, apply_value_updated(socket, value)}
  end

  def handle_info({:value_updated, _group_id, _value}, socket), do: {:noreply, socket}

  def handle_info({:value_reacted, group_id, %Value{} = value, change}, socket)
      when socket.assigns.group.id == group_id do
    {:noreply, apply_value_reacted(socket, value, change)}
  end

  def handle_info({:value_reacted, _group_id, _value, _change}, socket), do: {:noreply, socket}

  def handle_info({:value_deleted, group_id, value_id}, socket)
      when socket.assigns.group.id == group_id do
    {:noreply, apply_value_deleted(socket, value_id)}
  end

  def handle_info({:value_deleted, _group_id, _value_id}, socket), do: {:noreply, socket}

  def handle_info({:group_deleted, group_id, parent_id}, socket)
      when socket.assigns.group.id == group_id do
    {:noreply,
     socket
     |> put_flash(:info, gettext("Group deleted."))
     |> push_navigate(to: delete_group_redirect_path(parent_id))}
  end

  def handle_info({:group_deleted, _group_id, _parent_id}, socket), do: {:noreply, socket}

  def handle_info({:group_deletion, _event, _detail} = message, socket),
    do: {:noreply, GroupDeletionDialog.handle_info(message, socket)}

  def handle_info({:group_deletion, :progress, _done, _total} = message, socket),
    do: {:noreply, GroupDeletionDialog.handle_info(message, socket)}

  def handle_info({:presence_changed, topic, key, online?}, socket) do
    with true <- topic == Social.group_presence_topic(socket.assigns.group),
         {profile_id, ""} <- Integer.parse(key) do
      {:noreply, apply_presence_change(socket, profile_id, online?)}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_info({:profile_invitations_updated, _profile_id}, socket), do: {:noreply, socket}

  def handle_info({:profile_share_invitations_updated, _profile_id}, socket),
    do: {:noreply, socket}

  def handle_info({:pending_invitations_count_updated, _profile_id, _count}, socket),
    do: {:noreply, socket}

  # The requests the viewer decides changed: the news among the sub-groups
  # count them.
  def handle_info({:profile_group_join_requests_updated, _profile_id}, socket),
    do: {:noreply, news_changed(socket)}

  # What waits for the viewer in some group's processes changed: the rows of
  # the groups it stands in show it again.
  def handle_info(
        {:group_mute_changed, profile_id, _group_id},
        %{assigns: %{current_profile: %{id: profile_id}}} = socket
      ) do
    {:noreply,
     socket
     |> assign_mutes(socket.assigns.group)
     |> refresh_unread_counts()
     |> reload_children()}
  end

  def handle_info({:group_mute_changed, _profile_id, _group_id}, socket), do: {:noreply, socket}

  # The profile pinned or unpinned a group, here or on another page.
  def handle_info(
        {:group_pins_changed, profile_id},
        %{assigns: %{current_profile: %{id: profile_id}}} = socket
      ) do
    {:noreply,
     socket
     |> put_private(:pinned_group_ids, Social.pinned_group_ids(socket.assigns.current_profile))
     |> assign_pinned(socket.assigns.group)
     |> reload_root_pins()
     |> GroupSidebar.pins_changed()}
  end

  def handle_info({:group_pins_changed, _profile_id}, socket), do: {:noreply, socket}

  # What the profile scheduled changed, here, on another page, or as it went out.
  def handle_info(
        {:scheduled_values_changed, profile_id, group_id, sent_value_id},
        %{assigns: %{current_profile: %{id: profile_id}, group: %{id: group_id}}} = socket
      ),
      do: {:noreply, Scheduling.changed(socket, sent_value_id)}

  def handle_info({:scheduled_values_changed, _profile_id, _group_id, _value_id}, socket),
    do: {:noreply, socket}

  # The panel opened before the column had loaded (`GroupSidebar.open_sheet/2`).
  def handle_info({:group_sidebar_load, params}, socket),
    do: {:noreply, GroupSidebar.load(socket, current_unread_overview(socket), params)}

  # An app on the page hears of it too, and reads what waits again. A run
  # that moves asks up to 500 people at once, so their pages count a moment
  # later, spread.
  def handle_info({:profile_waiting_updated, _profile_id}, socket),
    do: {:noreply, schedule_refresh(socket, :waiting)}

  def handle_info({:pending_group_join_requests_count_updated, _profile_id, _count}, socket),
    do: {:noreply, socket}

  def handle_info({:email, _email}, socket), do: {:noreply, socket}

  def handle_info(
        {:group_unread_counts_updated, profile_id, _group_id},
        %{assigns: %{current_profile: %{id: current_profile_id}}} = socket
      )
      when profile_id == current_profile_id do
    {:noreply, schedule_refresh(socket, :unread)}
  end

  def handle_info({:group_unread_counts_updated, _profile_id, _group_id}, socket),
    do: {:noreply, socket}

  def handle_info({:group_members_unread_changed, _group_id}, socket),
    do: {:noreply, schedule_refresh(socket, :unread)}

  # A deleted value leaves the counts that held it, with no query
  # (`Social.remove_unread_value/3`); one still waiting to be added is dropped.
  def handle_info({:group_value_removed, group_id, value_id, creator_id}, socket),
    do: {:noreply, uncount_removed_value(socket, group_id, value_id, creator_id)}

  # The profile's own value (`ProfileAuth` passes it on for the lists) only
  # changes the group's row; anyone else's is also one more unread.
  def handle_info(
        {:group_value_unread, %{creator_id: creator_id} = unread},
        %{assigns: %{current_profile: %{id: creator_id}}} = socket
      ) do
    {:noreply,
     socket
     |> note_child_last_value(unread.group_id, unread[:preview], unread.inserted_at)
     |> GroupSidebar.noted(unread.group_id, unread[:preview], unread.inserted_at)
     |> schedule_refresh(:child_previews)}
  end

  # A value in the chat on screen is already read (`insert_created_value/2`
  # marked it), so it counts nowhere and waits for no refresh: only its row
  # in the sidebar moves. It is the page's own group, never one of its
  # loaded sub-groups. In a busy group this is every post for every viewer.
  def handle_info({:group_value_unread, unread}, socket) do
    if shown_chat_value?(socket, unread) do
      {:noreply,
       GroupSidebar.noted(socket, unread.group_id, unread[:preview], unread.inserted_at)}
    else
      {:noreply,
       socket
       |> note_child_last_value(unread.group_id, unread[:preview], unread.inserted_at)
       |> GroupSidebar.noted(unread.group_id, unread[:preview], unread.inserted_at)
       |> put_private(:pending_unread_values, [unread | pending_unread_values(socket)])
       |> schedule_refresh(:unread_values)}
    end
  end

  def handle_info({:group_last_value_changed, group_id, preview, last_value_at}, socket) do
    {:noreply,
     socket
     |> note_child_last_value(group_id, preview, last_value_at)
     |> GroupSidebar.noted(group_id, preview, last_value_at)
     |> schedule_refresh(:child_previews)}
  end

  def handle_info({:account_profiles_updated, account_id}, socket)
      when socket.assigns.current_scope.account.id == account_id do
    ProfileAuth.handle_current_profile_change(
      socket,
      fn socket, current_profile ->
        group = Social.get_group!(socket.assigns.group.id)
        access = Social.get_group_access(current_profile, group)

        if can_view_group?(group, access.member?) do
          {:noreply,
           socket
           |> assign_access(access)
           |> NoticesState.reload(group, access)
           |> load_group_data(group)
           |> sync_group_presence()}
        else
          {:noreply,
           socket
           |> put_flash(:error, gettext("You do not have access to that group."))
           |> push_navigate(to: ~p"/groups")}
        end
      end,
      fn socket ->
        {:noreply, push_navigate(socket, to: ~p"/profiles")}
      end
    )
  end

  def handle_info({:account_profiles_updated, _account_id}, socket), do: {:noreply, socket}

  # A message no clause above knows (one that ProfileAuth passes on, or one a
  # newer server sends during a deploy) is left alone, not a crash.
  def handle_info(_message, socket), do: {:noreply, socket}

  # Leaving the page (navigation or a closed tab) writes the read marker the
  # page still holds.
  @impl true
  def terminate(_reason, socket) do
    flush_read_marker(socket)
    :ok
  end

  defp load_group_data(socket, group, active_tab \\ nil) do
    active_tab =
      active_tab ||
        normalize_active_tab(Map.get(socket.assigns, :active_tab), group, socket.assigns.access)

    sub_groups_kind =
      socket.assigns
      |> Map.get(:sub_groups_kind, normalize_sub_groups_kind(nil, group))
      |> normalize_sub_groups_kind(group)

    socket =
      socket
      |> assign_group_path(group)
      |> assign(:group, group)
      |> assign(:active_tab, active_tab)
      |> assign(:calendar_tab?, calendar_tab?(group, socket.assigns.access))
      |> assign(:polls_section?, polls_section?(group, socket.assigns.access))
      |> assign(:sub_groups_kind, sub_groups_kind)

    # The first, disconnected render shows only the header. The panel and
    # the counts load once the socket connects, so a page view queries them
    # once instead of twice.
    if connected?(socket) do
      load_group_panel(socket, group, active_tab)
    else
      assign(socket, :loaded?, false)
    end
  end

  defp load_group_panel(socket, group, active_tab) do
    socket = maybe_mark_group_values_read(socket, group, active_tab)
    # One unread overview orders the sub-groups and feeds every count.
    overview = Social.unread_overview(socket.assigns.current_profile)

    socket
    |> assign(:loaded?, true)
    |> assign_mutes(group)
    |> assign_pinned(group)
    |> load_root_pins(group)
    |> put_unread_overview(overview)
    |> assign(:group_waiting_counts, waiting_overview(socket))
    |> load_member_summary(group)
    |> load_join_request_data(group, active_tab)
    |> maybe_load_children(group, active_tab, overview)
    |> assign_child_pending_join_request_counts()
    |> maybe_load_members(group, active_tab)
    |> maybe_load_values(group, active_tab)
    |> Scheduling.maybe_load(group, active_tab)
    |> maybe_load_files(group, active_tab)
    |> CalendarState.maybe_load(group, active_tab)
    |> RootMapState.maybe_load(group, active_tab)
    |> maybe_load_group_location(group, active_tab)
    |> PollsState.maybe_load(group, active_tab)
    |> NoticesState.maybe_load(group, active_tab)
    |> ProcessesState.assign_available()
    |> ProcessesState.assign_waiting()
    |> ProcessesState.maybe_load(group, active_tab)
    |> maybe_load_roles(group, active_tab)
    |> maybe_load_access_overview(group, active_tab)
    |> HistoryState.maybe_load(group, active_tab)
    |> maybe_load_thread_origin(group, active_tab)
    |> maybe_load_alt_descriptions(group, active_tab)
    |> TemplatesState.load(group, active_tab)
    |> assign_group_tags(group)
    |> assign_group_reactions()
    |> assign(:root_group_unread_count, overview.total)
    |> assign_group_unread_counts(overview)
    |> maybe_push_root_group_unread_count()
    |> maybe_load_value_parent_options(group, active_tab)
  end

  defp refresh_group_data(socket) do
    load_group_data(socket, socket.assigns.group, socket.assigns.active_tab)
  end

  # The path only changes with the group or the viewing profile, so tab switches
  # and refreshes reuse it instead of querying the ancestors again.
  defp assign_group_path(
         %{assigns: %{group_path_for: {group, profile}, current_profile: profile}} = socket,
         group
       ),
       do: socket

  defp assign_group_path(socket, group) do
    profile = socket.assigns.current_profile
    path = Social.list_visible_group_path_for_profile(group, profile)

    socket
    |> assign(:group_path, path)
    |> assign(:group_path_for, {group, profile})
  end

  # A value posted in a big group fans out `group_updated` / unread broadcasts
  # to every member; collecting them for a moment turns a burst into one reload.
  defp schedule_refresh(socket, kind) do
    socket = put_private(socket, :pending_refresh, MapSet.put(pending_refresh(socket), kind))

    case refresh_debounce_ms() do
      0 -> flush_refresh(socket)
      delay -> schedule_flush(socket, delay + refresh_spread_ms(kind))
    end
  end

  # One flush covers every pending kind. A kind that should not wait as long
  # as the flush already planned sets an earlier one; the later timer then
  # finds nothing to do, or flushes what came since a little early.
  defp schedule_flush(socket, delay) do
    due_at = System.monotonic_time(:millisecond) + delay

    case socket.private[:refresh_due_at] do
      planned when is_integer(planned) and planned <= due_at ->
        socket

      _planned ->
        Process.send_after(self(), :flush_refresh, delay)
        put_private(socket, :refresh_due_at, due_at)
    end
  end

  defp pending_refresh(socket), do: socket.private[:pending_refresh] || MapSet.new()
  defp pending_unread_values(socket), do: socket.private[:pending_unread_values] || []

  defp refresh_debounce_ms, do: @refresh_debounce_ms

  defp refresh_spread_ms(:unread), do: :rand.uniform(@unread_refresh_spread_ms)
  defp refresh_spread_ms(:unread_values), do: :rand.uniform(@unread_values_spread_ms)
  defp refresh_spread_ms(:children), do: :rand.uniform(@children_refresh_spread_ms)
  defp refresh_spread_ms(:group), do: :rand.uniform(@group_refresh_spread_ms)

  defp refresh_spread_ms(kind)
       when kind in [
              :members,
              :member_summary,
              :waiting,
              :group_processes,
              :polls_section,
              :access_overview
            ],
       do: :rand.uniform(@members_refresh_spread_ms)

  defp refresh_spread_ms(_kind), do: 0

  # `:unread_values` are values posted since the last count, added without a
  # query; a reload or a recount counts them anyway.
  defp flush_refresh(socket) do
    pending = pending_refresh(socket)

    socket =
      socket
      |> put_private(:pending_refresh, MapSet.new())
      |> put_private(:refresh_due_at, nil)

    # On their own, as `cond` takes one branch and any kind can come with these.
    socket =
      if MapSet.member?(pending, :group_reactions) and not MapSet.member?(pending, :group),
        do: refresh_group_reactions_or_retry(socket),
        else: socket

    socket =
      if MapSet.member?(pending, :children) and not MapSet.member?(pending, :group),
        do: reload_children_or_retry(socket),
        else: socket

    socket =
      if MapSet.member?(pending, :member_summary) and not MapSet.member?(pending, :group),
        do: reload_member_summary_or_retry(socket),
        else: socket

    socket =
      if MapSet.member?(pending, :members) and not MapSet.member?(pending, :group),
        do: reload_member_lists_or_retry(socket),
        else: socket

    # Members came, went or were blocked: the counts and the history change.
    socket =
      if MapSet.member?(pending, :access_overview) and not MapSet.member?(pending, :group),
        do:
          maybe_load_access_overview(
            socket,
            socket.assigns.group,
            socket.assigns.active_tab
          ),
        else: socket

    socket =
      if MapSet.member?(pending, :waiting) and not MapSet.member?(pending, :group),
        do: refresh_waiting_or_retry(socket),
        else: socket

    socket =
      if MapSet.member?(pending, :group_processes) and not MapSet.member?(pending, :group),
        do: assign_group_processes(socket),
        else: socket

    socket =
      if MapSet.member?(pending, :polls_section) and not MapSet.member?(pending, :group),
        do:
          assign(
            socket,
            :polls_section?,
            polls_section?(socket.assigns.group, socket.assigns.access)
          ),
        else: socket

    socket =
      cond do
        MapSet.member?(pending, :group) -> reload_current_group(socket)
        MapSet.member?(pending, :unread) -> refresh_unread_counts_or_retry(socket)
        MapSet.member?(pending, :unread_values) -> add_unread_values(socket)
        true -> socket
      end

    stream_child_previews(socket)
  end

  # A loaded sub-group's row takes a new, edited or deleted newest value at
  # once, in memory (`loaded_children`), and is sent once the burst is over,
  # whichever of the branches above ran: some re-send only the rows whose
  # count changed, and the profile's own values change none.
  defp note_child_last_value(socket, group_id, preview, last_value_at) do
    case Enum.find_index(socket.assigns.loaded_children, &(&1.id == group_id)) do
      nil ->
        socket

      index ->
        socket
        |> update(:loaded_children, fn children ->
          List.update_at(
            children,
            index,
            &%{&1 | last_value: preview, last_value_at: last_value_at}
          )
        end)
        |> put_private(:child_preview_ids, MapSet.put(child_preview_ids(socket), group_id))
    end
  end

  # The rows go where the newest value puts them now, as `add_unread_values/1`
  # moves them.
  defp child_preview_ids(socket), do: socket.private[:child_preview_ids] || MapSet.new()

  defp stream_child_previews(socket) do
    ids = child_preview_ids(socket)
    %{group: group, active_tab: active_tab, loaded_children: loaded_children} = socket.assigns
    socket = put_private(socket, :child_preview_ids, MapSet.new())

    cond do
      MapSet.size(ids) == 0 or not needs_children?(group, active_tab) or
          socket.assigns.sub_groups_view == "tree" ->
        socket

      overview = socket.assigns.unread_overview ->
        stream_moved_children(socket, Social.sort_child_groups(loaded_children, overview), ids)

      true ->
        loaded_children
        |> Enum.filter(&MapSet.member?(ids, &1.id))
        |> Enum.reduce(socket, &stream_insert(&2, :children, &1))
    end
  end

  # The counts refresh in the background, so one that finds no free database
  # connection is tried again a little later instead of crashing the page,
  # whose remount would cost the database far more.
  defp refresh_unread_counts_or_retry(socket) do
    refresh_unread_counts(socket)
  rescue
    DBConnection.ConnectionError -> schedule_refresh(socket, :unread)
  end

  defp refresh_group_reactions_or_retry(socket) do
    assign_group_reactions(socket)
  rescue
    DBConnection.ConnectionError -> schedule_refresh(socket, :group_reactions)
  end

  defp reload_children_or_retry(socket) do
    reload_children(socket)
  rescue
    DBConnection.ConnectionError -> schedule_refresh(socket, :children)
  end

  defp refresh_waiting_or_retry(socket) do
    socket
    |> refresh_group_waiting_counts()
    |> AppHost.push("app_waiting_changed", %{})
  rescue
    DBConnection.ConnectionError -> schedule_refresh(socket, :waiting)
  end

  defp reload_member_summary_or_retry(socket) do
    load_member_summary(socket, socket.assigns.group)
  rescue
    DBConnection.ConnectionError -> schedule_refresh(socket, :member_summary)
  end

  # The members tab's lists: members, join requests and blocks.
  defp reload_member_lists_or_retry(socket) do
    %{group: group, active_tab: active_tab} = socket.assigns

    socket
    |> load_join_request_data(group, active_tab)
    |> maybe_load_members(group, active_tab)
  rescue
    DBConnection.ConnectionError -> schedule_refresh(socket, :members)
  end

  # What `Social.broadcast_group_members_changed/3` sent. The numbers, when
  # they came, are the header's; the profile the change is about reads its
  # page again, as what it may do changed; the members tab reads its lists.
  defp apply_members_changed(socket, %{changed: changed} = change) do
    %{group: group, access: access, active_tab: active_tab} = socket.assigns

    socket =
      case change do
        %{member_count: count, first3: first3} when not is_nil(group.parent_id) ->
          assign(socket, members_count: count, first3_members: first3)

        %{member_count: _count} ->
          socket

        _without_numbers ->
          schedule_refresh(socket, :member_summary)
      end

    socket =
      case change do
        %{join_request_count: count} ->
          if Access.can?(access, :manage_join_requests),
            do: assign(socket, :pending_join_requests_count, count),
            else: socket

        _without_numbers ->
          if :requests in changed and Access.can?(access, :manage_join_requests),
            do:
              assign(
                socket,
                :pending_join_requests_count,
                Social.count_pending_group_join_requests(group)
              ),
            else: socket
      end

    socket =
      if change[:profile_id] == socket.assigns.current_profile.id,
        do: schedule_refresh(socket, :group),
        else: socket

    cond do
      needs_members?(group, active_tab) -> schedule_refresh(socket, :members)
      active_tab == "access" -> schedule_refresh(socket, :access_overview)
      true -> socket
    end
  end

  defp reload_current_group(socket) do
    current_profile = socket.assigns.current_profile
    group = Social.get_group!(socket.assigns.group.id)
    access = Social.get_group_access(current_profile, group)
    previous_newest_value_id = socket.assigns.newest_value_id

    if can_view_group?(group, access.member?) do
      # Streamed values keep what they were rendered with, so they are sent
      # again only when the access or the group's fields they show changed.
      keep_values? =
        value_facts(socket.assigns.group, socket.assigns.access) == value_facts(group, access)

      socket
      |> assign_access(access, group)
      |> NoticesState.reload(group, access)
      |> put_private(:keep_values?, keep_values?)
      |> load_group_data(group)
      |> put_private(:keep_values?, false)
      |> maybe_scroll_values_to_latest(previous_newest_value_id)
    else
      socket
      |> put_flash(:error, gettext("You do not have access to that group."))
      |> push_navigate(to: ~p"/groups")
    end
  end

  defp refresh_unread_counts(socket) do
    overview = Social.unread_overview(socket.assigns.current_profile)

    socket
    |> put_unread_overview(overview)
    |> refresh_children_order(overview)
    |> assign(:root_group_unread_count, overview.total)
    |> assign_group_unread_counts(overview)
    |> maybe_push_root_group_unread_count()
    |> maybe_refresh_news()
  end

  # A fresh count holds every value broadcast before it, so the ones still
  # waiting are dropped.
  defp put_unread_overview(socket, overview) do
    socket
    |> assign(:unread_overview, overview)
    |> put_private(:pending_unread_values, [])
  end

  # Values others posted since the last count, one more unread each. They are
  # added in memory; the sub-groups list is only read again when a value moves
  # a sub-group that is not loaded. A value in the chat on screen is already
  # read (`insert_created_value/2` marked it).
  defp add_unread_values(%{assigns: %{unread_overview: nil}} = socket),
    do: refresh_unread_counts_or_retry(socket)

  defp add_unread_values(socket) do
    overview = socket.assigns.unread_overview
    pending = pending_unread_values(socket)
    member_ids = ProfileAuth.unread_groups(socket)
    muted_ids = ProfileAuth.muted_groups(socket)
    socket = put_private(socket, :pending_unread_values, [])

    pending
    |> Enum.reverse()
    |> Enum.reject(&shown_chat_value?(socket, &1))
    |> Enum.reduce({overview, []}, fn unread, {overview, added} ->
      case Social.add_unread_value(overview, unread, member_ids, muted_ids) do
        :counted -> {overview, added}
        {:ok, overview} -> {overview, [unread | added]}
      end
    end)
    |> case do
      {_overview, []} ->
        socket

      {overview, added} ->
        socket
        |> assign(:unread_overview, overview)
        |> move_children_up(overview, Enum.reverse(added))
        |> assign(:root_group_unread_count, overview.total)
        |> assign_group_unread_counts(overview)
        |> maybe_push_root_group_unread_count()
        |> maybe_refresh_news()
    end
  end

  defp uncount_removed_value(socket, group_id, value_id, creator_id) do
    overview = socket.assigns.unread_overview
    pending = pending_unread_values(socket)

    cond do
      match?(%{id: ^creator_id}, socket.assigns.current_profile) ->
        socket

      Enum.any?(pending, &(&1.value_id == value_id)) ->
        put_private(
          socket,
          :pending_unread_values,
          Enum.reject(pending, &(&1.value_id == value_id))
        )

      is_nil(overview) ->
        socket

      true ->
        case Social.remove_unread_value(overview, group_id, value_id) do
          :unchanged ->
            socket

          {:ok, overview} ->
            previous_counts = socket.assigns.group_unread_counts

            socket
            |> assign(:unread_overview, overview)
            |> assign(:root_group_unread_count, overview.total)
            |> assign_group_unread_counts(overview)
            |> restream_recounted_children(previous_counts)
            |> maybe_push_root_group_unread_count()
            |> maybe_refresh_news()
        end
    end
  end

  # The loaded sub-groups whose count changed, in place: a lower count moves
  # nothing that the next full count would not put right.
  defp restream_recounted_children(socket, previous_counts) do
    %{group: group, active_tab: active_tab, loaded_children: children} = socket.assigns
    counts = socket.assigns.group_unread_counts

    if needs_children?(group, active_tab) and socket.assigns.sub_groups_view != "tree" do
      children
      |> Enum.filter(&(Map.get(previous_counts, &1.id, 0) != Map.get(counts, &1.id, 0)))
      |> Enum.reduce(socket, &stream_insert(&2, :children, &1))
    else
      socket
    end
  end

  defp shown_chat_value?(%{assigns: %{group: group, active_tab: active_tab}}, unread),
    do: unread.group_id == group.id and needs_values?(group, active_tab)

  # The sub-group of the page's group that a value counts in, if any: the
  # overview knows where the lists show it.
  defp page_child(%{chain: chain}, overview, %Group{id: group_id}),
    do: Enum.find(chain, &(get_in(overview.groups, [&1.id, :parent_id]) == group_id))

  # A value only adds to a count, so it can only move a sub-group up the list
  # (unread first, then the newest). The list holds the first sub-groups in
  # that order, so a loaded one is moved in memory. One that is not loaded may
  # now belong in it, which only the database can tell, unless the list's
  # filters leave it out anyway.
  defp move_children_up(socket, overview, unread_values) do
    %{group: group, active_tab: active_tab, loaded_children: loaded_children} = socket.assigns

    if needs_children?(group, active_tab) and socket.assigns.sub_groups_view != "tree" do
      loaded = Map.new(loaded_children, &{&1.id, &1})

      {loaded, moved, unloaded?} =
        Enum.reduce(
          unread_values,
          {loaded, MapSet.new(), false},
          &track_child(socket, overview, &1, &2)
        )

      # The loaded sub-groups keep their newest value either way, as the
      # in-memory order needs it.
      socket = assign(socket, :loaded_children, Enum.map(loaded_children, &loaded[&1.id]))

      if unloaded? do
        refresh_children_order(socket, overview)
      else
        children = Social.sort_child_groups(Map.values(loaded), overview)
        stream_moved_children(socket, children, moved)
      end
    else
      socket
    end
  end

  # Notes the page's sub-group a value counts in: a loaded one gets the
  # value's time when the value is its own, and one that is not loaded asks
  # for the database if the list could show it. A shortcut's row counts the
  # values of its target, wherever that one stands.
  defp track_child(socket, overview, unread, acc) do
    acc = track_shortcut_child(socket, unread, acc)

    track_page_child(socket, overview, unread, acc)
  end

  defp track_shortcut_child(socket, unread, {loaded, moved, unloaded?}) do
    chain_ids = MapSet.new(unread.chain, & &1.id)

    Enum.reduce(loaded, {loaded, moved, unloaded?}, fn
      {id, %Group{shortcut_id: shortcut_id} = child}, {loaded, moved, unloaded?}
      when is_integer(shortcut_id) ->
        cond do
          id == unread.group_id ->
            child = %{child | last_value_at: unread.inserted_at}
            {Map.put(loaded, id, child), MapSet.put(moved, id), unloaded?}

          MapSet.member?(chain_ids, id) ->
            {loaded, MapSet.put(moved, id), unloaded?}

          true ->
            {loaded, moved, unloaded?}
        end

      _child, acc ->
        acc
    end)
    |> then(fn {loaded, moved, unloaded?} ->
      # A shortcut's row that is not loaded may now belong in the list.
      unloaded_shortcut? =
        Enum.any?(socket.assigns.unloaded_shortcut_targets, fn target_id ->
          MapSet.member?(chain_ids, target_id) and not Map.has_key?(loaded, target_id)
        end)

      {loaded, moved, unloaded? or unloaded_shortcut?}
    end)
  end

  defp track_page_child(socket, overview, unread, {loaded, moved, unloaded?}) do
    case page_child(unread, overview, socket.assigns.group) do
      nil ->
        {loaded, moved, unloaded?}

      %{id: id} = child ->
        case loaded do
          %{^id => loaded_child} when id == unread.group_id ->
            loaded_child = %{loaded_child | last_value_at: unread.inserted_at}
            {Map.put(loaded, id, loaded_child), MapSet.put(moved, id), unloaded?}

          %{^id => _loaded_child} ->
            {loaded, MapSet.put(moved, id), unloaded?}

          _ ->
            {loaded, moved, unloaded? or may_list_child?(socket, child)}
        end
    end
  end

  defp may_list_child?(socket, child) do
    filters = children_filters(socket)

    filters[:search] != "" or
      (child.direct? == filters[:is_direct] and
         not (child.thread? and filters[:is_thread] == false))
  end

  # Moved sub-groups are taken out and put back at their new place, in list
  # order, so each lands after everything that precedes it; the others stay.
  defp stream_moved_children(socket, children, moved) do
    socket =
      if Enum.map(children, & &1.id) == Enum.map(socket.assigns.loaded_children, & &1.id) do
        children
        |> Enum.filter(&MapSet.member?(moved, &1.id))
        |> Enum.reduce(socket, &stream_insert(&2, :children, &1))
      else
        moved_children = Enum.filter(children, &MapSet.member?(moved, &1.id))
        socket = Enum.reduce(moved_children, socket, &stream_delete(&2, :children, &1))

        children
        |> Enum.with_index()
        |> Enum.filter(fn {child, _index} -> MapSet.member?(moved, child.id) end)
        |> Enum.reduce(socket, fn {child, index}, socket ->
          stream_insert(socket, :children, child, at: index)
        end)
      end

    assign(socket, :loaded_children, children)
  end

  # A new value can move a sub-group up the list (unread first, then the
  # newest), so the order is read again. The groups are only fetched again when
  # it changed; otherwise just the rows whose count changed are re-sent.
  defp refresh_children_order(socket, overview) do
    %{group: group, active_tab: active_tab, loaded_children: loaded_children} = socket.assigns

    if needs_children?(group, active_tab) and socket.assigns.sub_groups_view != "tree" do
      ids =
        list_children_ids(socket,
          limit: reload_limit(socket.assigns.children_pagination),
          unread_overview: overview
        )

      if ids == Enum.map(loaded_children, & &1.id) do
        previous_counts = socket.assigns.group_unread_counts
        counts = Social.unread_counts_for(overview, ids)

        loaded_children
        |> Enum.filter(&(Map.get(previous_counts, &1.id, 0) != counts[&1.id]))
        |> Enum.reduce(socket, &stream_insert(&2, :children, &1))
      else
        maybe_load_children(socket, group, active_tab, overview)
      end
    else
      socket
    end
  end

  # What waits for the viewer, by group. The bar's hand counts it with the
  # join requests (`ProfileAuth`, recounted before any news of it reaches
  # the page), so where the hand shows nothing there is nothing to ask for.
  defp waiting_overview(%{assigns: %{pending_group_join_requests_count: count}})
       when count in [nil, 0],
       do: %{}

  defp waiting_overview(socket), do: Social.waiting_overview(socket.assigns.current_profile)

  # Streamed rows only change when they are sent again: those whose count
  # changed are.
  defp refresh_group_waiting_counts(socket) do
    previous = socket.assigns.group_waiting_counts
    counts = waiting_overview(socket)

    socket =
      socket
      |> assign(:group_waiting_counts, counts)
      |> sidebar_counted(previous != counts)
      |> maybe_refresh_news()

    socket.assigns.loaded_children
    |> Enum.filter(&(Map.get(previous, &1.id, 0) != Map.get(counts, &1.id, 0)))
    |> Enum.reduce(socket, &stream_insert(&2, :children, &1))
  end

  # The column counts what waits too, so it counts again when that changed.
  defp sidebar_counted(%{assigns: %{sidebar: %{}}} = socket, true),
    do: GroupSidebar.counted(socket, current_unread_overview(socket))

  defp sidebar_counted(socket, _changed?), do: socket

  # Online dots are driven by the `#group-presence-style` rule set, so a
  # presence change only re-renders that one element instead of streamed
  # items. The rule set covers just the profiles whose dot is on the page
  # (see `watch_presence/2`). The root page shows no dots at all, so it
  # neither tracks the viewer nor watches anyone: everybody passes through it.
  defp sync_group_presence(socket) do
    current_profile = socket.assigns.current_profile
    previous_profile_id = socket.assigns.presence_profile_id
    group = socket.assigns.group

    tracked_profile_id =
      if connected?(socket) and not group.is_root and current_profile,
        do: current_profile.id

    if previous_profile_id != tracked_profile_id do
      if previous_profile_id,
        do: Social.untrack_group_presence(self(), group, previous_profile_id)

      if tracked_profile_id do
        case Social.track_group_presence(self(), group, current_profile) do
          {:ok, _meta} -> :ok
          {:error, _reason} -> :ok
        end
      end
    end

    # The viewer is online as soon as it is tracked; the presence broadcast
    # for its own join arrives a moment later.
    online = MapSet.delete(socket.assigns.online_profile_ids, previous_profile_id)
    online = if tracked_profile_id, do: MapSet.put(online, tracked_profile_id), else: online

    socket
    |> assign(:presence_profile_id, tracked_profile_id)
    |> assign(:online_profile_ids, online)
  end

  # Subscribes to the presence of the profiles whose dot was just rendered
  # (members and value authors), so a join or leave elsewhere reaches only
  # the pages that show that profile.
  defp watch_presence(socket, profile_ids) do
    watched = socket.assigns.presence_watched

    new_ids =
      profile_ids
      |> Enum.uniq()
      |> Enum.reject(&MapSet.member?(watched, &1))

    if new_ids != [] and connected?(socket) and not socket.assigns.group.is_root do
      group = socket.assigns.group
      online_ids = Enum.filter(new_ids, &Social.watch_group_presence(group, &1))

      socket
      |> assign(:presence_watched, Enum.into(new_ids, watched))
      |> then(fn socket ->
        if online_ids == [],
          do: socket,
          else: update(socket, :online_profile_ids, &Enum.into(online_ids, &1))
      end)
    else
      socket
    end
  end

  defp apply_presence_change(socket, profile_id, online?) do
    online = socket.assigns.online_profile_ids

    cond do
      online? and not MapSet.member?(online, profile_id) ->
        assign(socket, :online_profile_ids, MapSet.put(online, profile_id))

      # This page's own presence keeps the viewer online whatever its other
      # tabs do.
      online? or profile_id == socket.assigns.presence_profile_id ->
        socket

      MapSet.member?(online, profile_id) ->
        assign(socket, :online_profile_ids, MapSet.delete(online, profile_id))

      true ->
        socket
    end
  end

  defp maybe_scroll_values_to_latest(socket, previous_newest_value_id) do
    newest_value_id = socket.assigns.newest_value_id

    if needs_values?(socket.assigns.group, socket.assigns.active_tab) and
         is_integer(newest_value_id) and
         (is_nil(previous_newest_value_id) or newest_value_id > previous_newest_value_id) do
      push_event(socket, "scroll_values_to_latest", %{force: false})
    else
      socket
    end
  end

  # Incremental value updates. These are idempotent so the acting LiveView and
  # the PubSub broadcast it also receives can both apply them safely.
  defp apply_value_created(socket, %Value{is_data: true}), do: socket

  defp apply_value_created(socket, %Value{} = value) do
    {socket, value} = PollsState.with_views(socket, value)
    {socket, [value]} = with_link_access(socket, [value])

    socket
    |> insert_created_value(value)
    |> maybe_reload_files(value)
  end

  defp insert_created_value(socket, %Value{} = value) do
    group = socket.assigns.group
    active_tab = socket.assigns.active_tab

    # A value that went out at the time its author picked comes as others' do:
    # whoever is reading something else stays there.
    mine? =
      value.creator_id == socket.assigns.current_profile.id and
        not Scheduling.sent_by_itself?(socket, value)

    # Unread badges are updated by the `group_value_unread` broadcast that
    # Social sends to every member right after the value broadcast. The value
    # is marked read here, so this page skips that one (`shown_chat_value?/2`).
    cond do
      not needs_values?(group, active_tab) or
          MapSet.member?(socket.assigns.loaded_value_ids, value.id) ->
        socket

      # The feed shows earlier values, so the new one would not join on: the
      # viewer's own value brings the feed back to the newest, others' only
      # light the dot on the jump button.
      socket.assigns.values_has_newer? and mine? ->
        socket
        |> load_latest_values(group)
        |> mark_value_read(value)
        |> push_event("scroll_values_to_latest", %{force: true})

      socket.assigns.values_has_newer? ->
        socket
        |> mark_value_read(value)
        |> push_event("scroll_values_to_latest", %{force: false})

      true ->
        socket
        |> update(:loaded_value_ids, &MapSet.put(&1, value.id))
        |> assign(:newest_value_id, max(socket.assigns.newest_value_id || 0, value.id))
        |> assign(:oldest_value_id, socket.assigns.oldest_value_id || value.id)
        |> stream_insert(:values, value)
        |> prune_values(:oldest)
        |> watch_presence([value.creator_id])
        |> mark_value_read(value)
        # The feed follows its own values; others' wait while it is scrolled up.
        |> push_event("scroll_values_to_latest", %{force: mine?})
    end
  end

  defp apply_value_updated(socket, %Value{} = value) do
    socket =
      case socket.assigns.replying_to_value do
        %Value{id: id} when id == value.id -> assign(socket, :replying_to_value, value)
        _ -> socket
      end

    # Broadcasts carry the value without what depends on the viewer: its tags
    # and own reactions come from what the page knows, a poll's view is read.
    if MapSet.member?(socket.assigns.loaded_value_ids, value.id) do
      {socket, value} = PollsState.with_views(socket, value)
      {socket, [value]} = with_link_access(socket, [value])

      stream_insert(socket, :values, with_known_facts(socket, value))
    else
      socket
    end
  end

  # A reaction to a value (`Social.toggle_value_reaction/4`): the reactor's
  # pages note their own, then every page shows the new pills.
  defp apply_value_reacted(socket, %Value{id: value_id} = value, %{actor_id: actor_id} = change) do
    socket =
      if match?(%{id: ^actor_id}, socket.assigns.current_profile) do
        pair = {value_id, change.emoji}
        mine = my_reactions(socket)

        put_private(
          socket,
          :my_reactions,
          if(change.added?, do: MapSet.put(mine, pair), else: MapSet.delete(mine, pair))
        )
      else
        socket
      end

    apply_value_updated(socket, value)
  end

  # What a value's row shows of its viewer: the tags it sees and which
  # reactions are its own. They come with the values a page loads and are
  # kept for those still loaded, so a value a broadcast brings again (an edit,
  # a reaction, a link preview) shows them with no query.
  defp with_viewer_facts(socket, values, how) when how in [:reset, :add] do
    values = Tags.put_tags(values, socket.assigns.current_profile, :value)
    ids = MapSet.new(values, & &1.id)

    {mine, tags} =
      case how do
        :reset ->
          {MapSet.new(), %{}}

        :add ->
          kept = MapSet.union(socket.assigns.loaded_value_ids, ids)

          {MapSet.filter(my_reactions(socket), fn {id, _emoji} ->
             MapSet.member?(kept, id) and not MapSet.member?(ids, id)
           end), Map.filter(value_tags(socket), fn {id, _tags} -> MapSet.member?(kept, id) end)}
      end

    mine =
      for %Value{id: id, reaction_summary: summary} <- values,
          %{mine?: true, emoji: emoji} <- summary,
          into: mine,
          do: {id, emoji}

    tags =
      for %Value{id: id, tags: [_ | _] = value_tags} <- values, into: tags, do: {id, value_tags}

    socket =
      socket
      |> put_private(:my_reactions, mine)
      |> put_private(:value_tags, tags)
      |> then(fn socket ->
        if how == :reset,
          do: socket |> put_private(:link_groups, %{}) |> put_private(:link_messages, %{}),
          else: socket
      end)

    with_link_access(socket, values)
  end

  # Which link cards on these values the viewer sees: one only a form's
  # members see (`PotokIdeWeb.FormLinks`) shows to its members, and a link to
  # a message shows the message, as it is now, to whoever may read it
  # (`PotokIdeWeb.MessageLinks`). What the page learnt is kept until the feed
  # loads again, so a value a broadcast brings again (an edit, a reaction)
  # asks nothing, and a message edited since shows as it was until then.
  defp with_link_access(socket, values) do
    values = LinkPreviews.forget_gone_groups(values)
    known = socket.private[:link_groups] || %{}

    asked =
      values
      |> Enum.map(&LinkPreviews.members_only_group_id(&1.link_preview))
      |> Enum.reject(&(is_nil(&1) or Map.has_key?(known, &1)))
      |> Enum.uniq()

    known =
      if asked == [] do
        known
      else
        members = Social.member_group_ids_among(socket.assigns.current_profile, asked)
        Enum.reduce(asked, known, &Map.put(&2, &1, MapSet.member?(members, &1)))
      end

    {socket, messages} = linked_messages(socket, values)

    values =
      Enum.map(values, fn value ->
        value =
          case MessageLinks.value_id(value.link_preview) do
            nil -> value
            value_id -> %{value | link_message: Map.get(messages, value_id)}
          end

        case LinkPreviews.members_only_group_id(value.link_preview) do
          nil -> value
          group_id -> %{value | link_preview_visible: Map.get(known, group_id, false)}
        end
      end)

    {put_private(socket, :link_groups, known), values}
  end

  # The messages links on these values name, as cards for the viewer
  # (`MessageLinks.card/3`), nil for one it may not read: read once per load
  # of the feed.
  defp linked_messages(socket, values) do
    known = socket.private[:link_messages] || %{}
    profile = socket.assigns.current_profile

    asked =
      values
      |> Enum.map(&MessageLinks.value_id(&1.link_preview))
      |> Enum.reject(&(is_nil(&1) or Map.has_key?(known, &1)))
      |> Enum.uniq()

    known =
      if asked == [] do
        known
      else
        readable = Social.readable_linked_values(profile, asked)

        Enum.reduce(asked, known, fn value_id, known ->
          card =
            case Map.get(readable, value_id) do
              {value, picture?} -> MessageLinks.card(value, picture?, profile)
              nil -> nil
            end

          Map.put(known, value_id, card)
        end)
      end

    {put_private(socket, :link_messages, known), known}
  end

  defp with_known_facts(socket, %Value{id: id} = value) do
    mine = my_reactions(socket)

    %{
      value
      | tags: Map.get(value_tags(socket), id, []),
        reaction_summary:
          Enum.map(value.reaction_summary, &%{&1 | mine?: MapSet.member?(mine, {id, &1.emoji})})
    }
  end

  defp my_reactions(socket), do: socket.private[:my_reactions] || MapSet.new()
  defp value_tags(socket), do: socket.private[:value_tags] || %{}

  # Reads the item again with the tags this profile sees, when it is on the page.
  defp apply_tags_changed(socket, :value, value_id),
    do: restream_value(socket, %Value{id: value_id})

  defp apply_tags_changed(
         %{assigns: %{active_tab: "files", files_view: "list"}} = socket,
         :attachment,
         attachment_id
       ) do
    # The list holds the newest files down to `oldest_file_id` that pass its
    # search and kind.
    with oldest_id when is_integer(oldest_id) and attachment_id >= oldest_id <-
           socket.assigns.oldest_file_id,
         %ValueAttachment{} = file <-
           Social.get_group_attachment(
             socket.assigns.group,
             attachment_id,
             files_filter_opts(socket)
           ) do
      stream_insert(
        socket,
        :files,
        Tags.put_tags(file, socket.assigns.current_profile, :attachment)
      )
    else
      _ -> socket
    end
  end

  defp apply_tags_changed(socket, :attachment, _attachment_id), do: socket

  defp apply_tags_changed(socket, :group, group_id) do
    socket =
      if socket.assigns.group.id == group_id,
        do: assign_group_tags(socket, socket.assigns.group),
        else: socket

    case Enum.find(socket.assigns.loaded_children, &(&1.id == group_id)) do
      nil ->
        socket

      child ->
        child = Tags.put_tags(child, socket.assigns.current_profile, :group)

        socket
        |> update(:loaded_children, fn children ->
          Enum.map(children, &if(&1.id == group_id, do: child, else: &1))
        end)
        |> stream_insert(:children, child)
    end
  end

  defp apply_tags_changed(socket, :profile, profile_id), do: restream_member(socket, profile_id)

  defp apply_tags_changed(socket, :event, event_id),
    do: CalendarState.refresh_event_tags(socket, event_id)

  # Read only for the panel that shows them: a reaction reaches every page open
  # on the group, whatever its tab.
  defp assign_group_reactions(socket) do
    %{group: group, current_profile: profile, access: access} = socket.assigns

    if description_visible?(socket.assigns) do
      reactions = Social.group_reaction_summaries([group.id], profile)

      socket
      |> assign(:group_reactions, Map.get(reactions, group.id, []))
      |> assign(:can_react_to_group, Access.can_react_to_group?(profile, access, group))
    else
      socket
    end
  end

  defp assign_group_tags(socket, %Group{is_root: true}), do: assign(socket, :group_tags, [])

  defp assign_group_tags(socket, %Group{id: group_id}) do
    tags = Tags.tags_for(socket.assigns.current_profile, :group, [group_id])
    assign(socket, :group_tags, Map.get(tags, group_id, []))
  end

  defp apply_value_deleted(socket, value_id) do
    socket =
      case socket.assigns.editing_value do
        %Value{id: ^value_id} ->
          socket
          |> assign(:editing_value, nil)
          |> assign(:edit_value_form, nil)

        _ ->
          socket
      end

    socket =
      case socket.assigns.replying_to_value do
        %Value{id: ^value_id} -> assign(socket, :replying_to_value, nil)
        _ -> socket
      end

    socket =
      if MapSet.member?(socket.assigns.loaded_value_ids, value_id) do
        remove_value(socket, value_id)
      else
        socket
      end

    # The files of the deleted value are gone with it.
    maybe_reload_files(socket, nil)
  end

  # `nil` is a deleted value, whose files may have been on screen.
  defp maybe_reload_files(%{assigns: %{active_tab: "files"}} = socket, value) do
    case value do
      %Value{attachments: []} -> socket
      _value -> maybe_load_files(socket, socket.assigns.group, "files")
    end
  end

  defp maybe_reload_files(socket, _value), do: socket

  # An app that shows sub-groups (a map's pins) reads them again. It hears
  # only that something changed: which group would tell it of one it may not see.
  defp tell_app_children_changed(socket) do
    source = socket.assigns.active_alt_description || socket.assigns.group

    if source.uses_api and description_visible?(socket.assigns),
      do: AppHost.push(socket, "app_children_changed", %{}),
      else: socket
  end

  # Who looks at the sheet over the app, signed into its LiveView's session:
  # opened after the page, it gets nothing from the page's assigns.
  defp group_sheet_session(assigns) do
    %{
      "account_id" => assigns.current_scope.account.id,
      "profile_id" => assigns.current_profile.id,
      "parent_id" => assigns.group.id,
      "locale" => assigns[:current_locale],
      "time_zone" => assigns[:calendar_time_zone]
    }
  end

  @doc false
  def description_visible?(%{active_tab: active_tab, group: group, access: access}) do
    active_tab == "group_home" or
      (active_tab == "values" and group.parent_id != nil and
         not Access.can_read_chat?(access, group))
  end

  @doc false
  def value_payload(%Value{} = value) do
    %{
      id: value.id,
      content: value.content,
      data: value.data,
      content_format: to_string(value.content_format),
      is_data: value.is_data,
      group_id: value.group_id,
      parent_id: value.parent_id,
      creator_id: value.creator_id,
      creator_username: value_creator_username(value),
      description_id: value.alt_description_id,
      collection: value.collection,
      anonymous: value.anonymous,
      revision: value.lock_version,
      managed: value.managed,
      inserted_at: value.inserted_at,
      updated_at: value.updated_at
    }
  end

  defp value_creator_username(%Value{creator: %{username: username}}), do: username
  defp value_creator_username(_), do: nil

  # Values are only held in the stream; events re-read the row and check it
  # belongs to a value this LiveView has rendered.
  defp loaded_value(socket, id) do
    with {value_id, ""} <- Integer.parse(to_string(id)),
         true <- MapSet.member?(socket.assigns.loaded_value_ids, value_id),
         %Value{} = value <- Social.get_value_for_display(value_id),
         true <- value.group_id == socket.assigns.group.id do
      value
    else
      _ -> nil
    end
  end

  # A reply shows what it answers in the composer, and an event for members is
  # not on the page of someone outside the group.
  defp replyable_value(socket, id) do
    value = loaded_value(socket, id)
    if value && !Components.event_hidden?(value, !socket.assigns.is_member), do: value
  end

  defp can_attach?(access), do: PageRules.can_attach?(access)

  defp can_post_description_picture?(group, access),
    do: PageRules.can_post_description_picture?(group, access)

  defp can_send_keyboard_media?(profile, group, access),
    do: PageRules.can_send_keyboard_media?(profile, group, access)

  # Browsers upload through the LiveView channel, or straight to the bucket
  # when the storage hands out presigned URLs.
  defp allow_attachments_upload(socket) do
    opts = [
      accept: :any,
      max_entries: Storage.max_files(),
      max_file_size: Storage.max_file_size()
    ]

    opts =
      if Storage.direct_upload?(),
        do: Keyword.put(opts, :external, &presign_attachment/2),
        else: opts

    allow_upload(socket, :attachments, opts)
  end

  defp allow_description_picture_upload(socket) do
    socket = assign(socket, :description_picture_batch, [])

    opts = [
      accept: ~w(image/jpeg),
      max_entries: Storage.max_files(),
      max_file_size: @max_description_picture_size,
      auto_upload: true,
      progress: &description_picture_progress/3
    ]

    opts =
      if Storage.direct_upload?(),
        do: Keyword.put(opts, :external, &presign_description_picture/2),
        else: opts

    allow_upload(socket, :description_picture, opts)
  end

  defp presign_description_picture(entry, socket) do
    if can_post_description_picture?(socket.assigns.group, socket.assigns.access),
      do: presign_attachment(entry, socket),
      else: {:error, %{reason: "not_permitted"}, socket}
  end

  # Also called when an upload to the bucket fails, with the entry not done.
  # Each picture is kept as soon as it is up; pictures picked together go out
  # together, as one message, once none of them is still on its way.
  defp description_picture_progress(
         :description_picture,
         entry,
         %{assigns: %{access_preview: %{}}} = socket
       ),
       do: {:noreply, cancel_upload(socket, :description_picture, entry.ref)}

  defp description_picture_progress(:description_picture, %{done?: true} = entry, socket) do
    if can_post_description_picture?(socket.assigns.group, socket.assigns.access) do
      group = socket.assigns.group

      # The ref keeps the order they were picked in, whichever arrives first.
      stored =
        case consume_uploaded_entry(socket, entry, &{:ok, store_attachment(group, &1, entry)}) do
          {:ok, attachment} -> [{pick_order(entry.ref), attachment}]
          _error -> []
        end

      socket
      |> update(:description_picture_batch, &(&1 ++ stored))
      |> post_description_pictures_when_all_up(entry.ref)
      |> then(&{:noreply, &1})
    else
      {:noreply, cancel_upload(socket, :description_picture, entry.ref)}
    end
  end

  defp description_picture_progress(:description_picture, entry, socket) do
    if upload_errors(socket.assigns.uploads.description_picture, entry) == [] do
      {:noreply, socket}
    else
      socket
      |> cancel_upload(:description_picture, entry.ref)
      |> put_flash(:error, gettext("The picture could not be sent."))
      |> post_description_pictures_when_all_up(entry.ref)
      |> then(&{:noreply, &1})
    end
  end

  # `ref` is the entry just handled, which the upload may still list.
  defp post_description_pictures_when_all_up(socket, ref) do
    waiting? =
      Enum.any?(
        socket.assigns.uploads.description_picture.entries,
        &(&1.ref != ref and not &1.done? and &1.valid?)
      )

    case socket.assigns.description_picture_batch do
      [] ->
        socket

      _batch when waiting? ->
        socket

      batch ->
        attachments = batch |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1))
        socket |> assign(:description_picture_batch, []) |> post_description_pictures(attachments)
    end
  end

  defp pick_order(ref) do
    case Integer.parse(to_string(ref)) do
      {number, ""} -> number
      _other -> 0
    end
  end

  # A video for a template's field: as it is, no bigger than any file, one at
  # a time, and like a picture a message in the chat with a signed address.
  defp allow_description_video_upload(socket) do
    opts = [
      accept: ValueAttachment.video_types(),
      max_entries: 1,
      max_file_size: Storage.max_file_size(),
      auto_upload: true,
      progress: &description_video_progress/3
    ]

    opts =
      if Storage.direct_upload?(),
        do: Keyword.put(opts, :external, &presign_description_picture/2),
        else: opts

    allow_upload(socket, :description_video, opts)
  end

  defp description_video_progress(
         :description_video,
         entry,
         %{assigns: %{access_preview: %{}}} = socket
       ),
       do: {:noreply, cancel_upload(socket, :description_video, entry.ref)}

  defp description_video_progress(:description_video, %{done?: true} = entry, socket) do
    %{current_profile: profile, group: group, access: access} = socket.assigns

    if can_post_description_picture?(group, access) do
      stored =
        consume_uploaded_entry(socket, entry, &{:ok, store_attachment(group, &1, entry)})

      content = gettext("Video for the group's description")

      with {:ok, attachment} <- stored,
           {:ok, value} <-
             create_value_or_drop_files(profile, group, %{"content" => content}, [attachment]) do
        url = PostTemplates.Picture.path(hd(value.attachments))

        {:noreply,
         socket
         |> schedule_refresh(:unread)
         |> push_event("description_picture_ready", %{url: url, urls: [url]})}
      else
        _error -> {:noreply, put_flash(socket, :error, gettext("The video could not be sent."))}
      end
    else
      {:noreply, cancel_upload(socket, :description_video, entry.ref)}
    end
  end

  defp description_video_progress(:description_video, entry, socket) do
    if upload_errors(socket.assigns.uploads.description_video, entry) == [] do
      {:noreply, socket}
    else
      {:noreply,
       socket
       |> cancel_upload(:description_video, entry.ref)
       |> put_flash(:error, gettext("The video could not be sent."))}
    end
  end

  defp format_megabytes(bytes), do: "#{div(bytes, 1_000_000)} MB"

  # The files go where every file of the group goes, as one message with them,
  # and the field gets their addresses. The author's own message moves their
  # read marker, which the broadcast of the unread count skips on their own page.
  defp post_description_pictures(socket, attachments) do
    %{current_profile: profile, group: group} = socket.assigns

    content =
      ngettext(
        "Picture for the group's description",
        "Pictures for the group's description",
        length(attachments)
      )

    with {:ok, value} <-
           create_value_or_drop_files(profile, group, %{"content" => content}, attachments) do
      urls =
        value.attachments |> Enum.sort_by(& &1.id) |> Enum.map(&PostTemplates.Picture.path/1)

      socket
      |> schedule_refresh(:unread)
      |> push_event("description_picture_ready", %{url: hd(urls), urls: urls})
    else
      _error -> put_flash(socket, :error, gettext("The picture could not be sent."))
    end
  end

  # Two quick taps on the keyboard are two uploads at once.
  defp allow_keyboard_media_upload(socket) do
    opts = [
      accept: ~w(image/gif image/png image/jpeg image/webp image/avif),
      max_entries: 5,
      max_file_size: Storage.max_file_size(),
      auto_upload: true,
      progress: &keyboard_media_progress/3
    ]

    opts =
      if Storage.direct_upload?(),
        do: Keyword.put(opts, :external, &presign_keyboard_media/2),
        else: opts

    allow_upload(socket, :keyboard_media, opts)
  end

  defp presign_keyboard_media(entry, socket) do
    %{current_profile: profile, group: group, access: access} = socket.assigns

    if can_send_keyboard_media?(profile, group, access),
      do: presign_attachment(entry, socket),
      else: {:error, %{reason: "not_permitted"}, socket}
  end

  # Also called when an upload to the bucket fails, with the entry not done.
  defp keyboard_media_progress(
         :keyboard_media,
         entry,
         %{assigns: %{access_preview: %{}}} = socket
       ),
       do: {:noreply, cancel_upload(socket, :keyboard_media, entry.ref)}

  defp keyboard_media_progress(:keyboard_media, %{done?: true} = entry, socket) do
    %{current_profile: profile, group: group, access: access} = socket.assigns

    if can_send_keyboard_media?(profile, group, access),
      do: {:noreply, post_keyboard_media(socket, entry)},
      else: {:noreply, cancel_upload(socket, :keyboard_media, entry.ref)}
  end

  defp keyboard_media_progress(:keyboard_media, entry, socket) do
    if upload_errors(socket.assigns.uploads.keyboard_media, entry) == [] do
      {:noreply, socket}
    else
      {:noreply,
       socket
       |> cancel_upload(:keyboard_media, entry.ref)
       |> put_keyboard_media_error()}
    end
  end

  # The message holds only the file, so what is typed stays in the composer. A
  # reply being written goes out with the file, at the time the composer holds.
  defp post_keyboard_media(socket, entry) do
    %{group: group, replying_to_value: replying_to} = socket.assigns
    attrs = maybe_put_reply_parent(%{"content" => ""}, replying_to)

    stored =
      consume_uploaded_entry(socket, entry, &{:ok, store_attachment(group, &1, entry)})

    with {:ok, attachment} <- stored,
         {:ok, posted} <- post_or_drop_files(socket, attrs, [attachment]) do
      socket
      |> assign(:replying_to_value, nil)
      |> apply_posted(posted)
    else
      {:error, :too_many_values} ->
        put_flash(socket, :error, too_many_values_message())

      {:error, reason} when reason in [:past, :too_far, :too_many_scheduled] ->
        put_flash(socket, :error, Scheduling.error_text(reason))

      _error ->
        put_keyboard_media_error(socket)
    end
  end

  defp put_keyboard_media_error(socket),
    do: put_flash(socket, :error, gettext("The picture could not be sent."))

  defp presign_attachment(_entry, %{assigns: %{access_preview: %{}}} = socket),
    do: {:error, %{reason: "preview"}, socket}

  defp presign_attachment(entry, socket) do
    key = Storage.new_key(socket.assigns.group.id)
    content_type = ValueAttachment.clean_content_type(entry.client_type)

    with true <- can_attach?(socket.assigns.access),
         {:ok, url} <- Storage.presign_put(key, content_type, entry.client_size) do
      {:ok, %{uploader: "S3", key: key, url: url, content_type: content_type}, socket}
    else
      _ -> {:error, %{reason: "not_permitted"}, socket}
    end
  end

  # The composer's files, stored and checked, as attrs for
  # `Social.create_value/4`. Nothing is consumed until every file is ready.
  defp consume_attachments(socket) do
    upload = socket.assigns.uploads.attachments
    {_completed, in_progress} = uploaded_entries(socket, :attachments)

    cond do
      upload.entries == [] ->
        {:ok, []}

      not can_attach?(socket.assigns.access) ->
        {:error, :not_permitted}

      upload_errors(upload) != [] or Enum.any?(upload.entries, &(not &1.valid?)) ->
        {:error, gettext("Remove the files that cannot be attached.")}

      in_progress != [] ->
        {:error, gettext("Wait until the files finish uploading.")}

      true ->
        group = socket.assigns.group

        # Consumed entries come back in reverse; the value keeps the files in
        # the order they were picked, which is the order of `upload.entries`.
        position = Map.new(Enum.with_index(upload.entries, &{&1.ref, &2}))

        socket
        |> consume_uploaded_entries(
          :attachments,
          &{:ok, {&2.ref, store_attachment(group, &1, &2)}}
        )
        |> Enum.sort_by(fn {ref, _result} -> Map.fetch!(position, ref) end)
        |> Enum.map(fn {_ref, result} -> result end)
        |> Enum.split_with(&match?({:ok, _attrs}, &1))
        |> case do
          {stored, []} ->
            {:ok, Enum.map(stored, fn {:ok, attrs} -> attrs end)}

          {stored, _failed} ->
            Storage.delete_later(Enum.map(stored, fn {:ok, attrs} -> attrs.storage_key end))
            {:error, gettext("Some files could not be uploaded. Please try again.")}
        end
    end
  end

  # A channel upload is a temporary file that moves into storage. A direct
  # upload is already in the bucket, but its size came from the browser, so
  # the stored object is checked against it.
  @doc false
  def store_attachment(group, %{path: path}, entry) do
    key = Storage.new_key(group.id)

    with :ok <- Storage.put_file(key, path),
         {:ok, byte_size} <- Storage.stat(key) do
      {:ok, attachment_attrs(key, entry, byte_size)}
    else
      _error ->
        Storage.delete_later([key])
        :error
    end
  end

  def store_attachment(_group, %{key: key}, entry) do
    case Storage.stat(key) do
      {:ok, byte_size} when byte_size == entry.client_size ->
        {:ok, attachment_attrs(key, entry, byte_size)}

      _error ->
        Storage.delete_later([key])
        :error
    end
  end

  defp attachment_attrs(key, entry, byte_size) do
    %{
      storage_key: key,
      filename: entry.client_name,
      content_type: entry.client_type,
      byte_size: byte_size
    }
  end

  # What the composer holds: posted at once, or scheduled when it holds a time.
  defp post_or_drop_files(%{assigns: %{schedule_at: nil}} = socket, attrs, attachments) do
    %{current_profile: profile, group: group} = socket.assigns
    create_value_or_drop_files(profile, group, attrs, attachments)
  end

  defp post_or_drop_files(socket, attrs, attachments),
    do: socket |> Scheduling.post(attrs, attachments) |> or_drop_files(attachments)

  defp apply_posted(socket, %Value{} = value), do: apply_value_created(socket, value)

  defp apply_posted(socket, %ScheduledValue{} = scheduled),
    do: Scheduling.posted(socket, scheduled)

  defp create_value_or_drop_files(profile, group, attrs, attachments) do
    profile
    |> Social.create_value(group, attrs, attachments)
    |> or_drop_files(attachments)
  end

  # Files already in storage are removed again when the value is refused.
  defp or_drop_files({:ok, posted}, _attachments), do: {:ok, posted}

  defp or_drop_files(error, attachments) do
    Storage.delete_later(Enum.map(attachments, & &1.storage_key))
    error
  end

  defp maybe_put_reply_parent(attrs, %Value{id: parent_id}),
    do: Map.put(attrs, "parent_id", parent_id)

  defp maybe_put_reply_parent(attrs, nil), do: attrs

  defp clear_edit_value(socket) do
    editing_value = socket.assigns.editing_value

    socket
    |> assign(:editing_value, nil)
    |> assign(:edit_value_form, nil)
    |> restream_value(editing_value)
  end

  defp remove_value(socket, value_id) do
    socket
    |> update(:loaded_value_ids, &MapSet.delete(&1, value_id))
    |> stream_delete_by_dom_id(:values, "value-#{value_id}")
  end

  @doc false
  # Re-reads the row so a stale struct never overwrites newer content.
  def restream_value(socket, nil), do: socket

  def restream_value(socket, %Value{id: value_id}) do
    with true <- MapSet.member?(socket.assigns.loaded_value_ids, value_id),
         %Value{} = value <- Social.get_value_for_display(value_id) do
      {socket, value} = PollsState.with_views(socket, value)
      %Value{tags: tags} = Tags.put_tags(value, socket.assigns.current_profile, :value)

      socket =
        put_private(
          socket,
          :value_tags,
          if(tags == [],
            do: Map.delete(value_tags(socket), value_id),
            else: Map.put(value_tags(socket), value_id, tags)
          )
        )

      {socket, [value]} = with_link_access(socket, [value])

      stream_insert(socket, :values, with_known_facts(socket, value))
    else
      _ -> socket
    end
  end

  defp default_pagination(per_page) do
    %{per_page: per_page, loaded_count: 0, total_count: 0, has_more?: false}
  end

  # Each form is made when its tab opens, and dropped when the viewer leaves
  # the tab without having typed anything into it. Every page used to keep
  # all of them from its mount: a blank value, a blank group and a role, and
  # a changeset of the group itself, on whatever tab it showed.
  defp assign_tab_forms(socket, active_tab) do
    socket
    |> tab_form(:new_value_form, active_tab == "values", &empty_new_value_form/0)
    |> tab_form(:new_group_form, active_tab == "create_group", &empty_new_group_form/0)
    |> tab_form(:new_role_form, active_tab == "roles", &empty_new_role_form/0)
  end

  defp tab_form(socket, key, true = _shown, build) do
    if socket.assigns[key], do: socket, else: assign(socket, key, build.())
  end

  defp tab_form(socket, key, false = _shown, _build) do
    case socket.assigns[key] do
      %Phoenix.HTML.Form{source: %Ecto.Changeset{changes: changes}} when changes != %{} -> socket
      _untouched -> assign(socket, key, nil)
    end
  end

  defp empty_new_value_form do
    to_form(Value.changeset(%Value{}, %{}))
  end

  defp empty_new_group_form do
    to_form(
      Group.changeset(%Group{}, %{
        is_public: false,
        description_format: :markdown,
        home_page: :description
      })
    )
  end

  # The picture column is not loaded by regular queries; the edit form is the
  # only place that needs the raw value, so it is fetched just for that tab.
  # Other tabs keep no form (`assign_tab_forms/2`).
  defp edit_group_form(group, "edit_group"),
    do: to_form(Group.update_changeset(group |> Social.load_picture() |> Social.load_area(), %{}))

  defp edit_group_form(_group, _active_tab), do: nil

  # The group as the edit form holds it (with its picture), also for an
  # event that arrives after the form was dropped.
  defp edit_group_data(socket) do
    case socket.assigns.edit_group_form do
      %Phoenix.HTML.Form{source: %Ecto.Changeset{data: group}} -> group
      nil -> socket.assigns.group |> Social.load_picture() |> Social.load_area()
    end
  end

  # The Location card's mode: as picked, or by what the group holds.
  defp location_mode(_form, mode) when mode in ["point", "area", "route"], do: mode

  defp location_mode(%Phoenix.HTML.Form{data: %Group{area: %Geo.MultiPolygon{}}}, _mode),
    do: "area"

  defp location_mode(%Phoenix.HTML.Form{data: %Group{route: %Geo.MultiLineString{}}}, _mode),
    do: "route"

  defp location_mode(_form, _mode), do: "point"

  # The kind of shape the Location card holds now, "area", "route" or nil:
  # the drawn one's, or the saved one's while nothing was drawn.
  defp shape_kind(socket) do
    case socket.assigns.edit_group_shape do
      {:ok, %Geo.MultiPolygon{}} -> "area"
      {:ok, %Geo.MultiLineString{}} -> "route"
      {:error, kind, _reason} -> Atom.to_string(kind)
      nil -> nil
      :unchanged -> location_kind(edit_group_data(socket))
    end
  end

  defp location_kind(%Group{area: %Geo.MultiPolygon{}}), do: "area"
  defp location_kind(%Group{route: %Geo.MultiLineString{}}), do: "route"
  defp location_kind(_group), do: nil

  # The shape drawn on the Location card, a border or a route, goes in with
  # the form's fields, and takes the other kind's place: `:unchanged` leaves
  # the saved one, nil removes both.
  defp put_shape_draft(attrs, {:ok, %Geo.MultiPolygon{} = area}),
    do: Map.merge(attrs, %{"area" => area, "route" => nil})

  defp put_shape_draft(attrs, {:ok, %Geo.MultiLineString{} = route}),
    do: Map.merge(attrs, %{"area" => nil, "route" => route})

  defp put_shape_draft(attrs, nil), do: Map.merge(attrs, %{"area" => nil, "route" => nil})
  defp put_shape_draft(attrs, _unchanged_or_error), do: attrs

  defp add_shape_draft_error(changeset, {:error, :area, reason}),
    do: Ecto.Changeset.add_error(changeset, :area, Group.area_error(reason))

  defp add_shape_draft_error(changeset, {:error, :route, reason}),
    do: Ecto.Changeset.add_error(changeset, :route, Group.route_error(reason))

  defp add_shape_draft_error(changeset, _draft), do: changeset

  defp shape_error_text(:area, reason),
    do: PotokIdeWeb.CoreComponents.translate_error({Group.area_error(reason), []})

  defp shape_error_text(:route, reason),
    do: PotokIdeWeb.CoreComponents.translate_error({Group.route_error(reason), []})

  defp put_location_draft(socket, draft, reply, within) do
    socket
    |> assign(:edit_group_shape, draft)
    |> assign(:edit_group_shape_error, reply[:error])
    |> assign(:edit_group_location_within, within)
    |> rebuild_edit_group_form()
  end

  # The form again with the drawn border, so the save bar knows of it.
  defp rebuild_edit_group_form(socket) do
    case socket.assigns.edit_group_form do
      %Phoenix.HTML.Form{params: params} ->
        draft = socket.assigns.edit_group_shape

        changeset =
          socket
          |> edit_group_data()
          |> Group.update_changeset(put_shape_draft(params || %{}, draft))
          |> add_shape_draft_error(draft)
          |> Map.put(:action, :validate)

        assign(socket, :edit_group_form, to_form(changeset))

      nil ->
        socket
    end
  end

  # A fresh form forgets what was drawn; `tell_map?` also puts the card's map
  # back to what is saved.
  defp reset_location_draft(socket, tell_map?) do
    group = socket.assigns.group
    profile = socket.assigns.current_profile

    within =
      if profile && socket.assigns.edit_group_form && Group.placed?(group),
        do: GroupAreas.containing(profile, group),
        else: []

    socket =
      socket
      |> assign(:edit_group_shape, :unchanged)
      |> assign(:edit_group_location_mode, nil)
      |> assign(:edit_group_shape_error, nil)
      |> assign(:edit_group_location_within, within)

    case {tell_map?, socket.assigns.edit_group_form} do
      {true, %Phoenix.HTML.Form{data: data} = form} ->
        push_event(socket, "location_reset", %{
          area: GroupAreas.to_geojson(data.area),
          route: GroupRoutes.to_geojson(data.route),
          route_length: data.route_length && Distance.text(data.route_length),
          mode: location_mode(form, nil)
        })

      _other ->
        socket
    end
  end

  defp route_within(socket, route) do
    case socket.assigns.current_profile do
      nil -> []
      profile -> GroupAreas.areas_along(profile, route, except: socket.assigns.group.id)
    end
  end

  defp location_within(socket, lat, lng, larger_than \\ nil) do
    case socket.assigns.current_profile do
      nil ->
        []

      profile ->
        GroupAreas.areas_at(profile, lat, lng,
          except: socket.assigns.group.id,
          larger_than: larger_than
        )
    end
  end

  # What a link to the group shows outside Potok, for its settings: as it is
  # saved, so it costs nothing while the form is being typed in.
  defp link_card(%Group{} = group, "edit_group") do
    with true <- Group.guest_preview?(group),
         {:ok, preview} <- PublicPreview.link_preview(url(~p"/groups/#{group.id}")) do
      %{
        preview: preview,
        app: group.uses_api,
        describes_itself: PublicPreview.describes_itself?(group)
      }
    else
      _ -> nil
    end
  end

  defp link_card(_group, _active_tab), do: nil

  # Whether the edit form holds something not saved yet (its save bar shows).
  # A field that fails validation, like a cleared name, is dropped from the
  # changes, so errors count too: the bar's save then shows what is wrong.
  defp edit_group_dirty?(%Phoenix.HTML.Form{
         source: %Ecto.Changeset{changes: changes, errors: errors}
       }),
       do: changes != %{} or errors != []

  defp edit_group_dirty?(_form), do: false

  # By the form, not the tab: `handle_params` sets the new tab first, so a
  # check of the tab here never made the form (the edit tab then showed the
  # one from mount, without the group's picture or its link card).
  defp maybe_reload_edit_group_form(socket, "edit_group") do
    if socket.assigns.edit_group_form do
      socket
    else
      group = socket.assigns.group

      socket
      |> assign(:edit_group_form, edit_group_form(group, "edit_group"))
      |> reset_location_draft(false)
      |> assign(:link_card, link_card(group, "edit_group"))
      |> assign_inherits_members_option(true)
    end
  end

  # Coming back to the edit tab makes a fresh form anyway (above).
  defp maybe_reload_edit_group_form(socket, _active_tab) do
    socket
    |> assign(:edit_group_form, nil)
    |> assign(:link_card, nil)
  end

  # Whether the edit tab offers "Inherit members", and the parent's roles it
  # can inherit them by.
  defp assign_inherits_members_option(socket, editing?) do
    group = socket.assigns.group
    option? = editing? and Social.inherits_members_option?(group)

    socket
    |> assign(:inherits_members_option?, option?)
    |> assign(
      :inherit_role_options,
      if(option?, do: Access.inheritable_roles(group.parent_id), else: [])
    )
  end

  # This group's roles but everyone, which a sub-group inherits members by.
  defp own_inheritable_roles(%{manifest: %{roles: roles}}),
    do: Enum.reject(roles, &(&1.key == GroupRole.everyone_key()))

  defp own_inheritable_roles(_access), do: []

  # A link can open the edit tab on one of its cards.
  defp opening_edit_section(%{"section" => section}) when section in @edit_group_sections,
    do: section

  defp opening_edit_section(_params), do: "basics"

  # Opening the create tab starts on its first card.
  defp assign_new_tab_section(socket, "create_group"),
    do: assign(socket, :create_group_section, "basics")

  defp assign_new_tab_section(socket, _active_tab), do: socket

  # The first card, in bar order, holding a field with an error.
  defp group_form_error_section(%Ecto.Changeset{errors: errors}) do
    fields = Keyword.keys(errors)

    Enum.find_value(@group_form_section_fields, fn {section, section_fields} ->
      if Enum.any?(fields, &(&1 in section_fields)), do: section
    end)
  end

  # Where a group with a place stands, over its description.
  defp maybe_load_group_location(socket, group, active_tab)
       when active_tab in ["group_home", "values"],
       do:
         assign(
           socket,
           :group_location,
           GroupDescriptionTab.location(socket.assigns.current_profile, group)
         )

  defp maybe_load_group_location(socket, _group, _active_tab),
    do: assign(socket, :group_location, nil)

  # Alternative descriptions are only needed where the description shows and
  # in the edit tab: apps can be large, so the other tabs skip them.
  defp maybe_load_alt_descriptions(socket, group, active_tab) do
    alt_descriptions =
      if active_tab == "edit_group" or
           description_visible?(%{
             active_tab: active_tab,
             group: group,
             access: socket.assigns.access
           }),
         do: Social.list_alt_descriptions(group),
         else: []

    socket
    |> assign(:alt_descriptions, alt_descriptions)
    |> put_active_alt_description()
  end

  defp reload_alt_descriptions(socket) do
    socket
    |> maybe_load_alt_descriptions(socket.assigns.group, socket.assigns.active_tab)
    |> maybe_close_deleted_alt_description_form()
  end

  # `d` in the URL: "default", an alternative description's id, or nothing
  # for the group's home description. One the viewer cannot see shows the
  # default instead.
  defp put_active_alt_description(socket) do
    %{alt_descriptions: alt_descriptions, access: access, group: group} = socket.assigns
    visible = Enum.filter(alt_descriptions, &Access.sees_alt_description?(access, &1))

    socket
    |> assign(:visible_alt_descriptions, visible)
    |> assign(
      :active_alt_description,
      resolve_alt_description(visible, group, socket.assigns.description_param)
    )
    |> AppLive.sync()
  end

  defp resolve_alt_description(_visible, _group, "default"), do: nil

  defp resolve_alt_description(visible, group, nil),
    do: find_alt_description(visible, group.home_alt_description_id)

  defp resolve_alt_description(visible, _group, param) when is_binary(param) do
    case Integer.parse(param) do
      {id, ""} -> find_alt_description(visible, id)
      _ -> nil
    end
  end

  defp resolve_alt_description(_visible, _group, _param), do: nil

  defp find_alt_description(_visible, nil), do: nil
  defp find_alt_description(visible, id), do: Enum.find(visible, &(&1.id == id))

  defp with_edit_group(socket, fun) do
    if Access.can?(socket.assigns.access, :edit_group) do
      {:noreply, fun.(socket)}
    else
      {:noreply, put_flash(socket, :error, access_error_message(:not_permitted))}
    end
  end

  # The description comes from the loaded list, so it is one of this group's.
  defp with_alt_description(socket, id, fun) do
    with_edit_group(socket, fn socket ->
      case Enum.find(socket.assigns.alt_descriptions, &(to_string(&1.id) == to_string(id))) do
        nil ->
          socket
          |> reload_alt_descriptions()
          |> put_flash(:error, alt_description_error_message(:not_found))

        alt_description ->
          fun.(socket, alt_description)
      end
    end)
  end

  defp open_alt_description_form(socket, %GroupAltDescription{} = alt_description) do
    socket
    |> assign(:editing_alt_description, alt_description)
    |> assign(:alt_description_form, to_form(Social.change_alt_description(alt_description)))
  end

  defp close_alt_description_form(socket) do
    socket
    |> assign(:editing_alt_description, nil)
    |> assign(:alt_description_form, nil)
    |> assign(:template_list, nil)
  end

  defp with_refreshable_alt(socket, id) do
    case Enum.find(socket.assigns.alt_descriptions, &(to_string(&1.id) == to_string(id))) do
      nil ->
        socket
        |> reload_alt_descriptions()
        |> put_flash(:error, alt_description_error_message(:not_found))

      alt ->
        if alt_form_dirty?(socket.assigns.alt_description_form),
          do: put_flash(socket, :error, unsaved_first_message()),
          else: refresh_app(socket, alt)
    end
  end

  defp alt_form_dirty?(%Phoenix.HTML.Form{source: %Ecto.Changeset{changes: changes}}),
    do: changes != %{}

  defp alt_form_dirty?(_form), do: false

  defp unsaved_first_message,
    do: gettext("Save or discard your changes first: refreshing the app sets the form anew.")

  defp refresh_app(socket, alt) do
    case Social.refresh_app(socket.assigns.current_profile, socket.assigns.group, alt) do
      {:ok, %{group: group, alt: refreshed_alt, app: app, along: along}} ->
        socket =
          socket
          |> assign(:group, group)
          |> assign(:edit_group_form, edit_group_form(group, "edit_group"))
          |> reset_location_draft(false)
          |> reload_alt_descriptions()
          |> put_flash(:info, app_refreshed_message(app, along))
          |> refresh_group_data()

        if refreshed_alt,
          do: open_alt_description_form(socket, refreshed_alt),
          else: socket

      {:error, :not_permitted} ->
        put_flash(socket, :error, access_error_message(:not_permitted))

      {:error, reason} ->
        put_flash(socket, :error, app_refresh_error(reason))
    end
  end

  defp app_refreshed_message(app, []),
    do: gettext("The %{name} app is the newest version now.", name: Components.app_name(app))

  defp app_refreshed_message(app, _along) do
    gettext("The %{name} app is the newest version now, and so is FeedCreator in %{feed}.",
      name: Components.app_name(app),
      feed: ".feed"
    )
  end

  defp app_refresh_error(:up_to_date), do: gettext("The app is the newest version already.")

  defp app_refresh_error(:not_ours),
    do: gettext("This app is not one of Potok's, so Potok does not change it.")

  defp app_refresh_error(_reason), do: gettext("Could not refresh the app.")

  defp kind_key("none"), do: nil
  defp kind_key(kind), do: kind

  defp apply_group_kind(socket, menu, kind) do
    group = socket.assigns.group

    case Social.change_group_preset(
           socket.assigns.current_profile,
           group,
           kind_key(kind),
           KindMenu.park_name(group)
         ) do
      {:ok, %{group: updated, parked: parked}} ->
        socket
        |> assign(:group_kind_menu, nil)
        |> assign(:group, updated)
        |> assign(:edit_group_form, edit_group_form(updated, "edit_group"))
        |> reset_location_draft(false)
        |> assign(:link_card, link_card(updated, "edit_group"))
        |> reload_alt_descriptions()
        |> assign(
          :edit_group_section,
          if(kind == "page", do: "description", else: socket.assigns.edit_group_section)
        )
        |> put_flash(:info, kind_changed_message(parked))
        |> refresh_group_data()

      {:error, reason} ->
        assign(socket, :group_kind_menu, %{menu | error: KindMenu.error_message(reason)})
    end
  end

  defp kind_changed_message(nil), do: gettext("The kind is changed.")

  defp kind_changed_message(%GroupAltDescription{name: name}),
    do:
      gettext(
        "The kind is changed. The previous description is among the alternative descriptions, as “%{name}”.",
        name: name
      )

  # Only what the editor changed in the form goes out, measured against the
  # group the form was built from, so a field another editor (or a change of
  # kind, or an app) saved since stays theirs. A field that fails validation
  # goes too, to show what is wrong.
  defp edited_attrs(base, attrs) do
    changeset = Group.update_changeset(base, attrs)

    fields =
      MapSet.new(
        Map.keys(changeset.changes) ++ Keyword.keys(changeset.errors),
        &Atom.to_string/1
      )

    Map.filter(attrs, fn {key, _value} -> MapSet.member?(fields, to_string(key)) end)
  end

  @description_fields ~w(description description_format description_name uses_api)

  # The description the editor changed is not the one the group holds any
  # more: saving would write an old text over a new app, or the other way.
  defp description_moved?(base, attrs, %Group{id: id}) do
    edits? = Enum.any?(Map.keys(attrs), &(to_string(&1) in @description_fields))

    edits? and
      case Social.get_group!(id) do
        %Group{} = fresh ->
          {fresh.description, fresh.uses_api, fresh.preset} !=
            {base.description, base.uses_api, base.preset}
      end
  end

  defp save_edit_group(socket, current_profile, group, attrs) do
    case Social.update_group(current_profile, group, attrs) do
      {:ok, updated_group} ->
        {:noreply,
         socket
         |> assign(:group, updated_group)
         |> assign(:edit_group_form, edit_group_form(updated_group, "edit_group"))
         |> reset_location_draft(false)
         |> assign(:link_card, link_card(updated_group, "edit_group"))
         |> put_flash(:info, gettext("Group updated."))
         |> refresh_group_data()}

      {:error, :not_permitted} ->
        {:noreply, put_flash(socket, :error, access_error_message(:not_permitted))}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> assign(:edit_group_form, to_form(Map.put(changeset, :action, :validate)))
         |> assign(
           :edit_group_section,
           group_form_error_section(changeset) || socket.assigns.edit_group_section
         )}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, gettext("Could not update group."))}
    end
  end

  defp save_alt_description(socket, editing, attrs) do
    current_profile = socket.assigns.current_profile
    group = socket.assigns.group

    result =
      case editing do
        %GroupAltDescription{id: nil} ->
          Social.create_alt_description(current_profile, group, attrs)

        %GroupAltDescription{} = editing ->
          Social.update_alt_description(current_profile, group, editing, attrs)

        nil ->
          {:error, :not_found}
      end

    case result do
      {:ok, _alt_description} ->
        {:noreply,
         socket
         |> close_alt_description_form()
         |> reload_alt_descriptions()
         |> put_flash(:info, gettext("Description saved."))}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         assign(socket, :alt_description_form, to_form(Map.put(changeset, :action, :validate)))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, alt_description_error_message(reason))}
    end
  end

  # The list closes with the choice made in it.
  defp close_template_list(socket, %{"pick" => _id}), do: assign(socket, :template_list, nil)
  defp close_template_list(socket, _template), do: socket

  defp add_template_error(changeset, missing) do
    Ecto.Changeset.add_error(
      changeset,
      :description,
      gettext("Still needed: %{fields}", fields: Enum.join(missing, ", "))
    )
  end

  # A template's form with empty required fields. The form says which ones,
  # so the save only has to bring it into view.
  defp refuse_edit_group(socket, attrs, missing) do
    changeset =
      edit_group_data(socket)
      |> Group.update_changeset(attrs)
      |> add_template_error(missing)
      |> Map.put(:action, :validate)

    socket
    |> assign(:edit_group_form, to_form(changeset))
    |> assign(:edit_group_section, "description")
    |> assign(:description_details_open, true)
  end

  defp maybe_close_alt_description_form(socket, %GroupAltDescription{id: id}) do
    case socket.assigns.editing_alt_description do
      %GroupAltDescription{id: ^id} -> close_alt_description_form(socket)
      _editing -> socket
    end
  end

  # Someone else deleted the description being edited.
  defp maybe_close_deleted_alt_description_form(socket) do
    case socket.assigns.editing_alt_description do
      %GroupAltDescription{id: id} when not is_nil(id) ->
        if Enum.any?(socket.assigns.alt_descriptions, &(&1.id == id)),
          do: socket,
          else: close_alt_description_form(socket)

      _editing ->
        socket
    end
  end

  defp alt_description_error_message(:not_permitted), do: access_error_message(:not_permitted)

  defp alt_description_error_message(:too_many_alt_descriptions),
    do:
      gettext("A group can have at most %{count} alternative descriptions.",
        count: Social.max_alt_descriptions()
      )

  defp alt_description_error_message(:alt_description_restricted),
    do: gettext("Remove the role limit to make it the default.")

  defp alt_description_error_message(:not_found),
    do: gettext("That description no longer exists.")

  defp alt_description_error_message(%Ecto.Changeset{} = changeset) do
    if Keyword.has_key?(changeset.errors, :name),
      do: gettext("Another description already uses the name of the current default."),
      else: gettext("Could not save the description.")
  end

  defp alt_description_error_message(_reason), do: gettext("Could not save the description.")

  defp empty_invite_form do
    invite_form()
  end

  defp invite_form(identifier \\ "") do
    to_form(%{"identifier" => identifier}, as: "invite")
  end

  defp invite_profile_suggestions(nil, _group, _identifier), do: []

  defp invite_profile_suggestions(_current_profile, _group, identifier)
       when identifier in [nil, ""] do
    []
  end

  defp invite_profile_suggestions(current_profile, group, identifier) do
    normalized_identifier = String.trim(identifier)

    cond do
      normalized_identifier == "" ->
        []

      String.contains?(normalized_identifier, "@") ->
        []

      true ->
        Social.list_invitable_profiles_for_group(current_profile, group, normalized_identifier,
          limit: 6
        )
    end
  end

  defp invite_group_identifier(_current_profile, _account_id, _group, "") do
    {:error, :blank_identifier}
  end

  defp invite_group_identifier(current_profile, account_id, group, identifier) do
    cond do
      valid_email_identifier?(identifier) ->
        invite_group_by_email(current_profile, account_id, group, identifier)

      String.contains?(identifier, "@") ->
        {:error, :invalid_email}

      true ->
        invite_group_by_username(current_profile, account_id, group, identifier)
    end
  end

  # A name the inviter may not find (`Discovery`) answers as one nobody has,
  # before anything else is told; looking names up counts against the
  # account's limit.
  defp invite_group_by_username(current_profile, account_id, group, username) do
    with :ok <- RateLimit.hit(:profile_lookup, account_id),
         %Profile{} = invitee <- Social.get_profile_by_username(username),
         facts = ProfileFacts.load(%Account{id: account_id}, current_profile, invitee),
         true <- Discovery.may_find?(facts, invitee, :username) do
      case Social.invite_profile_to_group(current_profile, group, invitee) do
        {:ok, _invitation} -> {:ok, gettext("Invitation sent.")}
        error -> error
      end
    else
      {:error, :rate_limited, retry_after} -> {:error, :rate_limited, retry_after}
      _hidden_or_none -> {:error, :profile_not_found}
    end
  end

  # The account behind the address gets the invitation and picks the profile
  # that accepts it (`EmailInvitations`); the inviter is told the same,
  # whoever is behind the address.
  defp invite_group_by_email(current_profile, account_id, group, email) do
    login_url = &url(~p"/accounts/log-in/#{&1}")

    case EmailInvitations.invite(current_profile, account_id, group, email, login_url) do
      :ok -> {:ok, gettext("Invitation sent to %{email}.", email: String.trim(email))}
      error -> error
    end
  end

  defp valid_email_identifier?(identifier) do
    Accounts.change_account_email(%Account{}, %{"email" => identifier}, validate_unique: false).valid?
  end

  defp list_children(socket, opts) do
    Social.list_child_groups_for_profile(
      socket.assigns.group,
      socket.assigns.current_profile,
      children_query_opts(socket, opts)
    )
  end

  # The loaded window with the count of all sub-groups, in one query.
  defp list_children_page(socket, opts) do
    Social.list_child_groups_page_for_profile(
      socket.assigns.group,
      socket.assigns.current_profile,
      children_query_opts(socket, opts)
    )
  end

  defp list_children_ids(socket, opts) do
    Social.list_child_group_ids_for_profile(
      socket.assigns.group,
      socket.assigns.current_profile,
      children_query_opts(socket, opts)
    )
  end

  # The filters, and with the news the groups that have some now: from the
  # counts the page keeps live, the overview in `opts` when it is newer.
  defp children_query_opts(socket, opts) do
    opts = Keyword.merge(opts, children_filters(socket))

    if opts[:relation] == "news",
      do: Keyword.put(opts, :news_ids, children_news_ids(socket, opts[:unread_overview])),
      else: opts
  end

  # The groups with something new at or below them (`Social.news_group_ids/3`).
  defp children_news_ids(socket, overview \\ nil) do
    Social.news_group_ids(
      overview || socket.assigns.unread_overview || %{groups: %{}},
      socket.assigns.group_waiting_counts,
      socket.assigns.children_news_extra
    )
  end

  # The news read the requests and notices once, until news of them comes
  # (`news_changed/1`); the unread values and what waits come from the counts
  # the page keeps. The groups the list was loaded with are kept, so a count
  # that changes them loads it again (`maybe_refresh_news/1`). The bar's hand
  # counts the requests, so where it shows nothing there are none to read.
  defp put_children_news(socket) do
    case children_narrowing(socket.assigns, :children_relation) do
      "news" ->
        socket =
          if socket.assigns.children_news_extra do
            socket
          else
            assign(
              socket,
              :children_news_extra,
              Social.news_extra_group_ids(socket.assigns.current_profile,
                requests?: socket.assigns[:pending_group_join_requests_count] not in [nil, 0]
              )
            )
          end

        assign(socket, :children_news_ids, children_news_ids(socket))

      _other ->
        assign(socket, children_news_extra: nil, children_news_ids: nil)
    end
  end

  # A count changed the groups with something new: the list follows, in
  # either view, after the page's usual pause.
  defp maybe_refresh_news(%{assigns: %{children_news_ids: %MapSet{} = loaded}} = socket) do
    news_ids = children_news_ids(socket)

    if news_ids == loaded or not needs_children?(socket.assigns.group, socket.assigns.active_tab),
      do: socket,
      else: socket |> assign(:children_news_ids, news_ids) |> schedule_refresh(:children)
  end

  defp maybe_refresh_news(socket), do: socket

  # A request or a notice came or went: the news read them again.
  defp news_changed(%{assigns: %{children_news_ids: %MapSet{}}} = socket) do
    socket
    |> assign(:children_news_extra, nil)
    |> schedule_refresh(:children)
  end

  defp news_changed(socket), do: socket

  # Threads start hidden; the browser sends the viewer's last choice (app.js).
  defp connect_show_threads?(socket),
    do: connected?(socket) and (get_connect_params(socket) || %{})["show_threads"] == true

  # So do the root's public groups the viewer is not in.
  defp connect_show_public_groups?(socket),
    do: connected?(socket) and (get_connect_params(socket) || %{})["show_public_groups"] == true

  # The files tab opens in the view the viewer last picked in this browser.
  defp connect_files_view(socket) do
    if connected?(socket) and (get_connect_params(socket) || %{})["files_view"] == "tree",
      do: "tree",
      else: "list"
  end

  # Hidden threads are filtered out; shown ones mix with the other sub-groups.
  # The root leaves out the public groups the viewer is not in until shown,
  # but those it follows and those on the way to one of its groups or follows. Direct conversations have no
  # kind and are all the viewer's own, so the kind and membership filters
  # leave them alone.
  defp children_filters(socket) do
    [
      is_direct: child_group_direct_filter(socket.assigns.sub_groups_kind),
      is_thread: if(socket.assigns.show_thread_sub_groups, do: nil, else: false),
      public: socket.assigns.show_public_sub_groups or not socket.assigns.group.is_root,
      search: normalize_children_search_query(socket.assigns.children_search_query),
      preset: children_narrowing(socket.assigns, :children_preset),
      relation: children_narrowing(socket.assigns, :children_relation)
    ]
  end

  defp children_narrowing(%{sub_groups_kind: "direct"}, _key), do: nil
  defp children_narrowing(assigns, key), do: Map.fetch!(assigns, key)

  # The threads filter is only offered when the group has thread sub-groups;
  # the count ignores the search so the filter stays put while searching.
  defp count_thread_children(%{assigns: %{group: %Group{is_root: true}}}), do: 0

  defp count_thread_children(socket) do
    Social.count_child_groups_for_profile(
      socket.assigns.group,
      socket.assigns.current_profile,
      is_direct: child_group_direct_filter(socket.assigns.sub_groups_kind),
      is_thread: true
    )
  end

  # Reloads keep the window the viewer already scrolled to; "load more" only
  # fetches the next page and appends it to the stream.
  defp reload_limit(%{loaded_count: loaded_count, per_page: per_page}),
    do: max(loaded_count, per_page)

  defp loaded_pagination(pagination, loaded_count, total_count) do
    %{
      pagination
      | loaded_count: loaded_count,
        total_count: total_count,
        has_more?: loaded_count < total_count
    }
  end

  # The groups the profile silenced, and until when the open one is. Only a
  # silenced group costs a query.
  # The pins come with the header's counts (`AccountAuth.mount_nav_counts/1`),
  # so the menu asks nothing more; a group no one can pin needs none.
  defp assign_pinned(%{assigns: %{current_profile: %Profile{} = profile}} = socket, group) do
    pinned? =
      cond do
        not PinnedGroups.pinnable?(group) -> false
        is_list(socket.private[:pinned_group_ids]) -> group.id in socket.private.pinned_group_ids
        connected?(socket) -> Social.group_pinned?(profile, group.id)
        true -> false
      end

    assign(socket, :group_pinned?, pinned?)
  end

  defp assign_pinned(socket, _group), do: assign(socket, :group_pinned?, false)

  # The root's strip of pinned groups (`PinnedStrip`), read once per page and
  # again when the pins change. The header's counts say whether there are
  # any, so a profile with none asks nothing more.
  defp load_root_pins(%{assigns: %{root_pins: pins}} = socket, %{is_root: true})
       when is_list(pins),
       do: socket

  defp load_root_pins(socket, %{is_root: true}),
    do: assign(socket, :root_pins, read_root_pins(socket))

  defp load_root_pins(socket, _group), do: assign(socket, :root_pins, [])

  defp reload_root_pins(%{assigns: %{group: %{is_root: true}}} = socket) do
    socket
    |> assign(:root_pins, read_root_pins(socket))
    |> assign_group_unread_counts()
  end

  defp reload_root_pins(socket), do: socket

  defp read_root_pins(%{assigns: %{current_profile: %Profile{} = profile}} = socket) do
    if socket.private[:pinned_group_ids] == [], do: [], else: Social.list_pinned_groups(profile)
  end

  defp read_root_pins(_socket), do: []

  # The order a drag or the arrows asked for, kept for the profile, and said
  # out for whoever cannot see a tile move.
  defp reorder_pins(%{assigns: %{current_profile: %Profile{} = profile}} = socket, ids, moved_id) do
    ids = Enum.filter(ids, &is_integer/1)

    if ids == [] do
      socket
    else
      :ok = Social.reorder_pinned_groups(profile, ids)
      announce_pinned(socket, profile, moved_id)
    end
  end

  defp reorder_pins(socket, _ids, _moved_id), do: socket

  defp announce_pinned(socket, profile, moved_id) do
    pins = Social.list_pinned_groups(profile)

    case Enum.find_index(pins, &(&1.group.id == moved_id)) do
      nil ->
        socket

      index ->
        assign(
          socket,
          :pinned_status,
          gettext("%{name} is now at place %{position} of %{count}.",
            name: Enum.at(pins, index).group.name,
            position: index + 1,
            count: length(pins)
          )
        )
    end
  end

  defp pinned_id(id) do
    case Integer.parse(to_string(id)) do
      {group_id, ""} when group_id > 0 -> {:ok, group_id}
      _invalid -> :error
    end
  end

  # The arrows that move a pin: along the strip, or up and down the column.
  defp pinned_step("y", "ArrowUp"), do: {:ok, -1}
  defp pinned_step("y", "ArrowDown"), do: {:ok, 1}
  defp pinned_step("x", "ArrowLeft"), do: {:ok, -1}
  defp pinned_step("x", "ArrowRight"), do: {:ok, 1}
  defp pinned_step(_axis, _key), do: :error

  defp move_pin(ids, group_id, step) do
    with index when is_integer(index) <- Enum.find_index(ids, &(&1 == group_id)),
         target = index + step,
         true <- target >= 0 and target < length(ids) do
      moved =
        ids
        |> List.replace_at(index, Enum.at(ids, target))
        |> List.replace_at(target, group_id)

      {:ok, moved}
    else
      _nowhere -> :error
    end
  end

  defp assign_mutes(socket, group) do
    muted_ids = ProfileAuth.muted_groups(socket)

    socket
    |> assign(:muted_group_ids, muted_ids)
    |> assign(:group_muted_until, muted_until(socket, group, muted_ids))
  end

  defp muted_until(socket, group, muted_ids \\ nil) do
    muted_ids = muted_ids || socket.assigns.muted_group_ids

    if MapSet.member?(muted_ids, group.id),
      do: Social.group_muted_until(socket.assigns.current_profile, group)
  end

  defp reload_children(socket) do
    socket
    |> maybe_load_children(
      socket.assigns.group,
      socket.assigns.active_tab,
      socket.assigns.unread_overview
    )
    |> assign_child_pending_join_request_counts()
    |> assign_group_unread_counts()
  end

  defp load_more_children(socket) do
    pagination = socket.assigns.children_pagination

    if pagination.has_more? and needs_children?(socket.assigns.group, socket.assigns.active_tab) do
      loaded_ids = MapSet.new(socket.assigns.loaded_children, & &1.id)

      entries =
        socket
        |> list_children(limit: pagination.per_page, offset: pagination.loaded_count)
        |> Enum.reject(&MapSet.member?(loaded_ids, &1.id))
        |> Tags.put_tags(socket.assigns.current_profile, :group)

      loaded_children = socket.assigns.loaded_children ++ entries

      socket
      |> assign(:loaded_children, loaded_children)
      |> assign(
        :children_pagination,
        loaded_pagination(pagination, length(loaded_children), pagination.total_count)
      )
      |> merge_child_counts(entries)
      |> stream(:children, entries)
    else
      socket
    end
  end

  defp merge_child_counts(socket, children) do
    current_profile = socket.assigns.current_profile

    socket
    |> update(
      :group_unread_counts,
      &Map.merge(&1, unread_counts_for(socket, children))
    )
    |> update(
      :child_pending_join_request_counts,
      &Map.merge(&1, manageable_pending_join_request_counts(current_profile, children))
    )
  end

  # Only groups with pending requests need a permission check, all in one.
  defp manageable_pending_join_request_counts(current_profile, groups) do
    counts = Social.list_pending_group_join_request_counts(groups)
    asked = Enum.filter(groups, &Map.has_key?(counts, &1.id))
    access = Access.for_profile_in_groups(current_profile, asked)

    Map.filter(counts, fn {group_id, _count} ->
      Access.can?(access[group_id], :manage_join_requests)
    end)
  end

  defp load_more_members(socket) do
    pagination = socket.assigns.members_pagination

    if pagination.has_more? and needs_members?(socket.assigns.group, socket.assigns.active_tab) do
      entries =
        socket.assigns.group
        |> Social.list_group_members(
          limit: pagination.per_page,
          offset: pagination.loaded_count,
          role: socket.assigns.members_role
        )
        |> member_entries(socket.assigns.group, socket)

      socket
      |> assign(
        :members_pagination,
        loaded_pagination(
          pagination,
          pagination.loaded_count + length(entries),
          pagination.total_count
        )
      )
      |> stream(:members, entries)
      |> watch_presence(Enum.map(entries, & &1.id))
    else
      socket
    end
  end

  defp load_more_values(socket) do
    if socket.assigns.values_has_more? and
         needs_values?(socket.assigns.group, socket.assigns.active_tab) do
      {older_values, has_more?} =
        Social.list_group_values_page(socket.assigns.group,
          before_id: socket.assigns.oldest_value_id,
          limit: @values_page_size,
          viewer: socket.assigns.current_profile
        )

      {socket, older_values} = with_viewer_facts(socket, older_values, :add)
      {socket, older_values} = PollsState.with_views(socket, older_values)

      socket
      |> update(:loaded_value_ids, fn ids -> Enum.into(older_values, ids, & &1.id) end)
      |> assign(:values_has_more?, has_more?)
      |> assign(:oldest_value_id, first_value_id(older_values) || socket.assigns.oldest_value_id)
      |> stream(:values, Enum.reverse(older_values), at: 0)
      |> prune_values(:newest)
      |> watch_presence(Enum.map(older_values, & &1.creator_id))
    else
      socket
    end
  end

  defp load_newer_values(socket) do
    if socket.assigns.values_has_newer? and
         needs_values?(socket.assigns.group, socket.assigns.active_tab) do
      {newer_values, has_newer?} =
        Social.list_group_values_page(socket.assigns.group,
          after_id: socket.assigns.newest_value_id,
          limit: @values_page_size,
          viewer: socket.assigns.current_profile
        )

      {socket, newer_values} = with_viewer_facts(socket, newer_values, :add)
      {socket, newer_values} = PollsState.with_views(socket, newer_values)

      socket
      |> update(:loaded_value_ids, fn ids -> Enum.into(newer_values, ids, & &1.id) end)
      |> assign(:values_has_newer?, has_newer?)
      |> assign(:newest_value_id, last_value_id(newer_values) || socket.assigns.newest_value_id)
      |> stream(:values, newer_values)
      |> prune_values(:oldest)
      |> watch_presence(Enum.map(newer_values, & &1.creator_id))
    else
      socket
    end
  end

  # Keeps the feed at `@values_max_loaded` values by dropping the excess from
  # one end; the values are contiguous by id, so the cursors move to the new
  # ends. Explicit deletes rather than the stream's `:limit`, which would count
  # the empty-state element among the values.
  defp prune_values(socket, drop) do
    loaded = socket.assigns.loaded_value_ids
    excess = MapSet.size(loaded) - @values_max_loaded

    if excess > 0 do
      sorted = Enum.sort(loaded)

      {dropped, kept, socket} =
        case drop do
          :oldest ->
            {dropped, kept} = Enum.split(sorted, excess)

            {dropped, kept,
             socket
             |> assign(:oldest_value_id, hd(kept))
             |> assign(:values_has_more?, true)}

          :newest ->
            {kept, dropped} = Enum.split(sorted, -excess)

            {dropped, kept,
             socket
             |> assign(:newest_value_id, List.last(kept))
             |> assign(:values_has_newer?, true)}
        end

      dropped
      |> Enum.reduce(socket, &stream_delete_by_dom_id(&2, :values, "value-#{&1}"))
      |> assign(:loaded_value_ids, MapSet.new(kept))
    else
      socket
    end
  end

  defp first_value_id([%{id: id} | _]), do: id
  defp first_value_id([]), do: nil

  defp last_value_id(values), do: values |> Enum.reverse() |> first_value_id()

  defp load_member_summary(socket, group) do
    if group.parent_id != nil do
      socket
      |> assign(:members_count, Social.count_group_members(group))
      |> assign(:first3_members, Social.list_first3_group_members(group))
    else
      socket
      |> assign(:members_count, 0)
      |> assign(:first3_members, [])
    end
  end

  defp load_join_request_data(socket, group, active_tab) do
    current_profile = socket.assigns.current_profile
    can_manage_join_requests = Access.can?(socket.assigns.access, :manage_join_requests)

    pending_join_request =
      if group.is_public and not socket.assigns.is_member do
        Social.get_pending_group_join_request(current_profile, group)
      else
        nil
      end

    pending =
      if needs_members?(group, active_tab) and can_manage_join_requests do
        GroupRequests.pending(group)
      else
        %{join: [], roles: []}
      end

    pending_join_requests_count =
      if can_manage_join_requests do
        Social.count_pending_group_join_requests(group)
      else
        0
      end

    group_blocks =
      if needs_members?(group, active_tab) and
           Access.can?(socket.assigns.access, :remove_members) do
        Social.list_group_blocks(group)
      else
        []
      end

    socket
    |> assign(:pending_join_request, pending_join_request)
    |> assign(:pending_join_requests, pending.join)
    |> assign(:role_requests, pending.roles)
    |> assign(:pending_join_requests_count, pending_join_requests_count)
    |> assign(:group_blocks, group_blocks)
  end

  defp maybe_load_children(socket, group, active_tab, unread_overview) do
    cond do
      not needs_children?(group, active_tab) ->
        socket
        |> assign(:loaded_children, [])
        |> assign(:sub_group_tree, nil)

      socket.assigns.sub_groups_view == "tree" ->
        socket
        |> put_children_news()
        |> load_sub_group_tree(group)

      true ->
        socket = put_children_news(socket)
        pagination = socket.assigns.children_pagination

        {entries, total_count} =
          list_children_page(socket,
            limit: reload_limit(pagination),
            unread_overview: unread_overview
          )

        entries = Tags.put_tags(entries, socket.assigns.current_profile, :group)

        socket
        |> assign(:loaded_children, entries)
        |> assign(
          :unloaded_shortcut_targets,
          unloaded_shortcut_targets(group, entries, total_count)
        )
        |> assign(:sub_group_tree, nil)
        |> assign(
          :children_pagination,
          loaded_pagination(pagination, length(entries), total_count)
        )
        |> assign(:thread_sub_groups_count, count_thread_children(socket))
        |> stream(:children, entries, reset: true)
    end
  end

  # A list that is not all loaded watches the targets of the group's
  # shortcuts: a value in one may bring its row into the loaded part. A whole
  # list holds every shortcut it shows, which costs no query.
  defp unloaded_shortcut_targets(group, entries, total_count) do
    if length(entries) < total_count, do: Social.list_shortcut_target_ids(group), else: []
  end

  # The folder view loads a level at a time (see `SubGroupTree`); a reload
  # keeps the folders that were open.
  defp load_sub_group_tree(socket, group) do
    filters = children_filters(socket)

    tree =
      SubGroupTree.load(group, socket.assigns.current_profile, socket.assigns.sub_group_tree,
        threads?: filters[:is_thread] != false,
        public?: filters[:public],
        search: filters[:search],
        preset: filters[:preset],
        relation: filters[:relation],
        news_ids: socket.assigns.children_news_ids,
        thread_count: count_thread_children(socket)
      )

    socket
    |> assign(:loaded_children, [])
    |> assign_sub_group_tree(tree)
    # The panel always takes `@streams.children`, so it must exist.
    |> stream(:children, [], reset: true)
  end

  # The pagination only carries the top-level count, so the list's empty
  # states work for the tree too.
  defp assign_sub_group_tree(socket, tree) do
    top_level_count = length(tree.nodes)

    socket
    |> assign(:sub_group_tree, tree)
    |> assign(
      :children_pagination,
      loaded_pagination(socket.assigns.children_pagination, top_level_count, top_level_count)
    )
    |> assign(:thread_sub_groups_count, tree.thread_count)
  end

  # Opening a folder or loading another page adds folders, which then need
  # their unread counts.
  defp update_sub_group_tree(%{assigns: %{sub_group_tree: %{} = tree}} = socket, fun) do
    socket
    |> assign_sub_group_tree(fun.(tree))
    |> assign_group_unread_counts()
  end

  defp update_sub_group_tree(socket, _fun), do: socket

  defp maybe_load_members(socket, group, active_tab) do
    if needs_members?(group, active_tab) do
      pagination = socket.assigns.members_pagination

      role = socket.assigns.members_role

      entries =
        group
        |> Social.list_group_members(limit: reload_limit(pagination), role: role)
        |> member_entries(group, socket)

      socket
      |> assign(
        :members_pagination,
        loaded_pagination(
          pagination,
          length(entries),
          Social.count_group_members(group, role: role)
        )
      )
      |> stream(:members, entries, reset: true)
      |> watch_presence(Enum.map(entries, & &1.id))
      |> assign_group_processes()
    else
      socket
    end
  end

  # The processes of the group's apps stand apart from the members, and only
  # those who edit the apps see what a process lacks.
  defp assign_group_processes(socket) do
    group = socket.assigns.group

    processes =
      if needs_members?(group, socket.assigns.active_tab) and not group.is_direct,
        do: process_entries(group, socket.assigns.access),
        else: []

    assign(socket, :group_processes, processes)
  end

  defp process_entries(group, access) do
    rows = AppProcesses.list_active(group)
    keys_by_profile = Access.role_keys_by_profile(group, Enum.map(rows, & &1.profile_id))
    manage? = ValueRules.manage?(access)

    Enum.map(rows, fn row ->
      %{
        id: row.profile_id,
        process: row,
        profile: %{row.profile | app_process: row},
        role_keys: Map.get(keys_by_profile, row.profile_id, []),
        warning: if(manage?, do: AppProcesses.warning(row, group))
      }
    end)
  end

  # The first load after a `?value=` link opens the chat around that value,
  # which the `.ValuesFeed` hook then scrolls to; a value not in this chat is
  # dropped. Opening with more unread values than a page opens around the
  # first of them, where the divider stands; fewer are among the newest. A
  # feed showing earlier values reloads the same span, and one at the newest
  # reloads as many of the newest as it had.
  # What a streamed value's row reads of the page besides the value itself.
  defp value_facts(group, access),
    do:
      {access,
       Map.take(group, [:id, :is_public, :uses_api, :is_direct, :is_root, :has_public_chat])}

  # A reload of the group that changed nothing the rows show keeps the values
  # on screen (`reload_current_group/1`); new ones come as `:value_created`.
  defp maybe_load_values(socket, group, active_tab) do
    if socket.private[:keep_values?] == true and MapSet.size(socket.assigns.loaded_value_ids) > 0 do
      socket
    else
      load_values(socket, group, active_tab)
    end
  end

  defp load_values(socket, group, active_tab) do
    if needs_values?(group, active_tab) do
      %{focus_value_id: focus_value_id, loaded_value_ids: loaded} = socket.assigns
      limit = max(MapSet.size(loaded), @values_page_size)
      open_at_divider? = socket.private[:open_at_divider?] == true
      socket = put_private(socket, :open_at_divider?, false)

      cond do
        is_integer(focus_value_id) and MapSet.size(loaded) == 0 ->
          case load_values_around(socket, focus_value_id) do
            {:ok, socket} ->
              socket

            :error ->
              socket
              |> assign(:focus_value_id, nil)
              |> load_latest_values(group)
          end

        open_at_divider? and socket.assigns.unread_divider.count > limit ->
          case load_values_around(socket, socket.assigns.unread_divider.value_id) do
            {:ok, socket} -> socket
            :error -> load_latest_values(socket, group, limit)
          end

        socket.assigns.values_has_newer? and is_integer(socket.assigns.oldest_value_id) ->
          {values, has_newer?} =
            Social.list_group_values_page(group,
              after_id: socket.assigns.oldest_value_id - 1,
              limit: limit,
              viewer: socket.assigns.current_profile
            )

          put_values(socket, values, socket.assigns.values_has_more?, has_newer?)

        true ->
          load_latest_values(socket, group, limit)
      end
    else
      socket
    end
  end

  defp load_latest_values(socket, group, limit \\ @values_page_size) do
    {values, has_more?} =
      Social.list_group_values_page(group, limit: limit, viewer: socket.assigns.current_profile)

    put_values(socket, values, has_more?, false)
  end

  defp load_values_around(socket, value_id) do
    case Social.list_group_values_around(socket.assigns.group, value_id,
           older: @values_window_older,
           newer: @values_window_newer,
           viewer: socket.assigns.current_profile
         ) do
      {values, has_more?, has_newer?} -> {:ok, put_values(socket, values, has_more?, has_newer?)}
      nil -> :error
    end
  end

  # Replaces the feed with `values`, a contiguous run oldest first.
  defp put_values(socket, values, has_more?, has_newer?) do
    {socket, values} = with_viewer_facts(socket, values, :reset)
    {socket, values} = PollsState.with_views(socket, values)

    socket
    |> assign(:loaded_value_ids, MapSet.new(values, & &1.id))
    |> assign(:values_has_more?, has_more?)
    |> assign(:values_has_newer?, has_newer?)
    |> assign(:oldest_value_id, first_value_id(values))
    |> assign(:newest_value_id, last_value_id(values))
    |> stream(:values, values, reset: true)
    |> watch_presence(Enum.map(values, & &1.creator_id))
  end

  defp parse_focus_value_id(param) when is_binary(param) do
    case Integer.parse(param) do
      {id, ""} when id > 0 -> id
      _ -> nil
    end
  end

  defp parse_focus_value_id(_param), do: nil

  # `?share=` names content shared from another app that waits on the device
  # (see `ShareLive`); the composer's `ShareComposer` hook takes it from there.
  defp parse_share_id(param) when is_binary(param) do
    if Regex.match?(~r/\A[A-Za-z0-9_-]{1,64}\z/, param), do: param
  end

  defp parse_share_id(_param), do: nil

  # The names of skipped shared files for a flash, a few at most.
  defp skipped_share_names(names) when is_list(names) do
    names = Enum.filter(names, &(is_binary(&1) and &1 != ""))
    shown = names |> Enum.take(5) |> Enum.map_join(", ", &String.slice(&1, 0, 80))

    case length(names) - 5 do
      more when more > 0 -> gettext("%{names} and %{count} more", names: shown, count: more)
      _none -> shown
    end
  end

  defp skipped_share_names(_names), do: ""

  defp maybe_load_files(socket, group, "files") do
    case socket.assigns.files_view do
      "tree" ->
        {tree, truncated?} =
          Social.attachment_tree(group, socket.assigns.current_profile, files_filter_opts(socket))

        socket
        |> assign(:file_tree, tree)
        |> assign(:file_tree_truncated?, truncated?)

      _list ->
        limit = max(socket.assigns.files_loaded_count, @files_page_size)

        {files, has_more?} =
          Social.list_group_attachments(group, [limit: limit] ++ files_filter_opts(socket))

        files = Tags.put_tags(files, socket.assigns.current_profile, :attachment)

        socket
        |> assign(:files_has_more?, has_more?)
        |> assign(:files_loaded_count, length(files))
        |> assign(:oldest_file_id, last_value_id(files))
        |> stream(:files, files, reset: true)
    end
  end

  defp maybe_load_files(socket, _group, _active_tab), do: socket

  # The files again from the first page, after the view, search or kind changed.
  defp reload_files(socket) do
    socket
    |> assign(:files_loaded_count, 0)
    |> maybe_load_files(socket.assigns.group, socket.assigns.active_tab)
  end

  defp files_filter_opts(socket),
    do: [search: socket.assigns.files_search_query, kind: socket.assigns.files_kind]

  defp load_more_files(%{assigns: %{files_has_more?: true, oldest_file_id: before_id}} = socket)
       when is_integer(before_id) do
    {files, has_more?} =
      Social.list_group_attachments(
        socket.assigns.group,
        [limit: @files_page_size, before_id: before_id] ++ files_filter_opts(socket)
      )

    files = Tags.put_tags(files, socket.assigns.current_profile, :attachment)

    socket
    |> assign(:files_has_more?, has_more?)
    |> update(:files_loaded_count, &(&1 + length(files)))
    |> assign(:oldest_file_id, last_value_id(files) || before_id)
    |> stream(:files, files)
  end

  defp load_more_files(socket), do: socket

  # Members are streamed with their role keys in the group, what they hold
  # through the parent, which the group itself cannot take away, the tags
  # the viewer sees on them and the names they show the viewer.
  defp member_entries(profiles, group, socket) do
    %{current_profile: viewer, access: access, current_scope: scope} = socket.assigns
    profile_ids = Enum.map(profiles, & &1.id)
    keys_by_profile = Access.role_keys_by_profile(group, profile_ids)
    inherited = Access.inherited_by_profile(group, profile_ids)
    decided = Access.decided_by_profile(group, profile_ids)
    names = ProfileDetails.names_for(scope.account, viewer, profile_ids, group, access)

    profiles
    |> Tags.put_tags(viewer, :profile)
    |> Enum.map(fn profile ->
      %{
        id: profile.id,
        profile: profile,
        role_keys: Map.get(keys_by_profile, profile.id, []),
        inherited?: Map.has_key?(inherited, profile.id),
        inherited_role_keys: Map.get(inherited, profile.id, []),
        decided: Map.get(decided, profile.id, %{}),
        full_name: Map.get(names, profile.id)
      }
    end)
  end

  defp restream_member(socket, profile_id) do
    group = socket.assigns.group

    if needs_members?(group, socket.assigns.active_tab) do
      case Social.get_profile(profile_id) do
        nil ->
          socket

        %Profile{kind: :process} ->
          assign_group_processes(socket)

        profile ->
          [entry] = member_entries([profile], group, socket)
          role = socket.assigns.members_role

          if is_nil(role) or role in entry.role_keys,
            do: stream_insert(socket, :members, entry),
            else: stream_delete(socket, :members, entry)
      end
    else
      socket
    end
  end

  defp maybe_load_roles(socket, group, "roles") do
    manifest = socket.assigns.access.manifest

    manifest_owner =
      if manifest && manifest.group_id != group.id, do: Social.get_group!(manifest.group_id)

    socket
    |> assign(:manifest_owner, manifest_owner)
    |> assign(:role_member_counts, Access.role_member_counts(group))
  end

  defp maybe_load_roles(socket, _group, _active_tab), do: socket

  # The access overview reads its facts and counts when its tab opens, and
  # again whenever the group's data is loaded again, as after a change of
  # roles or members. Elsewhere it holds nothing.
  defp maybe_load_access_overview(socket, group, "access") do
    notices? = get_in(socket.assigns, [:notice_state, :notices?]) || false

    assign(socket, :access_overview, %{
      facts: Map.put(PageRules.facts(group), :notices?, notices?),
      data: AccessOverview.load(group, socket.assigns.access, socket.assigns.current_profile)
    })
  end

  defp maybe_load_access_overview(socket, _group, _active_tab),
    do: assign(socket, access_overview: nil, access_view: :self)

  # The viewer's own access, or, while an admin looks as others would, the
  # access the preview shows, worked out again from their own: a preview that
  # no longer holds (no longer an admin, the group closed) ends.
  defp assign_access(socket, access, group \\ nil)

  defp assign_access(
         %{assigns: %{access_preview: %{} = preview}} = socket,
         %Access{} = own,
         group
       ) do
    case AccessPreview.reapply(preview, group || socket.assigns.group, own) do
      {:ok, state, shown} ->
        socket
        |> assign(:access_preview, state)
        |> assign(:access, shown)
        |> assign(:is_member, shown.member?)
        |> assign(:direct_blocked_id, nil)
        |> AppLive.sync()

      :ended ->
        socket
        |> assign(:access, own)
        |> assign(:is_member, own.member?)
        |> assign(:direct_blocked_id, nil)
        |> put_flash(:info, gettext("The preview ended, as it no longer holds."))
        |> push_navigate(to: preview_exit_path(socket, group))
    end
  end

  defp assign_access(socket, %Access{} = access, group) do
    group = group || socket.assigns[:group]

    socket
    |> assign(:access, access)
    |> assign(:is_member, access.member?)
    |> assign(:direct_blocked_id, direct_blocked_id(socket, access, group))
    # A member who leaves (or is removed) leaves the app's live room too.
    |> AppLive.sync()
  end

  # In a direct conversation closed by a block, the other member when the
  # viewer is who blocked them: the composer offers to lift it.
  defp direct_blocked_id(socket, %Access{closed?: true}, %Group{id: group_id}),
    do: ProfileBlocks.blocked_member_id(socket.assigns.current_profile, group_id)

  defp direct_blocked_id(_socket, _access, _group), do: nil

  # While a preview lasts, every event passes `AccessPreview.guard/3`.
  defp guard_preview(%{assigns: %{access_preview: %{}}} = socket),
    do: attach_hook(socket, :access_preview, :handle_event, &AccessPreview.guard/3)

  defp guard_preview(socket), do: socket

  defp preview_exit_path(socket, group \\ nil) do
    group = group || socket.assigns.group
    tab = Map.get(socket.assigns, :active_tab) || PageRules.default_tab(group)
    ~p"/groups/#{group.id}/#{tab}"
  end

  # After the viewer changed roles: their own access and the roles tab. Other
  # viewers catch up through the `group_roles_updated` broadcast.
  defp reload_access(socket) do
    group = socket.assigns.group

    socket
    |> assign_access(Social.get_group_access(socket.assigns.current_profile, group))
    |> put_active_alt_description()
    |> maybe_load_roles(group, socket.assigns.active_tab)
  end

  defp empty_new_role_form, do: to_form(Social.change_group_role(%GroupRole{}))

  defp mention_candidate_payload(%{kind: :role} = role) do
    %{
      kind: "role",
      name: role.name,
      everyone: role.key == GroupRole.everyone_key(),
      hint:
        ngettext("Role · %{count} member", "Role · %{count} members", role.member_count,
          count: role.member_count
        )
    }
  end

  defp mention_candidate_payload(%{kind: :profile} = profile) do
    %{
      kind: "profile",
      name: profile.name,
      avatar_url: PotokIdeWeb.Avatars.profile_avatar_url(profile)
    }
  end

  defp parse_permission(permission) do
    Enum.find(GroupRole.permissions(), &(Atom.to_string(&1) == permission))
  end

  defp parse_permission_state("allow"), do: :allow
  defp parse_permission_state("deny"), do: :deny
  defp parse_permission_state("neutral"), do: :neutral
  defp parse_permission_state(_state), do: nil

  # Whether the group elects its admins and what the viewer may do about it,
  # for the edit tab; nil where a group cannot.
  defp elections_option(group, access) do
    if Effects.group_allowed?(group) do
      %{
        on?: group.elects_admins,
        can_switch_on?: access.admin? and not group.elects_admins,
        can_propose_end?:
          group.elects_admins and Effects.may_propose?(access, group, :end_elections)
      }
    end
  end

  # How a request to join is decided, for a public group, where one can ask:
  # an admin may change it.
  defp join_rule_option(group, access) do
    if Effects.group_allowed?(group) and group.is_public do
      %{editable?: access.admin?}
    end
  end

  defp too_many_values_message, do: gettext("Too many messages at once. Try again in a moment.")

  defp access_error_message(:not_permitted),
    do: gettext("Your roles in this group do not allow that.")

  defp access_error_message(:elected_mode),
    do: gettext("Electing admins ends only by a decision of a poll.")

  defp access_error_message(:last_admin), do: gettext("A group must keep at least one admin.")

  defp access_error_message(:elected_role),
    do: gettext("This group elects its admins: Admin comes and goes by a decision of a poll.")

  defp access_error_message(:elected_admin),
    do: gettext("This group elects its admins: only a decision of a poll removes an admin.")

  defp access_error_message(:direct_group),
    do: gettext("Direct conversations do not have roles or invitations.")

  defp access_error_message(:manifest_is_inherited),
    do: gettext("This group inherits its roles. Create its own manifest to change them.")

  defp access_error_message(:root_manifest_is_fixed),
    do: gettext("The default manifest cannot be changed.")

  defp access_error_message(:own_manifest),
    do: gettext("This group already has its own manifest.")

  defp access_error_message(:builtin_role),
    do: gettext("The admin and everyone roles cannot be renamed or deleted.")

  defp access_error_message(:role_not_found), do: gettext("Role not found.")

  defp access_error_message(:process_profile),
    do: gettext("An app's process leaves its app's group only when its rule is removed.")

  defp access_error_message(:inherited_member),
    do: gettext("This member comes from the parent group. Remove them there.")

  defp access_error_message(:inherited_role),
    do: gettext("This role comes from the parent group. Change it there.")

  defp access_error_message(:not_a_group_member),
    do: gettext("That profile is not a group member.")

  defp access_error_message(_reason), do: gettext("Could not update roles.")

  defp changeset_error_message(%Ecto.Changeset{errors: [{field, error} | _]}) do
    "#{Phoenix.Naming.humanize(field)} #{translate_error(error)}"
  end

  defp changeset_error_message(_changeset), do: gettext("Could not update roles.")

  # The first thing wrong with a rule, its vote's fields included.
  defp rule_error_message(%Ecto.Changeset{} = changeset) do
    changeset
    |> Ecto.Changeset.traverse_errors(&translate_error/1)
    |> first_error() || gettext("Could not save the rule.")
  end

  defp first_error(errors) when is_map(errors),
    do: Enum.find_value(errors, fn {_field, inner} -> first_error(inner) end)

  defp first_error([message | _rest]) when is_binary(message), do: message
  defp first_error(_errors), do: nil

  # The value a thread group was started from, shown above its chat.
  defp maybe_load_thread_origin(socket, group, active_tab) do
    thread_origin =
      if group.parent_value_id && needs_values?(group, active_tab) do
        Social.get_thread_origin(socket.assigns.current_profile, group)
      end

    assign(socket, :thread_origin, thread_origin)
  end

  defp maybe_load_value_parent_options(socket, _group, active_tab) do
    if needs_value_parent_options?(socket, active_tab) do
      socket
      # skip loading parent options
      # |> assign(:value_parent_options, value_parent_options(Social.list_group_values(group)))
    else
      socket
    end
  end

  # A value that just arrived is the newest one the viewer has seen, so its id
  # is the read marker; no need to look up the group's latest value. Only members
  # have unread counts, and in an open chat everyone on the page would write it.
  #
  # Writing it for every value cost one database write per viewer per value
  # (a group of ~140 viewers wrote 120 per post in the load test). The page
  # writes it at most once every few seconds, with the newest id it has
  # shown, and when it leaves (`terminate/2`). The profile's other pages learn
  # of it that much later.
  defp mark_value_read(%{assigns: %{is_member: false}} = socket, %Value{}), do: socket
  defp mark_value_read(%{assigns: %{access_preview: %{}}} = socket, %Value{}), do: socket

  defp mark_value_read(socket, %Value{id: value_id}) do
    pending = max(socket.private[:read_marker_value_id] || 0, value_id)
    socket = put_private(socket, :read_marker_value_id, pending)

    cond do
      @read_marker_delay_ms == 0 ->
        flush_read_marker(socket)

      socket.private[:read_marker_scheduled?] ->
        socket

      true ->
        Process.send_after(self(), :flush_read_marker, @read_marker_delay_ms)
        put_private(socket, :read_marker_scheduled?, true)
    end
  end

  defp flush_read_marker(socket) do
    case socket.private[:read_marker_value_id] do
      nil ->
        socket

      value_id ->
        write_read_marker(socket.assigns.current_profile, socket.assigns.group, value_id)

        socket
        |> put_private(:read_marker_value_id, nil)
        |> PushClear.chat(socket.assigns.group.id)
    end
  end

  # The pages of a busy group write their markers together, a moment later
  # (`ReadMarkers`); the test config, which writes at once, writes it here.
  defp write_read_marker(profile, group, value_id) do
    if @read_marker_delay_ms == 0,
      do: _ = Social.mark_group_values_read(profile, group, value_id),
      else: ReadMarkers.mark(profile.id, group.id, value_id)
  end

  # Only members have unread counts, so only they get a marker; someone
  # reading an open chat from outside has none to move.
  defp maybe_mark_group_values_read(%{assigns: %{access_preview: %{}}} = socket, _group, _tab),
    do: socket

  defp maybe_mark_group_values_read(socket, group, active_tab) do
    profile = socket.assigns.current_profile

    cond do
      not (needs_values?(group, active_tab) and profile != nil and socket.assigns.is_member) ->
        socket

      socket.private[:unread_noted] == {group.id, profile.id} ->
        _ = Social.mark_group_values_read(profile, group)
        PushClear.chat(socket, group.id)

      true ->
        socket
        |> note_unread_start(profile, group)
        |> PushClear.chat(group.id)
    end
  end

  # The divider stands above the first value the profile had not read when it
  # opened the chat, so that is noted as the marker moves, once per visit to
  # the tab: a reload would find nothing unread, and values that came while
  # the chat was open are read, though their marker may not be written yet.
  defp note_unread_start(socket, profile, group) do
    start = Social.read_group_chat(profile, group)

    socket
    |> put_private(:unread_noted, {group.id, profile.id})
    |> put_private(:open_at_divider?, start != nil)
    |> assign(:unread_divider, start)
  end

  # Leaving the chat tab ends the visit: coming back measures again.
  defp forget_unread_start(socket) do
    socket
    |> put_private(:unread_noted, nil)
    |> put_private(:open_at_divider?, false)
    |> assign(:unread_divider, nil)
  end

  defp assign_group_unread_counts(socket) do
    assign_group_unread_counts(socket, current_unread_overview(socket))
  end

  defp unread_counts_for(socket, groups) do
    socket
    |> current_unread_overview()
    |> Social.unread_counts_for(Enum.map(groups, & &1.id))
  end

  # The overview the page keeps up to date; only a page that has not loaded
  # its panel yet counts.
  defp current_unread_overview(socket) do
    socket.assigns.unread_overview || Social.unread_overview(socket.assigns.current_profile)
  end

  # Every count holds the threads the viewer takes part in, hidden or not, so
  # a value in one can be followed from the header's badge down to it: the
  # rows lead to the group, and there the threads switch and the chat's
  # thread links show it.
  defp assign_group_unread_counts(%{assigns: %{group: group}} = socket, overview) do
    tree_ids =
      case Map.get(socket.assigns, :sub_group_tree) do
        %{ids: ids} -> ids
        nil -> []
      end

    # The root's pinned groups count too, for their strip.
    pin_ids = for %{group: %{id: id}} <- Map.get(socket.assigns, :root_pins) || [], do: id

    group_ids =
      [group.id | Enum.map(Map.get(socket.assigns, :loaded_children, []), & &1.id)] ++
        tree_ids ++ pin_ids

    group_unread_counts = Social.unread_counts_for(overview, group_ids)
    current_group_unread_count = get_in(overview.groups, [group.id, :own]) || 0
    group_muted_unread_counts = Social.muted_unread_counts(overview, group_ids)

    sub_groups_unread_count =
      max(Map.get(group_unread_counts, group.id, 0) - current_group_unread_count, 0)

    %{direct: direct_sub_groups_unread_count, other: other_sub_groups_unread_count} =
      Social.child_unread_summary(overview, group.id)

    thread_unread_counts = Social.thread_unread_counts(overview, [group.id | tree_ids])

    socket
    |> assign(:thread_unread_counts, thread_unread_counts)
    |> assign(:thread_sub_groups_unread_count, thread_unread_counts |> Map.values() |> Enum.sum())
    |> assign(:group_unread_counts, group_unread_counts)
    |> assign(:group_muted_unread_counts, group_muted_unread_counts)
    |> assign(:current_group_unread_count, current_group_unread_count)
    |> assign(:sub_groups_unread_count, sub_groups_unread_count)
    |> assign(:direct_sub_groups_unread_count, direct_sub_groups_unread_count)
    |> assign(:other_sub_groups_unread_count, other_sub_groups_unread_count)
    |> put_sub_group_tree_unread_counts()
    |> GroupSidebar.counted(overview)
  end

  # Each folder carries its own unread count instead of the folder view
  # taking the whole map: LiveView re-sends a `:for` entry only when its
  # node changed, so a new value re-sends just the folders on its path.
  defp put_sub_group_tree_unread_counts(%{assigns: %{sub_group_tree: %{} = tree}} = socket) do
    counts = socket.assigns.group_unread_counts
    assign(socket, :sub_group_tree, %{tree | nodes: put_node_unread_counts(tree.nodes, counts)})
  end

  defp put_sub_group_tree_unread_counts(socket), do: socket

  defp put_node_unread_counts(nil, _counts), do: nil

  defp put_node_unread_counts(nodes, counts) do
    Enum.map(nodes, fn node ->
      %{
        node
        | children: put_node_unread_counts(node.children, counts),
          unread_count: Map.get(counts, node.group.id, 0)
      }
    end)
  end

  defp assign_child_pending_join_request_counts(%{assigns: %{current_profile: nil}} = socket) do
    assign(socket, :child_pending_join_request_counts, %{})
  end

  defp assign_child_pending_join_request_counts(socket) do
    assign(
      socket,
      :child_pending_join_request_counts,
      manageable_pending_join_request_counts(
        socket.assigns.current_profile,
        Map.get(socket.assigns, :loaded_children, [])
      )
    )
  end

  defp maybe_push_root_group_unread_count(socket) do
    if connected?(socket) do
      push_event(socket, "root_group_unread_count_updated", %{
        count: socket.assigns.root_group_unread_count
      })
    else
      socket
    end
  end

  # A sub-group concerns this page's list when the list is on screen and
  # holds it, or when it may be on it or counted by it (hidden threads have a
  # count): a public one where the list shows public groups (the root only
  # with its switch on), one that inherits this group's members when the
  # viewer is one, or the viewer's own. The folder view is always read again,
  # as its open folders are not tracked here.
  # The root keeps the public groups the viewer follows while it hides the
  # others, and narrows to them: a follow made on another page changes its
  # list and its map.
  defp follows_changed(
         %{assigns: %{group: %Group{is_root: true}}} = socket,
         {:follow_changed, _profile_id, _group_id}
       ) do
    socket =
      if socket.assigns.show_public_sub_groups and socket.assigns.children_relation != "follower",
        do: socket,
        else: schedule_refresh(socket, :children)

    RootMapState.follows_changed(socket)
  end

  defp follows_changed(socket, _message), do: socket

  # A notice that came, was read or went changes the news among the
  # sub-groups.
  defp notices_changed(socket, {:received, _profile_id, _notice_id, _group_id}),
    do: news_changed(socket)

  defp notices_changed(socket, {:read, _profile_id}), do: news_changed(socket)

  defp notices_changed(socket, {:deleted, _profile_id, _notice_id, _group_id, true}),
    do: news_changed(socket)

  defp notices_changed(socket, _message), do: socket

  # The shortcut a row's menu was opened by, when it leads to the row's group
  # and the viewer sees the group it stands in.
  defp row_shortcut(_socket, _group, nil), do: nil

  defp row_shortcut(socket, %Group{id: group_id}, shortcut) do
    with {shortcut_id, ""} <- Integer.parse(to_string(shortcut)),
         %{shortcut: %{target_id: ^group_id}} = found <-
           Social.get_group_shortcut(socket.assigns.current_profile, shortcut_id) do
      found
    else
      _other -> nil
    end
  end

  defp child_on_list?(socket, child) do
    %{group: group, active_tab: active_tab, current_profile: profile} = socket.assigns

    cond do
      not needs_children?(group, active_tab) ->
        false

      socket.assigns[:sub_groups_view] == "tree" ->
        true

      Enum.any?(socket.assigns.loaded_children, &(&1.id == child.id)) ->
        true

      child.public? and (socket.assigns[:show_public_sub_groups] == true or not group.is_root) ->
        true

      child.inherits? and socket.assigns[:is_member] == true ->
        true

      child.creator_id == profile.id ->
        true

      # A shortcut to one of the viewer's groups, placed by someone else.
      MapSet.member?(ProfileAuth.unread_groups(socket), child.id) ->
        true

      # The root hides the public groups the viewer is not in, but those it follows.
      true ->
        child.public? and Notices.follows?(profile, child.id)
    end
  end

  defp needs_children?(group, active_tab) do
    active_tab == "sub_groups" or (group.parent_id == nil and active_tab == "values")
  end

  defp needs_members?(group, active_tab) do
    group.parent_id != nil and active_tab == "members"
  end

  # `?role=` narrows the Members tab to those who hold a role of the manifest
  # in force. Everyone is every member, so it narrows nothing.
  defp members_role_param(key, "members", %Access{manifest: %{roles: roles}})
       when is_binary(key) and key != "everyone" do
    if Enum.any?(roles, &(&1.key == key)), do: key
  end

  defp members_role_param(_key, _active_tab, _access), do: nil

  # Another role starts the list again from its first page.
  defp put_members_role(%{assigns: %{members_role: role}} = socket, role), do: socket

  defp put_members_role(socket, role) do
    socket
    |> assign(:members_role, role)
    |> assign(:members_pagination, default_pagination(@members_page_size))
  end

  defp needs_values?(group, active_tab) do
    group.parent_id != nil and active_tab == "values"
  end

  defp needs_value_parent_options?(socket, active_tab) do
    socket.assigns.is_member and active_tab == "create_group"
  end

  defp home_page_options do
    [
      {gettext("Description"), :description},
      {gettext("Messages"), :chat},
      {gettext("Sub-groups"), :subgroups}
    ]
  end

  # Direct conversations are flat, so they have no folder view.
  defp normalize_sub_groups_view("tree", sub_groups_kind) when sub_groups_kind != "direct",
    do: "tree"

  defp normalize_sub_groups_view(_view, _sub_groups_kind), do: "list"

  defp normalize_sub_groups_kind(_kind, %Group{is_root: false}), do: "other"
  defp normalize_sub_groups_kind("direct", %Group{is_root: true}), do: "direct"
  defp normalize_sub_groups_kind("other", %Group{is_root: true}), do: "other"
  defp normalize_sub_groups_kind(_, %Group{is_root: true}), do: "other"

  defp normalize_children_search_query(query) when is_binary(query) do
    query
    |> String.trim()
    |> String.slice(0, 120)
  end

  defp normalize_children_search_query(_), do: ""

  defp child_group_direct_filter("direct"), do: true
  defp child_group_direct_filter("other"), do: false
  defp child_group_direct_filter(_), do: false

  # The relation stands in the address of a tab that lists sub-groups, but
  # not of the direct conversations, which it leaves alone, so going back
  # finds it again. Elsewhere the page keeps the one picked, and the links
  # back to the sub-groups put it in their address again.
  defp route_relation(params, group, active_tab, sub_groups_kind, current) do
    if needs_children?(group, active_tab) and sub_groups_kind != "direct" do
      relation = Map.get(params, "relation")
      if relation in Social.child_group_relations(), do: relation
    else
      current
    end
  end

  # Another relation reads the requests and notices of the news anew.
  defp put_children_relation(socket, relation) do
    if relation == socket.assigns.children_relation,
      do: socket,
      else:
        assign(socket,
          children_relation: relation,
          children_news_extra: nil,
          children_news_ids: nil
        )
  end

  # The sub-groups of this page in the address the page shows them, with
  # `changes` (`:relation`, `:sub_groups_view`, `:sub_groups_kind`) applied.
  defp children_path(socket, changes) do
    %{group: group, active_tab: active_tab} = socket.assigns

    group_tab_path(
      group,
      active_tab,
      Keyword.merge(
        [
          sub_groups_kind: socket.assigns.sub_groups_kind,
          sub_groups_view: socket.assigns.sub_groups_view,
          relation: socket.assigns.children_relation
        ],
        changes
      )
    )
  end

  # The count is only loaded for profiles that manage access requests.
  defp group_tab_path(%Group{} = group, tab, opts) do
    base_path = ~p"/groups/#{group.id}/#{tab}"

    query_params =
      %{}
      |> maybe_put_sub_groups_kind_query(group, tab, opts[:sub_groups_kind])
      |> maybe_put_sub_groups_view_query(group, tab, opts)
      |> maybe_put_relation_query(group, tab, opts)

    append_query_params(base_path, query_params)
  end

  # Every sub-group is the default, so only a relation picked shows up.
  defp maybe_put_relation_query(query_params, group, tab, opts) do
    relation = opts[:relation]

    if relation in Social.child_group_relations() and needs_children?(group, tab) and
         normalize_sub_groups_kind(opts[:sub_groups_kind], group) != "direct" do
      Map.put(query_params, "relation", relation)
    else
      query_params
    end
  end

  defp maybe_put_sub_groups_kind_query(query_params, group, tab, sub_groups_kind) do
    if group.is_root and needs_children?(group, tab) do
      Map.put(query_params, "sub_groups_kind", normalize_sub_groups_kind(sub_groups_kind, group))
    else
      query_params
    end
  end

  # The list is the default, so only the folder view shows up in the URL.
  defp maybe_put_sub_groups_view_query(query_params, group, tab, opts) do
    sub_groups_kind = normalize_sub_groups_kind(opts[:sub_groups_kind], group)

    if needs_children?(group, tab) and
         normalize_sub_groups_view(opts[:sub_groups_view], sub_groups_kind) == "tree" do
      Map.put(query_params, "view", "tree")
    else
      query_params
    end
  end

  defp append_query_params(path, query_params) when map_size(query_params) == 0, do: path

  defp append_query_params(path, query_params) do
    path <> "?" <> URI.encode_query(query_params)
  end

  # A parent the profile cannot see would only turn it away: the root lists
  # such a group instead (`Social.list_child_groups_for_profile/3`).
  defp back_path(%Group{parent_id: parent_id, parent_value_id: value_id}, path) do
    cond do
      not Enum.any?(path, &(&1.id == parent_id)) -> ~p"/groups"
      value_id -> ~p"/groups/#{parent_id}/values"
      true -> ~p"/groups/#{parent_id}/sub_groups"
    end
  end

  # Where the arrow of the sub-groups panel leads: one level up, to the
  # sub-groups of the parent in the view and with the relation this page
  # shows (`shown`). The root stands in for a parent the profile cannot see,
  # as in `back_path/2`.
  defp parent_sub_groups(%Group{parent_id: nil}, _path, _shown, _profile), do: nil

  defp parent_sub_groups(%Group{parent_id: parent_id}, path, shown, profile) do
    case Enum.find(path, &(&1.id == parent_id)) || Enum.find(path, & &1.is_root) do
      nil ->
        %{path: ~p"/groups", label: gettext("Groups")}

      %Group{is_root: true} = root ->
        %{
          path: group_tab_path(root, "sub_groups", shown),
          label: gettext("Groups")
        }

      %Group{} = parent ->
        %{
          path: group_tab_path(parent, "sub_groups", shown),
          label:
            gettext("Sub-groups of %{name}",
              name: Components.group_identity_name(parent, profile)
            )
        }
    end
  end

  defp delete_group_redirect_path(nil), do: ~p"/groups"
  defp delete_group_redirect_path(parent_id), do: ~p"/groups/#{parent_id}"

  # The rules live in `PageRules`, where the access overview asks them too.
  defp normalize_active_tab(tab, group, %Access{} = access),
    do: PageRules.tab(tab, group, access, PageRules.lazy_facts(group))

  defp calendar_tab?(group, access),
    do: PageRules.calendar?(group, access, PageRules.lazy_facts(group))

  defp polls_section?(group, access),
    do: PageRules.polls_section?(group, access, PageRules.lazy_facts(group))

  # A changed poll leaves a section that is there as it is; a new or deleted
  # one may make or take it, asked a moment later.
  defp refresh_polls_section(%{assigns: %{polls_section?: true}} = socket, {:changed, _poll_id}),
    do: socket

  defp refresh_polls_section(socket, {kind, _poll_id}) when kind in [:changed, :deleted],
    do: schedule_refresh(socket, :polls_section)

  defp refresh_polls_section(socket, _message), do: socket

  defp root_kind_class(active?) do
    [
      "inline-flex h-9 min-w-11 cursor-pointer items-center justify-center gap-1.5 rounded-full px-3 text-sm font-semibold transition duration-150 ease-out active:scale-95 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40",
      if(active?,
        do: "bg-base-100 text-base-content shadow-sm",
        else: "text-base-content/65 hover:text-base-content"
      )
    ]
  end

  defp header_tabs(group, member?, active_tab, flags, {unread, sub_groups_unread, requests}) do
    badges = %{
      "values" => %{badge: unread, badge_id: "group-values-unread-badge"},
      "sub_groups" => %{badge: sub_groups_unread, badge_id: "group-sub-groups-unread-badge"},
      "members" => %{
        badge: requests,
        badge_id: "group-join-requests-badge",
        badge_tone: :attention
      }
    }

    group
    |> GroupMenu.sections(member?, flags)
    |> Enum.map(fn section ->
      section
      |> Map.merge(%{
        id: "group-#{section.key}-summary",
        active?: section_active?(section, group, active_tab)
      })
      |> Map.merge(Map.get(badges, section.tab, %{}))
    end)
  end

  defp section_active?(%{tab: "sub_groups"}, group, active_tab),
    do: needs_children?(group, active_tab)

  defp section_active?(section, _group, active_tab), do: section.tab == active_tab

  # Header shortcuts of the root: the active one gets a thin ring. `-m-1 p-1`
  # makes room for it around the icon without taking more room in the header.
  defp header_shortcut_class(active?) do
    [
      "relative -my-1 inline-flex cursor-pointer items-center justify-center rounded-full p-1 transition duration-150 hover:bg-base-200 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40",
      active? && "ring-1 ring-base-content/30"
    ]
  end

  # The tab that folds the bars away and the one that brings them back: both
  # hang from an edge above them. Solid, not blurred: a blur inside the blurred
  # header shows only the header.
  defp group_bars_tab_class do
    "inline-flex w-12 items-center justify-center rounded-b-2xl border-x border-b border-base-300/70 bg-base-100 text-base-content/60 shadow-sm transition duration-150 hover:bg-base-200 hover:text-base-content focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40 active:scale-95"
  end

  defp normalize_select_nil(attrs, key) when is_binary(key) do
    case Map.get(attrs, key) do
      "" -> Map.put(attrs, key, nil)
      _ -> attrs
    end
  end

  defp pending_request_label(%{poll_id: poll_id}) when not is_nil(poll_id),
    do: gettext("The group votes on your request")

  defp pending_request_label(_request), do: gettext("Access request pending")

  defp handle_join_request_action(socket, id, action, success_message) do
    current_profile = socket.assigns.current_profile
    group = socket.assigns.group

    case Integer.parse(id) do
      {request_id, ""} ->
        case action.(current_profile, group, request_id) do
          {:ok, _result} ->
            {:noreply,
             socket
             |> put_flash(:info, success_message)
             |> refresh_group_data()}

          {:error, :not_permitted} ->
            {:noreply, put_flash(socket, :error, access_error_message(:not_permitted))}

          {:error, :request_not_found} ->
            {:noreply, put_flash(socket, :error, gettext("Access request not found."))}

          {:error, :in_vote} ->
            {:noreply, put_flash(socket, :error, RequestDialogs.error_message(:in_vote))}

          {:error, %Ecto.Changeset{}} ->
            {:noreply, put_flash(socket, :error, gettext("Could not update access request."))}

          {:error, _reason} ->
            {:noreply, put_flash(socket, :error, gettext("Could not update access request."))}
        end

      _ ->
        {:noreply, put_flash(socket, :error, gettext("Access request not found."))}
    end
  end

  defp can_view_group?(group, is_member),
    do: PageRules.sees_group?(group, %Access{member?: is_member})

  # Links to a public event in its group's calendar (push notifications,
  # calendar files) open it in the root calendar for those who are no
  # members of the group and cannot open its calendar (a private group).
  defp public_event_path(
         %{"tab" => "calendar", "event" => event_id} = params,
         %Access{member?: false},
         active_tab,
         %Profile{} = profile
       )
       when active_tab != "calendar" do
    with {id, ""} <- Integer.parse(event_id),
         {:ok, event} <- Events.get_event(profile, id) do
      query = params |> Map.take(["month", "on"]) |> Map.put("event", event.id)
      ~p"/groups/#{Social.get_root_group!().id}/calendar?#{query}"
    else
      _ -> nil
    end
  end

  defp public_event_path(_params, _access, _active_tab, _profile), do: nil
end
