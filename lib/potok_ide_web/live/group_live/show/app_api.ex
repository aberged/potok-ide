defmodule PotokIdeWeb.GroupLive.Show.AppApi do
  @moduledoc """
  Server side of the API that apps in `uses_api` groups reach from their
  sandboxed iframe (`potok_app_sdk.js` -> `GroupAppFrame` hook -> `app_api`).

  The hook only forwards whitelisted methods, but every permission is checked
  here again: the iframe content is written by the group's editors and runs
  for every viewer.

  A group has one app per description: the default one (`app_id` "") and
  each alternative description with `uses_api`. Calls act on the description
  on screen (`active_alt_description`) and name the app they come from, so a
  call that was on its way while the viewer switched apps is refused.

  An app also keeps the groups right under its own (`list_children`,
  `create_child` and the rest), or one or two levels deeper with `under`, as a
  site keeps its sections in its `.site` and its articles in those sections.
  That acts in the viewer's name, so it works
  only for a viewer who may edit the app's group. They are the ones who could
  rewrite the app anyway, and by default only admins hold that permission.
  A reaction is the one exception (`toggle_group_reaction`): it needs a reader,
  not an editor, so it asks only what the same reaction asks on the group's
  page. The price is that an app can add one in its viewer's name unasked, to a
  group below it, where the viewer sees it and can take it back.

  A vote is not like that: it can be final. So the app only reads polls, and the
  voting and the form open on the page itself, over the app (`open_poll`,
  `open_poll_form`).

  What an app gets, its editors may come to have, as its code is theirs. So an
  app that is not one of Potok's builds gets a closed group below it, or the
  name of the one above, only when they all see that group too, whatever its
  viewer sees (`AppViewer`, `viewer/1`); any other is `not_found` and in no list
  or count. Where it only sends its viewer (`open_group`, `show_group`,
  `share_group`), the viewer's own rights count, as Potok opens the group and
  the app gets nothing of it.

  Values in a collection (`collection` on `insert_value` and `list_values`, and
  the calls after them) go through `PotokIde.Social.AppData`, under the rules
  the app's editors keep in its config: who writes, who reads all and who only
  their own, and what a value may carry. A non-member of a public group gets
  there too when a rule is public.

  A map (`map_config`, `list_places`) shows the direct sub-groups the viewer
  sees that have a place (`Group.latitude`), a point, an area or a route, with
  the borders and lines of the last two from `place_shapes`, and
  `create_place` adds a point there:
  a group from a preset, asked of whoever may make a sub-group by hand, as the
  page's own menu asks. It takes a description too (`description`,
  `description_format`), written from one of the group's templates, so a new
  place can be opened with its text already there; an app's kind keeps its own
  HTML. `show_group` opens a sub-group's description on the
  page, over the app (`GroupSheet`), where its own apps run with that group's
  rights: an app never runs another app's code. `open_map` takes the viewer to
  the root's map at a point the app keeps, such as a farm, with the group's
  picture on the pin (`RootMapState`, `?point=`); the group's own place stays
  as it is.

  An app keeps events in its group's calendar under keys of its own
  (`save_event`, `cancel_event`), with its viewer's rights to the calendar,
  and sets the viewer's own reminders for them (`set_event_reminders`):
  Naručivanje's rounds, each a deadline, a trip and a handout. It reaches no
  event a person added, and its events are never announced in the chat
  (`PotokIde.Events.AppEvents`).

  Reads are free, but counts and sums (`summarize_values`, `aggregate_values`)
  scan every value the app keeps and hold the page for up to five seconds, so
  they are limited per viewer (`PotokIde.RateLimit`, `:app_heavy_read`).

  The templates of a group's own (`list_templates`, `render_template`) are
  the group's and those of every group above it (`GroupTemplates`). Only the
  server renders them, so FeedCreator and Uredi grupu write the same HTML; a
  built-in template the app renders itself. They are the editors' and also
  whoever may make a sub-group here (a map's places), as `create_place` takes
  a description.

  A map's place takes pictures and videos before the place exists
  (`prepare_upload` with `image` or `media`): a member who may make a
  sub-group sends them, and Potok puts them in the app's public group of files,
  made if the map has none yet. Only Potok's own builds of the map get that;
  any other app keeps them to its editors.

  A guest, a visitor without an account at a group that opened its
  description to guests (`PotokIdeWeb.GroupLive.GuestApp`), has no profile.
  It gets only the calls of `@guest_methods`, with the sight of a guest: the
  public groups, and the descriptions of those open to guests. A sub-group
  opens over the app as text (`GuestSheet`). Everything else is refused, and
  a method belongs to neither list only by being in `@open_methods`, whose own
  checks decide (`insert_value`, `list_values`): `allowed_turn/2` refuses
  every other method for a guest, so a new method is never a guest's by
  accident.
  """
  use Gettext, backend: PotokIdeWeb.Gettext
  use PotokIdeWeb, :verified_routes

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [push_navigate: 2, put_private: 3, redirect: 2]

  alias PotokIde.Events.AppEvents
  alias PotokIde.Polls
  alias PotokIde.Processes
  alias PotokIde.Polls.{Poll, Rules, View}
  alias PotokIde.{MapTiles, RateLimit}
  alias PotokIde.Social

  alias PotokIde.Social.{
    Access,
    AppBuilds,
    AppData,
    AppFiles,
    AppProcesses,
    AppProfileStore,
    AppViewer,
    DrawnProcesses,
    Group,
    GroupAreas,
    GroupPins,
    GroupPresets,
    GroupTemplate,
    GroupTemplates,
    NameSearch,
    ProfileDetails,
    ScheduledPublications,
    ValueAttachment,
    ValueRules
  }

  alias PotokIdeWeb.AppFileToken
  alias PotokIdeWeb.AppFrameKey
  alias PotokIdeWeb.Avatars
  alias PotokIdeWeb.GroupLive.GuestSheet
  alias PotokIdeWeb.GroupLive.Show

  alias PotokIdeWeb.GroupLive.Show.{
    AppDecision,
    AppHost,
    AppLive,
    Components,
    GroupSheet,
    PollForm,
    PollsState,
    ProcessForm,
    ProcessesState,
    RolesTab
  }

  alias PotokIdeWeb.PinIcons
  alias PotokIdeWeb.PostTemplates.{Custom, Post}
  alias PotokIdeWeb.PublicPreview

  # Token bucket for writes: bursts of up to @write_burst, refilled over @write_window_ms.
  @write_burst 30
  @write_window_ms Application.compile_env(:potok_ide, :app_write_window_ms, 10_000)

  @max_list_limit 200

  # Sub-groups carry their rendered descriptions, so their pages stay short.
  @default_subgroup_limit 20
  @max_subgroup_limit 50

  # The methods that need a profile. A guest is refused every one of them by
  # `allowed_turn/2`, before the method's own checks, whatever it asks there.
  @signed_in_methods ~w(
    list_subgroups get_subgroup search_subgroups open_group open_map get_group list_children
    get_child create_child create_children update_child withdraw_child move_child
    preview_description apply_access_to_children update_description
    list_templates render_template
    toggle_group_reaction share_group list_polls get_poll open_poll open_poll_form
    save_config update_value delete_value delete_values grade_value list_roles
    set_notifications ensure_file_groups file_url prepare_upload
    map_config list_places list_places_at create_place show_group place_shapes
    list_processes complete_task retry_process cancel_process
    list_waiting open_process_form list_startable open_process_start
    list_personal get_personal set_personal delete_personal
    save_event cancel_event set_event_reminders
    join_live leave_live broadcast
  )

  # What a guest may call: reads, with a guest's sight (`Social` takes nil for
  # the viewer there). Everything else is refused for a guest. A test reads
  # this list against the methods of `run/3`, so a new method has to choose a
  # side.
  @guest_methods ~w(
    get_group list_subgroups get_subgroup search_subgroups open_group share_group show_group
    get_description current_profile get_config summarize_values aggregate_values
    list_polls get_poll
    map_config list_places list_places_at place_shapes
  )

  # Methods anyone may call, whose own checks decide: a member's, or a public
  # rule's (`insert_value` and `list_values` ask `signed_in/1` and
  # `require_member/2` themselves).
  @open_methods ~w(insert_value list_values)

  # The calls that give an app groups other than its own, or act on them, and so
  # ask whose sight counts (`viewer/1`).
  @group_methods ~w(
    get_group list_subgroups get_subgroup search_subgroups toggle_group_reaction
    list_places list_places_at place_shapes create_place list_templates
    list_children get_child create_child create_children update_child withdraw_child
    move_child apply_access_to_children
  )

  # Closed groups an app made that its page remembers for it (`viewer/1`).
  @max_made 1_000

  # What a guest's frame answers itself, in the browser (`GroupAppFrame`): the
  # app's personal memory, which a guest without a profile keeps there.
  @local_guest_methods ~w(list_personal get_personal set_personal delete_personal)

  # Every pin a map gets in one call; a bigger map reads by view, gathered on
  # the server (`list_places` with `bbox`). Tests set a smaller one.
  @max_places 2_000
  # Borders a map may ask for at once.
  @max_shapes 100
  # The places of a spot a big map lists (`list_places_at`).
  @max_spot 50

  # Sub-groups one `create_children` makes, and the length of their keys.
  @max_children_per_call 100
  @max_key_length 64

  # A filter of a page of values, as JSON: kept small, as it is matched in SQL.
  @max_match_bytes 4_096

  # All an app may set on a group, besides its place (`place_attrs/1`). Never
  # `uses_api`: an app that made another app would run its code for every
  # viewer of that group. Never `external_key` here: only `create_children`
  # gives one, once.
  @child_fields ~w(name description description_format is_public inherits_members inherit_role_keys)

  def new_bucket do
    %{tokens: @write_burst, refilled_at: System.monotonic_time(:millisecond)}
  end

  @doc "Writes an open page makes in a row before it waits for tokens."
  def write_burst, do: @write_burst

  @doc "The time in which a page's write tokens fill up again, in milliseconds."
  def write_window_ms, do: @write_window_ms

  @doc "The most sub-groups one `create_children` makes."
  def max_children_per_call, do: @max_children_per_call

  @doc "The methods a guest may call of those that otherwise take a signed-in profile."
  def guest_methods, do: @guest_methods

  @doc "The methods that need a profile (`allowed_turn/2` refuses them to a guest)."
  def signed_in_methods, do: @signed_in_methods

  @doc "The methods whose own checks decide, a member's or a public rule's."
  def open_methods, do: @open_methods

  @doc "The methods a guest's frame answers in the browser instead (`APP_FRAME_GUEST_LOCAL`)."
  def local_guest_methods, do: @local_guest_methods

  defp poll_status("closed"), do: :closed
  defp poll_status("waiting"), do: :waiting
  defp poll_status(_open), do: :open

  defp poll_payload(%View{} = view) do
    %{
      id: view.poll_id,
      question: view.question,
      description: view.description,
      kind: view.kind,
      max_choices: view.max_choices,
      closes_at: view.closes_at,
      closed_at: view.closed_at,
      open: view.open?,
      secret: view.secret?,
      public: view.public?,
      can_vote: view.can_vote?,
      voted: view.voted?,
      can_see_results: view.results?,
      can_see_details: view.details?,
      can_manage: view.manage?,
      voters_count: view.voters_count,
      outcome: view.outcome,
      winner_option_id: view.winner_option_id,
      options:
        Enum.map(
          view.options,
          &%{id: &1.id, text: &1.text, votes_count: &1.votes_count, mine: &1.mine?}
        )
    }
  end

  @doc "The id an app frame sends with its calls: \"\" for the default description."
  def app_id(nil), do: ""
  def app_id(%{id: id}), do: Integer.to_string(id)

  @doc """
  Which document calls, as the hook (`GroupAppFrame`) tells it: the app's id and
  the key of the frame's document (`AppFrameKey`).
  """
  def sender(params), do: %{app_id: params["app_id"], key: params["frame_key"]}

  @doc """
  Runs an API method for the app of `sender` (`sender/1`) and returns
  `{reply, socket}`. The frame may post anything, so parameters that are no
  object stop here.
  """
  def call(method, params, sender, socket)

  def call(_method, params, _sender, socket) when not is_map(params),
    do: {error("invalid_params", nil), socket}

  def call(method, params, %{app_id: app_id, key: key}, socket) do
    # Hooks of pages loaded before apps had ids send none; they only ran the default app.
    with true <- (app_id || "") == app_id(socket.assigns.active_alt_description),
         :ok <- allowed_turn(method, socket),
         :ok <- call_turn(method, socket) do
      run(method, params, put_viewer(method, key, socket))
    else
      false -> {error("stale_app", nil), socket}
      {:error, reply} -> {reply, socket}
    end
  end

  # Whose calls a page may make: a profile's all of them, a guest's only what
  # `@guest_methods` lists (and what `@open_methods` lets its own checks
  # decide). A method added to `run/3` and to no list is a guest's by neither:
  # `app_frame_methods_test.exs` reads the lists against the methods, and
  # `guest_app_test.exs` calls every method of the SDK as a guest.
  defp allowed_turn(_method, %{assigns: %{current_profile: %{}}}), do: :ok

  defp allowed_turn(method, %{assigns: %{current_profile: nil}})
       when method in @guest_methods or method in @open_methods,
       do: :ok

  defp allowed_turn(_method, %{assigns: %{current_profile: nil}}),
    do: {:error, error("forbidden", gettext("Your roles in this group do not allow that."))}

  # Whose sight an app has of other groups: its viewer's in a build of Potok's
  # own, nil for a guest, and in any other app an `AppViewer`.
  defp put_viewer(method, key, socket) when method in @group_methods do
    socket = put_shipped(socket)
    %{current_profile: profile, group: group} = socket.assigns
    {html, shipped?} = socket.private.app_shipped

    viewer =
      if is_nil(profile) or (shipped? and of_document?(key, html, socket)),
        do: profile,
        else: AppViewer.new(profile, group, made_ids(socket))

    put_private(socket, :app_viewer, {:ok, viewer})
  end

  defp put_viewer(_method, _key, socket), do: put_private(socket, :app_viewer, :none)

  # Whether the caller is the document made of the code the app has now. The one
  # of before may stand in the frame a while longer, as LiveView leaves the frame
  # alone while a call of it is on its way, and is not trusted by what came after
  # it. A page loaded before its hook sent the key has none to show: it is
  # trusted with no more than an app of someone's own, as only Potok's build is
  # known by its code (`AppBuilds.shipped?/1`).
  defp of_document?(nil, html, _socket), do: AppBuilds.shipped?(html)

  defp of_document?(key, html, %{assigns: assigns}) do
    %{current_profile: profile, group: group, active_alt_description: alt} = assigns
    key == AppFrameKey.sign({:profile, profile.id}, group.id, app_id(alt), html)
  end

  defp viewer(%{private: %{app_viewer: {:ok, viewer}}}), do: viewer

  # An app's code is read once, for as long as the page holds it.
  defp put_shipped(socket) do
    html = description_source(socket.assigns).description

    case socket.private do
      %{app_shipped: {^html, _shipped?}} -> socket
      _other -> put_private(socket, :app_shipped, {html, AppBuilds.shipped?(html)})
    end
  end

  # The closed groups this app made or closed itself while the page is open: it
  # had them in hand, and finishes what it began with them, as a draft that is
  # made, filled in and opened.
  defp made_ids(socket), do: Map.get(socket.private[:app_made] || %{}, made_key(socket), [])

  defp remember_made(socket, []), do: socket

  defp remember_made(socket, ids) do
    case viewer(socket) do
      %AppViewer{} ->
        made = (ids ++ (made_ids(socket) -- ids)) |> Enum.take(@max_made)
        all = Map.put(socket.private[:app_made] || %{}, made_key(socket), made)
        put_private(socket, :app_made, all)

      _sees_them_anyway ->
        socket
    end
  end

  defp made_key(%{assigns: %{group: group, active_alt_description: alt}}),
    do: {group.id, app_id(alt)}

  defp closed_ids(%Group{is_public: true}), do: []
  defp closed_ids(%Group{id: id}), do: [id]

  # A guest's calls are counted by address (`GuestApp`), and the messages of a
  # live room by the room (`AppLive`).
  defp call_turn("broadcast", _socket), do: :ok
  defp call_turn(_method, %{assigns: %{current_profile: nil}}), do: :ok
  defp call_turn(_method, socket), do: limited(:app_call, rate_key(socket))

  defp run("insert_value", %{"collection" => collection} = params, socket)
       when is_binary(collection) do
    %{group: group, active_alt_description: alt, current_scope: scope} = socket.assigns

    with {:ok, profile} <- signed_in(socket),
         {:ok, socket} <- take_write_token(socket) do
      case AppData.insert(profile, scope.account, group, alt, collection, params["data"]) do
        {:ok, value, _rule} -> {%{ok: true, value: present_value(value, socket)}, socket}
        {:error, reason} -> {data_error(reason), socket}
      end
    else
      {:error, reply} -> {reply, socket}
    end
  end

  defp run("list_values", %{"collection" => collection} = params, socket)
       when is_binary(collection) do
    %{current_profile: profile, group: group, active_alt_description: alt, access: access} =
      socket.assigns

    with {:ok, match} <- match_option(params["match"]),
         {:ok, rows, more?, total} <-
           AppData.list(profile, group, alt, access, collection,
             limit: non_negative_integer(params["limit"]),
             offset: non_negative_integer(params["offset"]),
             before_id: non_negative_integer(params["before_id"]),
             after_id: non_negative_integer(params["after_id"]),
             order_dir: optional_string(params["order_dir"]),
             mine: params["mine"] == true,
             match: match,
             total: params["total"] == true
           ) do
      values = Enum.map(rows, &Map.update!(&1, :content_format, fn f -> to_string(f) end))
      {%{ok: true, values: values, has_more: more?, total: total}, socket}
    else
      {:error, %{ok: false} = reply} -> {reply, socket}
      {:error, reason} -> {data_error(reason), socket}
    end
  end

  # The app's config and what the viewer may do in each collection it rules.
  # Members get it, and anyone where a rule is public, as the form must show.
  defp run("get_config", _params, socket) do
    %{
      current_profile: profile,
      group: group,
      active_alt_description: alt,
      access: access,
      current_scope: scope
    } = socket.assigns

    config = AppData.get_config(group, alt)
    rules = AppData.rules(config)

    if access.member? or AppData.readable_config?(config, group) do
      now = DateTime.utc_now(:second)
      account = scope && scope.account

      caps =
        Map.new(rules, fn {collection, _rule} ->
          {collection,
           ValueRules.caps(AppData.rule(config, collection), group, access, profile, now,
             written?: AppData.answered?(profile, account, group, alt, collection),
             notify?: AppData.notifications?(profile, group, alt, collection)
           )}
        end)

      {%{
         ok: true,
         config: AppData.config_payload(config, access),
         caps: caps,
         process_warnings: process_warnings(group, alt, access),
         manage: ValueRules.manage?(access),
         can_create_groups: ValueRules.manage?(access) and Access.can?(access, :create_subgroups),
         files: files_status(config, group, access),
         visible_role_keys: (alt && alt.visible_role_keys) || [],
         viewer: %{
           signed_in: not is_nil(profile),
           member: access.member?,
           profile_id: profile && profile.id,
           username: profile && profile.username
         }
       }, socket}
    else
      {error("not_a_member", gettext("You must be a group member to access group data values.")),
       socket}
    end
  end

  # Counts over a collection's answers, for those its rule lets see them.
  defp run("summarize_values", params, socket) do
    %{group: group, active_alt_description: alt, access: access} = socket.assigns

    with :ok <- heavy_read(socket),
         {:ok, summary} <-
           AppData.summarize(group, alt, access, params["collection"],
             under: string_list(params["under"]),
             keys: string_list(params["keys"]) || [],
             score: params["score"] == true
           ) do
      {%{ok: true, summary: summary_payload(summary)}, socket}
    else
      {:error, %{ok: false} = reply} -> {reply, socket}
      {:error, reason} -> {data_error(reason), socket}
    end
  end

  # Sums over the numbers in a collection, for its full readers.
  defp run("aggregate_values", %{"collection" => collection} = params, socket)
       when is_binary(collection) do
    %{group: group, active_alt_description: alt, access: access} = socket.assigns

    with :ok <- heavy_read(socket),
         {:ok, match} <- match_option(params["match"]),
         {:ok, result} <-
           AppData.aggregate(group, alt, access, collection,
             match: match,
             group_by: params["group_by"],
             fields: params["fields"],
             under: params["under"]
           ) do
      {Map.put(result, :ok, true), socket}
    else
      {:error, %{ok: false} = reply} -> {reply, socket}
      {:error, reason} -> {data_error(reason), socket}
    end
  end

  # Sums over the numbers in values outside collections, for members, with the
  # filters of `list_values`.
  defp run("aggregate_values", params, socket) do
    with :ok <-
           require_member(
             socket,
             gettext("You must be a group member to access group data values.")
           ),
         :ok <- heavy_read(socket),
         {:ok, filters} <- value_filters(params, socket),
         {:ok, result} <-
           Social.aggregate_group_data_values(
             socket.assigns.group,
             filters ++
               [group_by: params["group_by"], fields: params["fields"], under: params["under"]]
           ) do
      {Map.put(result, :ok, true), socket}
    else
      {:error, %{ok: false} = reply} -> {reply, socket}
      {:error, reason} -> {data_error(reason), socket}
    end
  end

  defp run("insert_value", params, socket) do
    with :ok <-
           require_member(
             socket,
             gettext("You must be a group member to access group data values.")
           ),
         {:ok, socket} <- take_write_token(socket) do
      attrs = %{
        "content" => "data:",
        "data" => Map.get(params, "data"),
        "content_format" => Map.get(params, "content_format") || "markdown"
      }

      case Social.create_data_value(
             socket.assigns.current_profile,
             socket.assigns.group,
             attrs,
             socket.assigns.active_alt_description
           ) do
        {:ok, value} ->
          {%{ok: true, value: Show.value_payload(value)}, socket}

        {:error, :too_large} ->
          {data_error(:too_large), socket}

        {:error, _reason} ->
          {error("invalid_value", gettext("Could not save the data value.")), socket}
      end
    else
      {:error, reply} -> {reply, socket}
    end
  end

  defp run("list_values", params, socket) do
    with :ok <-
           require_member(
             socket,
             gettext("You must be a group member to access group data values.")
           ),
         {:ok, filters} <- value_filters(params, socket),
         group = socket.assigns.group,
         {:ok, {rows, has_more?}} <-
           Social.page_group_data_value_rows(
             group,
             filters ++
               [
                 limit: non_negative_integer(params["limit"]) |> clamp_limit(),
                 offset: non_negative_integer(params["offset"]),
                 after_id: non_negative_integer(params["after_id"]),
                 before_id: non_negative_integer(params["before_id"]),
                 order_by: optional_string(params["order_by"]),
                 order_dir: optional_string(params["order_dir"])
               ]
           ) do
      total = if params["total"] == true, do: Social.count_group_data_value_rows(group, filters)
      values = Enum.map(rows, &Map.update!(&1, :content_format, fn f -> to_string(f) end))
      {%{ok: true, values: values, has_more: has_more?, total: total}, socket}
    else
      {:error, :timeout} -> {data_error(:timeout), socket}
      {:error, reply} -> {reply, socket}
    end
  end

  defp run("update_description", params, socket) do
    forbidden = gettext("Your roles in this group do not allow that.")
    current = description_source(socket.assigns)

    with true <-
           Access.can?(socket.assigns.access, :edit_group) ||
             {:error, error("forbidden", forbidden)},
         {:ok, socket} <- take_write_token(socket) do
      attrs = %{
        "description" => string_param(params["description"], current.description || ""),
        "description_format" =>
          string_param(params["description_format"], to_string(current.description_format))
      }

      case update_description(socket, attrs) do
        {:ok, socket} ->
          {%{ok: true, group: description_payload(socket.assigns)}, socket}

        {:error, :not_permitted} ->
          {error("forbidden", forbidden), socket}

        {:error, _reason} ->
          {error("invalid_description", gettext("Could not update group description.")), socket}
      end
    else
      {:error, reply} -> {reply, socket}
    end
  end

  defp run("get_description", _params, socket) do
    {%{ok: true, group: description_payload(socket.assigns)}, socket}
  end

  defp run("current_profile", _params, socket) do
    %{current_profile: profile, group: group, access: access} = socket.assigns
    {%{ok: true, profile: profile_payload(profile, group, access)}, socket}
  end

  # The app's live room (`AppLive`): who else has it open, and messages that
  # are never stored. Only on the group's page, where the room has a frame.
  defp run(method, _params, socket)
       when method in ~w(join_live leave_live broadcast) and
              socket.assigns.app_host == "sheet" do
    {error("unavailable", nil), socket}
  end

  defp run("join_live", _params, socket) do
    case require_member(socket, gettext("Only the group's members join its apps' live rooms.")) do
      :ok ->
        socket = AppLive.join(socket)
        {%{ok: true, profiles: AppLive.profiles(socket)}, socket}

      {:error, reply} ->
        {reply, socket}
    end
  end

  defp run("leave_live", _params, socket) do
    {%{ok: true}, AppLive.leave(socket)}
  end

  defp run("broadcast", params, socket) do
    with :ok <-
           require_member(socket, gettext("Only the group's members join its apps' live rooms.")),
         {:ok, socket} <- AppLive.broadcast(socket, Map.get(params, "data")) do
      {%{ok: true}, socket}
    else
      {:error, :rate_limited} ->
        {error(
           "rate_limited",
           gettext("Too many messages in a short time. Try again shortly.")
         ), socket}

      {:error, :invalid_value} ->
        {error("invalid_value", gettext("A message is a JSON object of at most 4 KB.")), socket}

      {:error, reply} ->
        {reply, socket}
    end
  end

  # The app's personal memory, for the viewer alone (`AppProfileStore`).
  defp run("list_personal", _params, socket) do
    %{current_profile: profile, group: group, active_alt_description: alt} = socket.assigns
    items = AppProfileStore.list(profile, group, alt)
    {%{ok: true, items: Enum.map(items, &Map.take(&1, [:key, :value, :updated_at]))}, socket}
  end

  defp run("get_personal", params, socket) do
    %{current_profile: profile, group: group, active_alt_description: alt} = socket.assigns

    case AppProfileStore.get(profile, group, alt, params["key"]) do
      {:ok, value} -> {%{ok: true, value: value}, socket}
      {:error, reason} -> {personal_error(reason), socket}
    end
  end

  defp run("set_personal", params, socket) do
    %{current_profile: profile, group: group, active_alt_description: alt} = socket.assigns

    with {:ok, socket} <- take_write_token(socket) do
      case AppProfileStore.put(profile, group, alt, params["key"], params["value"]) do
        {:ok, :ok} -> {%{ok: true}, socket}
        {:error, reason} -> {personal_error(reason), socket}
      end
    else
      {:error, reply} -> {reply, socket}
    end
  end

  defp run("delete_personal", params, socket) do
    %{current_profile: profile, group: group, active_alt_description: alt} = socket.assigns

    with {:ok, socket} <- take_write_token(socket) do
      case AppProfileStore.delete(profile, group, alt, params["key"]) do
        :ok -> {%{ok: true}, socket}
        {:error, reason} -> {personal_error(reason), socket}
      end
    else
      {:error, reply} -> {reply, socket}
    end
  end

  defp run("save_config", params, socket) do
    %{current_profile: profile, group: group, active_alt_description: alt, access: access} =
      socket.assigns

    with {:ok, socket} <- take_write_token(socket) do
      case AppData.save_config(
             profile,
             group,
             alt,
             params["data"],
             non_negative_integer(params["revision"])
           ) do
        {:ok, config} ->
          {%{
             ok: true,
             config: AppData.config_payload(config, access),
             process_warnings: process_warnings(group, alt, access)
           }, socket}

        {:error, {:conflict, current}} ->
          {%{ok: false, error: "conflict", current: AppData.config_payload(current, access)},
           socket}

        {:error, reason} ->
          {data_error(reason), socket}
      end
    else
      {:error, reply} -> {reply, socket}
    end
  end

  defp run("update_value", params, socket) do
    %{current_profile: profile, group: group, active_alt_description: alt} = socket.assigns

    with {:ok, id} <- id_param(params),
         {:ok, socket} <- take_write_token(socket) do
      case AppData.update(
             profile,
             group,
             alt,
             id,
             params["data"],
             non_negative_integer(params["revision"])
           ) do
        {:ok, value, _rule} ->
          {%{ok: true, value: present_value(value, socket)}, socket}

        {:error, {:conflict, current}} ->
          {%{ok: false, error: "conflict", current: present_value(current, socket)}, socket}

        {:error, reason} ->
          {data_error(reason), socket}
      end
    else
      {:error, reply} -> {reply, socket}
    end
  end

  defp run("delete_value", params, socket) do
    %{current_profile: profile, group: group, active_alt_description: alt} = socket.assigns

    with {:ok, id} <- id_param(params),
         {:ok, socket} <- take_write_token(socket) do
      case AppData.delete(profile, group, alt, id) do
        {:ok, value} -> {%{ok: true, id: value.id}, socket}
        {:error, reason} -> {data_error(reason), socket}
      end
    else
      {:error, reply} -> {reply, socket}
    end
  end

  defp run("delete_values", params, socket) do
    %{current_profile: profile, group: group, active_alt_description: alt} = socket.assigns

    with {:ok, socket} <- take_write_token(socket) do
      case AppData.delete_collection(profile, group, alt, params["collection"]) do
        {:ok, count} -> {%{ok: true, count: count}, socket}
        {:error, reason} -> {data_error(reason), socket}
      end
    else
      {:error, reply} -> {reply, socket}
    end
  end

  defp run("grade_value", params, socket) do
    %{current_profile: profile, group: group, active_alt_description: alt} = socket.assigns

    with {:ok, id} <- id_param(params),
         {:ok, socket} <- take_write_token(socket) do
      case AppData.grade(profile, group, alt, id, params["items"]) do
        {:ok, value, _rule} -> {%{ok: true, value: present_value(value, socket)}, socket}
        {:error, reason} -> {data_error(reason), socket}
      end
    else
      {:error, reply} -> {reply, socket}
    end
  end

  # The instances of a collection's process the viewer may see (`Processes`).
  defp run("list_processes", %{"collection" => collection} = params, socket)
       when is_binary(collection) do
    %{current_profile: profile, group: group, active_alt_description: alt, access: access} =
      socket.assigns

    ids = params["ids"]
    ids = if is_list(ids), do: Enum.filter(ids, &is_integer/1) |> Enum.take(100)

    {%{ok: true, processes: Processes.list(profile, group, alt, access, collection, ids: ids)},
     socket}
  end

  # The app only asks: the viewer confirms the decision in Potok's dialog
  # (`AppDecision`), and the frame's hook waits for `ref` before it answers the
  # app. A page loaded before the dialog was hands the app this reply as is.
  defp run("complete_task", params, socket) do
    %{current_profile: profile, group: group, active_alt_description: alt, access: access} =
      socket.assigns

    with {:ok, id} <- id_param(params),
         {:ok, socket} <- take_write_token(socket) do
      # Beside its own process's, a decision of a process drawn in the group
      # that waits for the viewer (`list_waiting`).
      alt = if Processes.waits_for?(profile, group, access, id), do: :any, else: alt

      case AppDecision.ask(
             socket,
             alt,
             {id, params["element"], params["outcome"]},
             params["comment"]
           ) do
        {:ok, ref, socket} ->
          message = gettext("Confirm the decision in the window that opened.")
          {Map.put(error("needs_confirmation", message), :confirm, ref), socket}

        {:error, reason} ->
          {data_error(reason), socket}
      end
    else
      {:error, reply} -> {reply, socket}
    end
  end

  defp run(method, params, socket) when method in ["retry_process", "cancel_process"] do
    %{group: group, active_alt_description: alt, access: access, current_profile: profile} =
      socket.assigns

    act = if method == "retry_process", do: &Processes.retry/5, else: &Processes.cancel/5

    with {:ok, id} <- id_param(params),
         {:ok, socket} <- take_write_token(socket) do
      case act.(group, alt, access, id, profile) do
        {:ok, process} -> {%{ok: true, process: process}, socket}
        {:error, reason} -> {data_error(reason), socket}
      end
    else
      {:error, reply} -> {reply, socket}
    end
  end

  # What waits for the viewer in the group: the forms and decisions of the
  # processes drawn in it, as the Processes tab lists them.
  defp run("list_waiting", _params, socket) do
    %{current_profile: profile, group: group, access: access} = socket.assigns

    with :ok <-
           require_member(socket, gettext("Only the group's members are asked by its processes.")),
         :ok <- heavy_read(socket) do
      tasks = Processes.tasks_for(profile, group, access)
      {%{ok: true, tasks: Enum.map(tasks, &task_payload/1)}, socket}
    else
      {:error, reply} -> {reply, socket}
    end
  end

  # A form that waits for the viewer opens in Potok's own dialog, over the
  # app: an app reads a form and never fills one in.
  defp run("open_process_form", params, socket) do
    with {:ok, id} <- id_param(params),
         :ok <- page_dialogs(socket, :process_form),
         {:ok, socket} <- ProcessForm.open_task(socket, id) do
      {%{ok: true}, socket}
    else
      {:error, reply} when is_map(reply) -> {reply, socket}
      _not_waiting -> {error("not_found", nil), socket}
    end
  end

  # The processes drawn in the group that the viewer may start by hand, with
  # what each asks for.
  defp run("list_startable", _params, socket) do
    %{group: group, access: access} = socket.assigns

    case require_member(socket, gettext("Only the group's members start its processes.")) do
      :ok ->
        processes =
          for process <- DrawnProcesses.list(group),
              process.active and DrawnProcesses.may_start?(process, access),
              do: startable_payload(process)

        {%{ok: true, processes: processes}, socket}

      {:error, reply} ->
        {reply, socket}
    end
  end

  # The Start form of such a process opens in Potok's own dialog, with what
  # the app filled in for the viewer to see and change.
  defp run("open_process_start", params, socket) do
    %{group: group, access: access} = socket.assigns
    prefill = if is_map(params["prefill"]), do: params["prefill"], else: %{}

    with {:ok, id} <- id_param(params),
         :ok <- page_dialogs(socket, :processes_start),
         %{} = process <- DrawnProcesses.get(group, id),
         true <- process.active and DrawnProcesses.may_start?(process, access) do
      {%{ok: true}, ProcessesState.open_start(socket, process, prefill)}
    else
      {:error, reply} when is_map(reply) -> {reply, socket}
      _not_startable -> {error("not_found", nil), socket}
    end
  end

  # The roles a form can name, as the group's Roles tab shows them.
  defp run("list_roles", _params, socket) do
    case require_member(
           socket,
           gettext("You must be a group member to access group data values.")
         ) do
      :ok ->
        roles =
          if socket.assigns.access.manifest, do: socket.assigns.access.manifest.roles, else: []

        {%{
           ok: true,
           roles:
             Enum.map(roles, fn role ->
               %{
                 key: role.key,
                 name: RolesTab.role_label(role),
                 builtin: role.key in ["admin", "everyone"]
               }
             end)
         }, socket}

      {:error, reply} ->
        {reply, socket}
    end
  end

  defp run("set_notifications", params, socket) do
    %{current_profile: profile, group: group, active_alt_description: alt} = socket.assigns

    with {:ok, socket} <- take_write_token(socket) do
      case AppData.set_notifications(
             profile,
             group,
             alt,
             params["collection"],
             params["on"] == true
           ) do
        {:ok, on?} -> {%{ok: true, on: on?}, socket}
        {:error, reason} -> {data_error(reason), socket}
      end
    else
      {:error, reply} -> {reply, socket}
    end
  end

  defp run("ensure_file_groups", _params, socket) do
    %{current_profile: profile, group: group, active_alt_description: alt} = socket.assigns

    with {:ok, socket} <- take_write_token(socket) do
      case AppFiles.ensure_groups(profile, group, alt) do
        {:ok, files} -> {%{ok: true, files: files}, socket}
        {:error, reason} -> {data_error(reason), socket}
      end
    else
      {:error, reply} -> {reply, socket}
    end
  end

  # An address the frame can show a file of this app by, for a viewer who may
  # open it.
  defp run("file_url", params, socket) do
    %{current_profile: profile, group: group, active_alt_description: alt} = socket.assigns

    with {:ok, id} <- id_param(params),
         :ok <- limited(:app_file_url, profile.id),
         %ValueAttachment{} = attachment <- AppFiles.get_file(profile, group, alt, id) do
      {%{
         ok: true,
         url: AppFileToken.address(attachment),
         name: attachment.filename,
         type: attachment.content_type,
         size: attachment.byte_size
       }, socket}
    else
      {:error, reply} -> {reply, socket}
      _not_theirs -> {error("not_found", nil), socket}
    end
  end

  # The page's hook asks before it sends a file of the frame's, and the file
  # then arrives through the page's upload (`Show`, `:app_file`).
  defp run("prepare_upload", params, socket) do
    %{current_profile: profile, group: group, active_alt_description: alt} = socket.assigns

    with {:ok, file} <- upload_params(params),
         {:ok, upload_opts} <- place_media_opts(params, socket),
         {:ok, socket} <- take_write_token(socket) do
      prepared =
        cond do
          params["image"] == true ->
            AppFiles.prepare_image(profile, group, alt, file, upload_opts)

          params["media"] == true ->
            AppFiles.prepare_media(profile, group, alt, file, upload_opts)

          params["document"] == true ->
            AppFiles.prepare_document(profile, group, alt, file)

          true ->
            prepare_value_upload(profile, group, alt, params, file)
        end

      case prepared do
        {:ok, upload} ->
          ref = Integer.to_string(System.unique_integer([:positive]))
          {%{ok: true, ref: ref}, assign(socket, :app_upload, Map.put(upload, :ref, ref))}

        {:error, reason} ->
          {data_error(reason), socket}
      end
    else
      {:error, reply} -> {reply, socket}
    end
  end

  # An app reaches below its group only through what `viewer/1` can see: the
  # groups under a direct sub-group (by its id or name), or under a group right
  # below one (by its id), as a site's articles stand in a section of its `.site`.
  defp run("list_subgroups", params, socket) do
    with %Group{} = parent <- subgroups_parent(socket.assigns.group, viewer(socket), params),
         {:ok, reply} <- subgroups_reply(parent, params, socket) do
      {reply, socket}
    else
      {:error, reply} -> {reply, socket}
      _not_found -> {error("not_found", nil), socket}
    end
  end

  # Groups one level under the app's direct sub-groups (or under `under`, or
  # under the sub-groups of `root`) by a part of their name or text, as a
  # site's search box: the cards only.
  defp run("search_subgroups", params, socket) do
    %{group: group, current_profile: profile} = socket.assigns

    with term when is_binary(term) <- NameSearch.term(params["q"]),
         {:ok, parent_ids} <- search_parents(params, socket),
         :ok <- heavy_read(socket),
         {:ok, page} <- subgroup_page(params) do
      {groups, has_more?} =
        Social.search_visible_children(
          parent_ids,
          viewer(socket),
          term,
          Keyword.put(page, :except, Social.app_file_group_ids(group))
        )

      {%{ok: true, groups: subgroup_payloads(groups, profile, true), has_more: has_more?}, socket}
    else
      nil -> {%{ok: true, groups: [], has_more: false}, socket}
      {:error, reply} -> {reply, socket}
    end
  end

  # One group `listSubgroups` can return, or a direct sub-group, wherever it
  # lies: what an app opens from an address (`?at=`) without knowing under
  # which sub-group it stands. `parent_id` tells it.
  defp run("get_subgroup", params, socket) do
    %{group: group, current_profile: profile} = socket.assigns

    with id when is_integer(id) <- non_negative_integer(params["id"]),
         %Group{} = found <- Social.get_visible_descendant_group(group, viewer(socket), id),
         false <- found.id in Social.app_file_group_ids(group) do
      [payload] = subgroup_payloads([found], profile, params["brief"] == true)
      {%{ok: true, group: Map.put(payload, :parent_id, found.parent_id)}, socket}
    else
      _not_found -> {error("not_found", nil), socket}
    end
  end

  # An app sends its viewer no further than its parent and the three levels
  # below it, and only to what that viewer can see; to its own group only for its
  # settings or its templates, as its chat and description are where it runs.
  defp run("open_group", params, socket) do
    %{group: group, current_profile: profile} = socket.assigns
    tab = params["tab"]

    with id when is_integer(id) <- non_negative_integer(params["id"]),
         %Group{} = target <- open_group_target(group, profile, id, tab) do
      {%{ok: true}, navigate(socket, group_tab_path(target, tab))}
    else
      _not_found -> {error("not_found", nil), socket}
    end
  end

  # The root's map at a point the app names, such as a farm or where goods are
  # handed out, with this group's picture on the pin and `label` on its card
  # (`RootMapState`, `?point=`). The group's own place stays as it is; the map
  # cleans the label again, as anyone may type the link.
  defp run("open_map", params, socket) do
    with {:ok, lat} <- coordinate(params["lat"], 90),
         {:ok, lng} <- coordinate(params["lng"], 180) do
      query =
        [point: "#{Float.round(lat, 6)},#{Float.round(lng, 6)}", group: socket.assigns.group.id] ++
          map_label(params["label"])

      {%{ok: true}, navigate(socket, ~p"/groups/#{Social.root_group_id()}/map?#{query}")}
    else
      _invalid -> {error("invalid_place", nil), socket}
    end
  end

  # An event the app keeps in its group's calendar under a key of its own, in
  # its viewer's name and with the viewer's rights (`Events.AppEvents`). A new
  # one reads its times in the viewer's zone, which the page sent.
  defp run("save_event", params, socket) do
    %{group: group, current_profile: profile} = socket.assigns

    with {:ok, key} <- event_key(params["key"]),
         :ok <- require_member(socket, calendar_members_only()),
         :ok <- event_turn(profile),
         {:ok, socket} <- take_write_token(socket) do
      # `event_id`, never `id`: the frame's reply carries the call's own `id`.
      case AppEvents.save(profile, group, key, params["event"], app_time_zone(socket)) do
        {:ok, event, created?} -> {%{ok: true, event_id: event.id, created: created?}, socket}
        {:error, reason} -> {event_error(reason), socket}
      end
    else
      {:error, reply} -> {reply, socket}
    end
  end

  defp run("cancel_event", params, socket) do
    %{group: group, current_profile: profile} = socket.assigns

    with {:ok, key} <- event_key(params["key"]),
         :ok <- require_member(socket, calendar_members_only()),
         :ok <- event_turn(profile),
         {:ok, socket} <- take_write_token(socket) do
      case AppEvents.cancel(profile, group, key) do
        {:ok, _event} -> {%{ok: true}, socket}
        {:error, reason} -> {event_error(reason), socket}
      end
    else
      {:error, reply} -> {reply, socket}
    end
  end

  # The viewer's own reminders for an event the app keeps, or with `minutes`
  # nil the organizer's again.
  defp run("set_event_reminders", params, socket) do
    %{group: group, current_profile: profile} = socket.assigns

    with {:ok, key} <- event_key(params["key"]),
         :ok <- require_member(socket, calendar_members_only()),
         {:ok, socket} <- take_write_token(socket) do
      case AppEvents.set_reminders(profile, group, key, params["minutes"]) do
        :ok -> {%{ok: true}, socket}
        {:error, reason} -> {event_error(reason), socket}
      end
    else
      {:error, reply} -> {reply, socket}
    end
  end

  defp run("toggle_group_reaction", params, socket) do
    %{group: group, current_profile: profile} = socket.assigns

    with id when is_integer(id) <- non_negative_integer(params["id"]),
         %Group{} = target <- Social.get_visible_descendant_group(group, viewer(socket), id),
         {:ok, socket} <- take_write_token(socket) do
      case Social.toggle_group_reaction(profile, target, params["emoji"]) do
        {:ok, reactions} ->
          {%{ok: true, reactions: Enum.map(reactions, &reaction_payload/1)}, socket}

        {:error, :not_permitted} ->
          {error("forbidden", gettext("Your roles in this group do not allow that.")), socket}

        {:error, _invalid} ->
          {error("invalid_emoji", nil), socket}
      end
    else
      {:error, reply} -> {reply, socket}
      _not_found -> {error("not_found", nil), socket}
    end
  end

  # The frame can share nothing itself: the sandbox keeps it from Web Share, the
  # clipboard and the mobile app, so the page does it (`shareLink` in longpress.js).
  defp run("share_group", params, socket) do
    %{group: group, current_profile: profile} = socket.assigns

    in_app? = params["in_app"] == true

    with id when is_integer(id) <- non_negative_integer(params["id"]),
         %Group{} = target <- share_target(group, profile, id, in_app?) do
      {%{ok: true},
       AppHost.push(socket, "app_share_link", %{url: shared_url(socket, target, in_app?)})}
    else
      _not_found -> {error("not_found", nil), socket}
    end
  end

  # What the rules show this viewer of the polls of this group, and no more.
  defp run("list_polls", params, socket) do
    %{group: group, access: access, current_profile: profile, current_scope: scope} =
      socket.assigns

    poll_scope = if access.member?, do: {:groups, [group.id]}, else: {:public_of, group.id}

    page =
      Polls.overview(profile, scope && scope.account, poll_scope,
        status: poll_status(params["status"]),
        before_id: non_negative_integer(params["before_id"])
      )

    {%{ok: true, polls: Enum.map(page.rows, &poll_payload(&1.view)), has_more: page.more?},
     socket}
  end

  defp run("get_poll", params, socket) do
    %{current_profile: profile, current_scope: scope} = socket.assigns

    with id when is_integer(id) <- non_negative_integer(params["id"]),
         %Poll{} = poll <- Polls.get_poll(id),
         true <- poll.group_id == socket.assigns.group.id,
         %{scope: :full} = view <- Polls.view_of(poll, profile, scope && scope.account) do
      {%{ok: true, poll: poll_payload(view)}, socket}
    else
      _not_found -> {error("not_found", nil), socket}
    end
  end

  defp run("open_poll", params, socket) do
    with id when is_integer(id) <- non_negative_integer(params["id"]),
         {:ok, socket} <- PollsState.open_dialog(socket, id) do
      {%{ok: true}, socket}
    else
      _not_found -> {error("not_found", nil), socket}
    end
  end

  defp run("open_poll_form", _params, socket) do
    case PollForm.open_new(socket) do
      %{assigns: %{poll_form: nil}} = socket -> {error("forbidden", nil), socket}
      socket -> {%{ok: true}, socket}
    end
  end

  defp run("get_group", _params, socket) do
    {%{ok: true, group: group_payload(socket.assigns, viewer(socket))}, socket}
  end

  # What a map needs before its first pin: where tiles come from, where it
  # opens, how every pin looks and what the viewer may do on it.
  defp run("map_config", _params, socket) do
    %{access: access, group: group} = socket.assigns

    {%{
       ok: true,
       tiles: %{
         url: MapTiles.url_template(PotokIdeWeb.Endpoint.url() <> "/tiles"),
         attribution: MapTiles.attribution(),
         max_zoom: MapTiles.max_zoom()
       },
       default_bounds: MapTiles.default_bounds(),
       pins: PinIcons.catalogue(),
       place_kinds:
         Enum.map(GroupPresets.keys_for(group), &%{key: &1, title: PinIcons.kind_label(&1)}),
       can_create_places: places_maker?(access),
       can_describe_places: places_maker?(access),
       can_upload_place_media:
         manages_children?(access) or (places_maker?(access) and map_app?(socket)),
       can_edit_view: manages_children?(access),
       focus: Map.get(socket.assigns, :map_place_focus)
     }, socket}
  end

  # With a view (`bbox`, `zoom`): a map of up to `max_places/0` gets them all,
  # as without one, and says so (`mode: "all"`); a bigger one gets what its
  # view shows, gathered into cells on the server (`mode: "view"`).
  defp run("list_places", %{"bbox" => _bbox} = params, socket) do
    with {:ok, view} <- places_view(params) do
      if Social.placed_children_more_than?(socket.assigns.group, viewer(socket), max_places()),
        do: places_in_view(view, socket),
        else: all_places(socket, %{mode: "all"})
    else
      {:error, reply} -> {reply, socket}
    end
  end

  defp run("list_places", _params, socket), do: all_places(socket, %{})

  # A cluster of a big map that cannot spread any further.
  defp run("list_places_at", params, socket) do
    with [[south, west], [north, east]] <- params["bounds"],
         [_, _, _, _] <- map_numbers([south, west, north, east]),
         {:ok, filters} <- places_filters(params, socket.assigns.group),
         :ok <- map_view_turn(socket),
         bounds = [[south, west], [north, east]],
         {:ok, {places, more?}} <-
           Social.list_map_spot(viewer(socket), filters, bounds, @max_spot) do
      areas = GroupAreas.among(places)

      {%{ok: true, places: Enum.map(places, &map_place_payload(&1, areas)), has_more: more?},
       socket}
    else
      {:error, :timeout} -> {map_timeout(), socket}
      {:error, %{ok: false} = reply} -> {reply, socket}
      _invalid -> {error("invalid_place", nil), socket}
    end
  end

  # The borders of areas and the lines of routes right under the group,
  # simplified for a zoom.
  defp run("place_shapes", params, socket) do
    group = socket.assigns.group

    with ids when is_list(ids) <- params["ids"],
         zoom when is_integer(zoom) and zoom in 0..24 <- params["zoom"],
         :ok <- heavy_read(socket) do
      ids = ids |> Enum.filter(&is_integer/1) |> Enum.uniq() |> Enum.take(@max_shapes)

      shapes =
        for shape <- GroupAreas.shapes(viewer(socket), ids, zoom, parent_id: group.id) do
          %{id: shape.id, v: shape.version, geojson: Jason.Fragment.new(shape.geojson)}
        end

      {%{ok: true, level: GroupAreas.level(zoom), shapes: shapes}, socket}
    else
      {:error, reply} -> {reply, socket}
      _invalid -> {error("invalid_place", nil), socket}
    end
  end

  defp run("create_place", params, socket) do
    %{group: group, current_profile: profile, access: access} = socket.assigns

    with :ok <- require_places_maker(access),
         {:ok, preset, choices, place} <- place_params(params, group),
         :ok <- place_turn(profile),
         {:ok, socket} <- take_write_token(socket) do
      case Social.create_group_from_preset(profile, group, preset, choices, place) do
        {:ok, %{group: created}} ->
          {%{ok: true, place: place_payload(created)}, remember_made(socket, closed_ids(created))}

        {:error, %Ecto.Changeset{}} ->
          {error("invalid_place", gettext("Could not save the group.")), socket}

        {:error, _not_allowed} ->
          {error("forbidden", gettext("Your roles in this group do not allow that.")), socket}
      end
    else
      {:error, reply} -> {reply, socket}
    end
  end

  # A sheet opens no sheet of its own: one over the other would lose the way back.
  defp run("show_group", _params, %{assigns: %{in_group_sheet: true}} = socket) do
    {error("unavailable", nil), socket}
  end

  defp run("show_group", params, %{assigns: %{current_profile: nil}} = socket) do
    with id when is_integer(id) <- non_negative_integer(params["id"]),
         %Group{} = child <- Social.get_visible_child_group(socket.assigns.group, nil, id) do
      {%{ok: true}, GuestSheet.open(socket, child)}
    else
      _not_found -> {error("not_found", nil), socket}
    end
  end

  defp run("show_group", params, socket) do
    %{group: group, current_profile: profile} = socket.assigns

    with id when is_integer(id) <- non_negative_integer(params["id"]),
         %Group{} = child <- Social.get_visible_child_group(group, profile, id) do
      {%{ok: true}, GroupSheet.open(socket, child)}
    else
      _not_found -> {error("not_found", nil), socket}
    end
  end

  defp run("list_children", params, socket) do
    with :ok <- require_child_manager(socket),
         {:ok, parent} <- children_parent(params, socket),
         {:ok, reply} <- subgroups_reply(parent, params, socket) do
      {Map.update!(reply, :groups, &(&1 |> with_publications() |> with_role_keys())), socket}
    else
      {:error, reply} -> {reply, socket}
    end
  end

  defp run("get_child", params, socket) do
    with :ok <- require_child_manager(socket),
         {:ok, child} <- fetch_child(params, socket) do
      {%{ok: true, group: child_payload(child, socket.assigns.current_profile)}, socket}
    else
      {:error, reply} -> {reply, socket}
    end
  end

  defp run("create_child", params, socket) do
    %{group: group, current_profile: profile} = socket.assigns

    with :ok <- require_child_manager(socket),
         {:ok, parent} <- children_parent(params, socket),
         {:ok, place} <- child_place(params),
         {:ok, schedule} <- publication(params),
         {:ok, socket} <- take_write_token(socket) do
      profile
      |> insert_child(parent, new_child_attrs(params, place, group), params["editors_only"])
      |> schedule_publication(profile, schedule)
      |> child_reply(socket)
    else
      {:error, reply} -> {reply, socket}
    end
  end

  # Many sub-groups at once, all or none, for one write: what an app brings in
  # from a list. A child whose `key` is there already is not made again.
  defp run("create_children", params, socket) do
    %{group: group, current_profile: profile} = socket.assigns

    with :ok <- require_child_manager(socket),
         :ok <- on_existing(params["on_existing"]),
         {:ok, children} <- new_children(params["children"], group),
         :ok <- children_turn(profile),
         {:ok, socket} <- take_write_token(socket) do
      case Social.create_children(profile, group, children) do
        {:ok, rows} ->
          groups = Enum.map(rows, &%{id: &1.id, key: &1.key, created: &1.created?})

          made =
            for {row, child} <- Enum.zip(rows, children),
                row.created? and child["is_public"] != true,
                do: row.id

          {%{ok: true, groups: groups}, remember_made(socket, made)}

        {:error, {:invalid, index, _changeset}} ->
          {invalid_child(index), socket}

        {:error, :conflict} ->
          {error(
             "conflict",
             gettext("Some of these groups were saved in between. Send them again.")
           ), socket}

        {:error, _not_allowed} ->
          {error("forbidden", gettext("Your roles in this group do not allow that.")), socket}
      end
    else
      {:error, reply} -> {reply, socket}
    end
  end

  defp run("update_child", params, socket) do
    %{group: group, current_profile: profile} = socket.assigns

    with :ok <- require_child_manager(socket),
         {:ok, child} <- fetch_editable_child(params, socket),
         :ok <- unchanged_since(child, params["updated_at"], profile),
         {:ok, place} <- child_place(params),
         {:ok, schedule} <- publication(params),
         {:ok, socket} <- take_write_token(socket) do
      attrs =
        params
        |> child_attrs()
        |> Map.merge(place)
        |> Map.merge(access_flags(group))

      Social.update_group(profile, child, attrs)
      |> schedule_publication(profile, schedule)
      |> child_reply(socket)
    else
      {:error, reply} -> {reply, socket}
    end
  end

  # What a group below goes to guests and outsiders with follows the app's
  # group, also when that changed after the group was made: one write for all
  # the groups the app keeps that its editor may change. With `root`, the
  # direct sub-group the app keeps them in (a site's `.site`), that group and
  # the groups below it instead.
  defp run("apply_access_to_children", params, socket) do
    %{group: group, current_profile: profile} = socket.assigns

    with :ok <- require_child_manager(socket),
         {:ok, base, opts} <- access_base(params, socket),
         {:ok, socket} <- take_write_token(socket) do
      %{updated: updated, skipped: skipped} =
        Social.align_children_access(
          profile,
          base,
          access_flags(group),
          Keyword.put(opts, :viewer, viewer(socket))
        )

      {%{ok: true, updated: updated, skipped: skipped}, socket}
    else
      {:error, reply} -> {reply, socket}
    end
  end

  defp run("withdraw_child", params, socket) do
    profile = socket.assigns.current_profile

    with :ok <- require_child_manager(socket),
         {:ok, child} <- fetch_editable_child(params, socket),
         {:ok, socket} <- take_write_token(socket) do
      Social.withdraw_group(profile, child)
      |> schedule_publication(profile, :cancel)
      |> child_reply(socket)
    else
      {:error, reply} -> {reply, socket}
    end
  end

  # A group the app keeps under one of its sub-groups goes under another
  # with the same parent (`to`): a site's article to another section.
  defp run("move_child", params, socket) do
    profile = socket.assigns.current_profile

    with :ok <- require_child_manager(socket),
         {:ok, child} <- fetch_editable_child(params, socket),
         {:ok, target} <- children_parent(%{"under" => params["to"]}, socket),
         {:ok, socket} <- take_write_token(socket) do
      profile
      |> Social.move_to_sibling(child, target)
      |> child_reply(socket)
    else
      {:error, reply} -> {reply, socket}
    end
  end

  # What a feed will show, by the same road as `description_html` in a sub-group.
  defp run("preview_description", params, socket) do
    with :ok <- require_child_manager(socket),
         {:ok, format} <- description_format(params["description_format"]),
         {:ok, socket} <- take_write_token(socket) do
      html =
        %Group{description: string_param(params["description"], ""), description_format: format}
        |> Components.description_html()
        |> sign_child_pictures(socket.assigns.group)

      {%{ok: true, html: html}, socket}
    else
      {:error, reply} -> {reply, socket}
    end
  end

  # The templates a description here may be written with besides the
  # built-in ones: the group's own, then those of each group above it, each
  # with its thumbnail drawn through the sanitizer.
  defp run("list_templates", _params, socket) do
    case require_template_user(socket) do
      :ok ->
        entries = GroupTemplates.catalog(socket.assigns.group, viewer(socket))
        {%{ok: true, templates: Enum.map(entries, &template_json/1)}, socket}

      {:error, reply} ->
        {reply, socket}
    end
  end

  # A description from one of those templates: the text to save (its marker
  # and HTML), what its post is called, the HTML as it will be shown, and the
  # labels of required fields still empty.
  defp run("render_template", params, socket) do
    group = socket.assigns.group

    with :ok <- require_template_user(socket),
         {:ok, template} <- reachable_template(group, params["id"]),
         {:ok, fields} <- template_fields(template, params["fields"]),
         {:ok, socket} <- take_write_token(socket) do
      description = Post.encode(Custom.id(template), fields, [Custom.form_template(template)])

      html =
        %Group{description: description, description_format: :html}
        |> Components.description_html()
        |> sign_child_pictures(group)

      {%{
         ok: true,
         description: description,
         name: Custom.name(template, fields),
         html: html,
         missing: Custom.missing_fields(template, fields),
         rev: template.rev
       }, socket}
    else
      {:error, reply} -> {reply, socket}
    end
  end

  defp run(_method, _params, socket) do
    {error("unknown_method", nil), socket}
  end

  defp template_json(%{template: %GroupTemplate{} = template} = entry) do
    %{
      id: Custom.id(template),
      name: template.name,
      purpose: template.purpose,
      rev: template.rev,
      fields: Enum.map(template.fields, &template_field_json/1),
      own: entry.own?,
      owner: if(entry.own?, do: nil, else: entry.owner),
      thumbnail: Custom.thumbnail(template)
    }
  end

  defp template_field_json(field) do
    base = Map.take(field, ~w(key label kind required hint options))

    if field["kind"] == "pictures",
      do: Map.put(base, "captions", GroupTemplate.captions_key(field["key"])),
      else: base
  end

  defp reachable_template(group, id) do
    with id when is_integer(id) <- Custom.template_id(id),
         %GroupTemplate{} = template <- GroupTemplates.get_for(group, id) do
      {:ok, template}
    else
      _none -> {:error, error("not_found", gettext("This group has no such template."))}
    end
  end

  # Only the template's own fields, as text or lists of text.
  defp template_fields(template, fields) when is_map(fields) or is_nil(fields) do
    fields =
      for {key, value} <- Map.take(fields || %{}, Custom.field_keys(template)),
          value = template_value(value),
          value != nil,
          into: %{},
          do: {key, value}

    {:ok, fields}
  end

  defp template_fields(_template, _fields),
    do: {:error, error("invalid_params", gettext("The fields must be an object."))}

  defp template_value(value) when is_binary(value), do: String.slice(value, 0, 20_000)

  defp template_value(values) when is_list(values) do
    for value <- Enum.take(values, Custom.max_items()), is_binary(value) do
      String.slice(value, 0, 2_000)
    end
  end

  defp template_value(_value), do: nil

  # A story being edited shows its own picture, which its description holds
  # without a signature (`Avatars.sign_group_pictures/2`): those of the
  # group's sub-groups are signed, as whoever manages them sees them.
  defp sign_child_pictures(nil, _group), do: nil

  defp sign_child_pictures(html, %Group{} = group) do
    ids =
      ~r"/avatar/group/(\d{1,18})"
      |> Regex.scan(html, capture: :all_but_first)
      |> Enum.map(fn [id] -> String.to_integer(id) end)
      |> Enum.uniq()
      |> Enum.take(100)

    Avatars.sign_group_pictures(html, Social.child_group_ids(group, ids))
  end

  defp prepare_value_upload(profile, group, alt, params, file) do
    collection = params["collection"]
    slot = params["slot"]

    if ValueRules.app_collection?(collection) and is_binary(slot),
      do: AppFiles.prepare(profile, group, alt, collection, slot, file),
      else: {:error, :invalid_files}
  end

  defp upload_params(%{"name" => name, "size" => size, "type" => type})
       when is_binary(name) and is_integer(size) and size > 0 and is_binary(type) do
    {:ok,
     %{
       name: ValueAttachment.clean_filename(name),
       size: size,
       type: ValueAttachment.clean_content_type(type)
     }}
  end

  defp upload_params(_params), do: {:error, error("invalid_files", nil)}

  # A member who may add a place on one of Potok's maps sends its pictures and
  # videos too, as the description needs them before the place exists. The
  # limit keeps a loop from filling the app's files.
  defp place_media_opts(params, socket) do
    %{access: access, current_profile: profile} = socket.assigns
    media? = params["image"] == true or params["media"] == true

    if ((media? and profile) && not ValueRules.manage?(access)) and places_maker?(access) and
         map_app?(socket) do
      with :ok <- limited(:app_place_media, profile.id), do: {:ok, [for: :place]}
    else
      {:ok, []}
    end
  end

  defp signed_in(%{assigns: %{current_profile: nil}}),
    do: {:error, error("forbidden", gettext("Your roles in this group do not allow that."))}

  defp signed_in(%{assigns: %{current_profile: profile}}), do: {:ok, profile}

  defp id_param(params) do
    case non_negative_integer(params["id"]) do
      nil -> {:error, error("not_found", nil)}
      id -> {:ok, id}
    end
  end

  defp string_list(list) when is_list(list) do
    if Enum.all?(list, &is_binary/1), do: list
  end

  defp string_list(_list), do: nil

  # A filter of values by what their data contains: none when absent or empty.
  # Anything else that is not a small object is refused, so a broken filter
  # never reads as "everything".
  defp match_option(nil), do: {:ok, nil}
  defp match_option(match) when is_map(match) and map_size(match) == 0, do: {:ok, nil}

  defp match_option(match) when is_map(match) do
    if byte_size(Jason.encode!(match)) <= @max_match_bytes,
      do: {:ok, match},
      else: {:error, error("invalid_match", nil)}
  end

  defp match_option(_match), do: {:error, error("invalid_match", nil)}

  # Which values outside collections a list or a sum reads.
  defp value_filters(params, socket) do
    with {:ok, match} <- match_option(params["match"]) do
      {:ok,
       [
         scope: list_scope(params["scope"], socket.assigns),
         match: match,
         search_field: optional_string(params["search_field"]),
         search_value: optional_string(params["search_value"])
       ]}
    end
  end

  # A value of a collection as the viewer may see it, by the rules of now.
  defp present_value(value, socket) do
    %{group: group, active_alt_description: alt, access: access, current_profile: profile} =
      socket.assigns

    config = AppData.get_config(group, alt)

    value
    |> Show.value_payload()
    |> ValueRules.present(
      AppData.rule(config, value.collection),
      profile && profile.id,
      access,
      AppData.key(config, value.collection)
    )
  end

  # Whether the groups that keep the app's files stand, for its editors to fix.
  defp files_status(config, group, access) do
    if ValueRules.manage?(access) do
      files = AppFiles.groups(config)

      Map.new(["public", "private"], fn target ->
        status =
          case AppFiles.file_group(files, group, target) do
            {:ok, _group} -> "ok"
            {:error, :files_exposed} -> "exposed"
            {:error, _missing} -> "missing"
          end

        {target, status}
      end)
    end
  end

  defp summary_payload(summary) do
    %{
      total: summary.total,
      keys:
        Map.new(summary.keys, fn {key, entry} ->
          {key,
           %{
             answered: entry.answered,
             rows:
               Enum.map(entry.rows, fn {row, row_entry} ->
                 %{
                   row: row,
                   answered: row_entry.answered,
                   other: row_entry.other,
                   buckets:
                     Enum.map(row_entry.buckets, fn {value, n} -> %{value: value, count: n} end)
                 }
               end)
           }}
        end),
      score: summary.score
    }
  end

  # What the editors should know about the app's processes: the permissions a
  # process profile lacks and an owner who no longer edits the app.
  defp process_warnings(group, alt, access) do
    if ValueRules.manage?(access), do: AppProcesses.warnings(group, alt), else: %{}
  end

  @doc "The reply of a refused decision (`AppDecision`), as of any refused write."
  def refusal(reason), do: data_error(reason)

  # What went wrong with a value or the config, as an app can tell its viewer.
  defp data_error(reason) do
    case reason do
      :busy ->
        error("busy", gettext("Another decision is open already."))

      # Where the graph of a collection's process cannot hold, as the editor
      # wrote it: `path` runs from the rule, such as `process.graph.nodes.3`.
      {:invalid_process, collection, path, reason} ->
        %{
          ok: false,
          error: "invalid_process",
          collection: collection,
          path: path,
          reason: Atom.to_string(reason)
        }

      reason when reason in [:not_permitted, :role, :blocked] ->
        error("forbidden", gettext("Your roles in this group do not allow that."))

      reason when reason in [:members_only, :not_a_member] ->
        error("not_a_member", gettext("You must be a group member to access group data values."))

      :closed ->
        error("closed", gettext("This no longer takes answers."))

      :already_answered ->
        error("already_answered", gettext("You have already answered."))

      :released ->
        error("released", gettext("The scores are out, so the answer can no longer change."))

      :rate_limited ->
        error("rate_limited", gettext("Too many changes in a short time. Try again shortly."))

      :too_large ->
        error("too_large", gettext("That is too much to save."))

      :invalid_collection ->
        error("invalid_collection", nil)

      reason
      when reason in [
             :invalid_rules,
             :anonymous_uploads,
             :immediate_release_edit,
             :under_required
           ] ->
        %{ok: false, error: "invalid_rules", reason: Atom.to_string(reason)}

      :invalid_files ->
        error("invalid_files", gettext("A file is missing or does not fit."))

      :files_missing ->
        error("files_missing", gettext("The group that keeps the files is gone."))

      :files_exposed ->
        error("files_exposed", gettext("The group for private files is no longer closed."))

      reason
      when reason in [
             :not_found,
             :no_config,
             :not_scored,
             :invalid_summary,
             :invalid_aggregate,
             :invalid_match,
             :not_waiting,
             :invalid_outcome,
             :process_inactive,
             :not_failed,
             :not_running
           ] ->
        error(Atom.to_string(reason), nil)

      :timeout ->
        error("timeout", gettext("This took too long. Try narrowing it down."))

      _other ->
        error("invalid_value", gettext("Could not save the data value."))
    end
  end

  defp share_target(group, profile, id, true),
    do: Social.get_visible_descendant_group(group, profile, id)

  defp share_target(group, profile, id, false), do: reachable_group(group, profile, id)

  # The app itself, open on that group (`linkGroup`). Guests get the card of the
  # group from `PublicPreview`, with the app's mark, where they reach it through
  # the app as well.
  defp shared_url(%{assigns: %{group: group, active_alt_description: alt}}, target, true) do
    query = if alt, do: [d: alt.id, at: target.id], else: [at: target.id]

    url(~p"/groups/#{group.id}/group_home?#{query}")
  end

  defp shared_url(_socket, target, false), do: url(~p"/groups/#{target.id}")

  defp reachable_group(%Group{parent_id: id}, profile, id),
    do: Social.get_visible_group(profile, id)

  defp reachable_group(group, profile, id),
    do: Social.get_visible_descendant_group(group, profile, id)

  defp require_child_manager(socket) do
    if manages_children?(socket.assigns.access) do
      :ok
    else
      {:error, error("forbidden", gettext("Your roles in this group do not allow that."))}
    end
  end

  # Who may read this group's templates and render one: its editors, and also
  # whoever may make a sub-group here, as a map's places are written from them.
  defp require_template_user(socket) do
    access = socket.assigns.access

    if manages_children?(access) or places_maker?(access) do
      :ok
    else
      {:error, error("forbidden", gettext("Your roles in this group do not allow that."))}
    end
  end

  defp manages_children?(access), do: Access.can?(access, :edit_group)

  # Who may make a sub-group by hand on the page (`Social.create_group/3`).
  defp places_maker?(access), do: access.member? and Access.can?(access, :create_subgroups)

  defp require_places_maker(access) do
    if places_maker?(access) do
      :ok
    else
      {:error, error("forbidden", gettext("Your roles in this group do not allow that."))}
    end
  end

  defp place_turn(profile) do
    case RateLimit.hit(:app_create_place, profile.id) do
      :ok ->
        :ok

      {:error, :rate_limited, _retry_after} ->
        {:error,
         error("rate_limited", gettext("Too many changes in a short time. Try again shortly."))}
    end
  end

  defp event_key(key) do
    if AppEvents.valid_key?(key), do: {:ok, key}, else: {:error, error("invalid_key", nil)}
  end

  defp calendar_members_only, do: gettext("Only the group's members use its calendar.")

  # Events an app adds or cancels, per profile on all its pages: a busy day of
  # rounds fits, a loop does not fill the group's calendar.
  defp event_turn(profile) do
    case RateLimit.hit(:app_events, profile.id) do
      :ok ->
        :ok

      {:error, :rate_limited, _retry_after} ->
        {:error,
         error("rate_limited", gettext("Too many changes in a short time. Try again shortly."))}
    end
  end

  # The zone the page's calendar reads times in, as the browser sent it.
  defp app_time_zone(socket) do
    zone = Map.get(socket.assigns, :calendar_time_zone)

    if is_binary(zone) and match?({:ok, _now}, DateTime.now(zone)), do: zone, else: "Etc/UTC"
  end

  defp event_error(:not_found), do: error("not_found", nil)

  defp event_error(:not_permitted),
    do: error("forbidden", gettext("Your roles in this group do not allow that."))

  defp event_error(%Ecto.Changeset{errors: errors}) do
    error("invalid_event", gettext("Could not save the event."))
    |> Map.put(:fields, errors |> Keyword.keys() |> Enum.map(&event_field/1) |> Enum.uniq())
  end

  defp event_error(_invalid), do: error("invalid_event", gettext("Could not save the event."))

  # The names an app gave what the event refused.
  defp event_field(field) when field in [:start_date, :start_time, :starts_at], do: "starts_at"
  defp event_field(field) when field in [:end_date, :end_time, :ends_at], do: "ends_at"
  defp event_field(field) when field in [:latitude, :longitude], do: "point"
  defp event_field(:location), do: "place"
  defp event_field(:reminder_minutes), do: "reminders"
  defp event_field(field), do: Atom.to_string(field)

  # A place is a group from a preset, with what the page's menu lets one pick
  # and its defaults, standing where the map was tapped. A description comes
  # with it when it was written from a template; an app's kind keeps its own.
  defp place_params(params, group) do
    with preset when is_binary(preset) <- params["kind"],
         true <- GroupPresets.allowed?(preset, group),
         name when is_binary(name) <- optional_string(params["name"]),
         {:ok, lat} <- coordinate(params["lat"], 90),
         {:ok, lng} <- coordinate(params["lng"], 180),
         {:ok, pin} <- place_pin(params["pin"]),
         {:ok, description} <- place_description(params, preset) do
      choices =
        preset
        |> GroupPresets.defaults(group)
        |> Map.put("name", name)
        |> put_place_audience(params["is_public"])
        |> Map.merge(description)

      {:ok, preset, choices, %{"latitude" => lat, "longitude" => lng, "pin_icon" => pin}}
    else
      _invalid -> {:error, error("invalid_place", gettext("Could not save the group."))}
    end
  end

  # The description a new place starts with, as it was written from one of the
  # group's templates. App kinds have their own HTML and take none.
  defp place_description(params, preset) do
    case params["description"] do
      nil ->
        {:ok, %{}}

      text when is_binary(text) ->
        if preset in GroupPresets.app_keys() do
          :error
        else
          with {:ok, format} <- description_format(params["description_format"]) do
            {:ok, %{"description" => text, "description_format" => to_string(format)}}
          else
            _invalid -> :error
          end
        end

      _other ->
        :error
    end
  end

  defp put_place_audience(choices, is_public) when is_boolean(is_public),
    do: Map.put(choices, "is_public", is_public)

  defp put_place_audience(choices, _default), do: choices

  defp coordinate(value, bound) when is_number(value) and value >= -bound and value <= bound,
    do: {:ok, value / 1}

  defp coordinate(_value, _bound), do: :error

  defp map_label(label) when is_binary(label) do
    case label |> String.trim() |> String.slice(0, 80) do
      "" -> []
      text -> [label: text]
    end
  end

  defp map_label(_label), do: []

  defp place_pin(nil), do: {:ok, nil}

  defp place_pin(pin) when is_binary(pin),
    do: if(pin in GroupPins.keys(), do: {:ok, pin}, else: :error)

  defp place_pin(_pin), do: :error

  @doc """
  A pin: where it stands, and what it shows (`GroupPins`), which a map draws
  from `map_config`, or the root's map from `PinIcons.catalogue/0`. `pin` is
  nil for the kind's own.
  """
  def place_payload(%Group{} = group) do
    %{
      id: group.id,
      name: group.name,
      lat: group.latitude,
      lng: group.longitude,
      kind: GroupPins.kind(group),
      pin: GroupPins.pin(group),
      picture_url: Avatars.group_avatar_url(group),
      is_public: group.is_public
    }
  end

  # A place of a map app: a pin (`place_payload/1`), whether it is a point, an
  # area or a route (with its box and what its shape is cached by, and a
  # route's length in metres), and the areas of the same map that hold it,
  # smallest first (`GroupAreas.among/1`).
  defp map_place_payload(%Group{} = group, %{boxes: boxes, routes: routes, holders: holders}) do
    payload =
      group
      |> place_payload()
      |> Map.merge(%{shape: "point", areas: Map.get(holders, group.id, [])})

    version = GroupAreas.version(group.updated_at)

    case {Map.fetch(boxes, group.id), Map.fetch(routes, group.id)} do
      {{:ok, bbox}, _route} ->
        Map.merge(payload, %{shape: "area", bbox: bbox, v: version})

      {:error, {:ok, %{bbox: bbox, length: length}}} ->
        Map.merge(payload, %{shape: "route", bbox: bbox, v: version, length: round(length)})

      {:error, :error} ->
        payload
    end
  end

  defp fetch_child(params, socket) do
    with {:ok, parent} <- children_parent(params, socket),
         id when is_integer(id) <- non_negative_integer(params["id"]),
         %Group{} = child <- Social.get_visible_child_group(parent, viewer(socket), id) do
      {:ok, child}
    else
      {:error, reply} -> {:error, reply}
      _not_found -> {:error, error("not_found", nil)}
    end
  end

  # Where the calls that keep groups below act: the app's own group, or with
  # `under` a group one or two levels below it, as a site writes its sections
  # into its `.site` and its articles into a section there. `under` is the
  # group's id, or the name of a direct sub-group (`".site"`), the oldest that
  # `viewer/1` sees. Never a sub-group that is an app or keeps the app's files,
  # nor one under such a group: those belong to code and to Potok.
  defp children_parent(%{"under" => under}, socket) when not is_nil(under) do
    case section_group(socket.assigns.group, viewer(socket), under, :one_or_two) do
      %Group{} = section -> {:ok, section}
      nil -> {:error, error("not_found", nil)}
    end
  end

  defp children_parent(_params, socket), do: {:ok, socket.assigns.group}

  # A group an app keeps groups in: by name, a direct sub-group; by id, a
  # direct sub-group or (`:one_or_two`) a group under one
  # (`Social.get_visible_section_group/3`). Neither an app nor one of the
  # app's file groups.
  defp section_group(group, viewer, name, _depth) when is_binary(name) do
    with %Group{uses_api: false} = found <-
           Social.get_visible_child_group_by_name(group, viewer, name),
         false <- found.id in Social.app_file_group_ids(group) do
      found
    else
      _not_found -> nil
    end
  end

  defp section_group(group, viewer, id, :one_or_two) when is_integer(id) and id >= 0,
    do: Social.get_visible_section_group(group, viewer, id)

  defp section_group(group, viewer, id, :one) when is_integer(id) and id >= 0 do
    with %Group{uses_api: false} = found <- Social.get_visible_child_group(group, viewer, id),
         false <- found.id in Social.app_file_group_ids(group) do
      found
    else
      _not_found -> nil
    end
  end

  defp section_group(_group, _viewer, _other, _depth), do: nil

  # The group `apply_access_to_children` aligns below: the app's own, or with
  # `root` the direct sub-group it keeps its groups in, which it aligns too.
  defp access_base(%{"root" => root}, socket) when not is_nil(root) do
    case section_group(socket.assigns.group, viewer(socket), root, :one) do
      %Group{} = base -> {:ok, base, with_self: true}
      nil -> {:error, error("not_found", nil)}
    end
  end

  defp access_base(_params, socket), do: {:ok, socket.assigns.group, []}

  # The group `listSubgroups` reads under: a direct sub-group by its id, which
  # stays when it is renamed, or by its name, or a group right under one by
  # its id.
  defp subgroups_parent(group, viewer, params) do
    case {non_negative_integer(params["id"]), params["name"]} do
      {id, _name} when is_integer(id) ->
        Social.get_visible_child_group(group, viewer, id) ||
          Social.get_visible_grandchild_group(group, viewer, id)

      {nil, name} when is_binary(name) ->
        Social.get_visible_child_group_by_name(group, viewer, name)

      _neither ->
        nil
    end
  end

  # When a draft opens by itself (`ScheduledPublications`): `publish_at` (ISO
  # 8601 with a zone) and whom to (`publish_public`, `publish_inherits`, both
  # by default); `publish_at: null` takes the time away. Checked before
  # anything is saved.
  defp publication(%{"publish_at" => nil}), do: {:ok, :cancel}

  defp publication(%{"publish_at" => at} = params) when is_binary(at) do
    now = DateTime.utc_now(:second)

    audience = %{
      is_public: params["publish_public"] != false,
      inherits_members: params["publish_inherits"] != false
    }

    with {:ok, moment, _offset} <- DateTime.from_iso8601(at),
         :gt <- DateTime.compare(moment, now),
         true <- DateTime.diff(moment, now, :day) <= ScheduledPublications.max_days_ahead(),
         true <- audience.is_public or audience.inherits_members do
      {:ok, {:at, moment, audience}}
    else
      _invalid -> {:error, invalid_publication()}
    end
  end

  defp publication(%{"publish_at" => _other}), do: {:error, invalid_publication()}
  defp publication(_params), do: {:ok, :keep}

  defp invalid_publication,
    do: error("invalid_date", gettext("Pick a time ahead, within a year."))

  # After the save: a group that is no draft any more has nothing to wait
  # for, whatever was asked.
  defp schedule_publication({:ok, %Group{} = child} = saved, profile, schedule) do
    case schedule do
      {:at, moment, audience} ->
        if Group.draft?(child),
          do:
            {:ok, _scheduled} = ScheduledPublications.schedule(profile, child, moment, audience),
          else: ScheduledPublications.cancel(child)

      :cancel ->
        ScheduledPublications.cancel(child)

      :keep ->
        unless Group.draft?(child), do: ScheduledPublications.cancel(child)
    end

    saved
  end

  defp schedule_publication(error, _profile, _schedule), do: error

  # The time an editor's draft opens at, and why it did not when it failed.
  defp with_publications(payloads) do
    waiting = payloads |> Enum.map(& &1.id) |> ScheduledPublications.for_groups()
    Enum.map(payloads, &Map.merge(&1, publication_payload(waiting[&1.id])))
  end

  # The roles each group inherits by, for its editors: a group that inherits
  # only some roles is a draft its editors share (`Group.draft?/1`), which a
  # list must tell from one open to all members.
  defp with_role_keys(payloads) do
    keys = payloads |> Enum.map(& &1.id) |> Social.inherit_role_keys()
    Enum.map(payloads, &Map.put(&1, :inherit_role_keys, Map.get(keys, &1.id, [])))
  end

  defp publication_payload(nil), do: %{publish_at: nil, publish_failure: nil}

  defp publication_payload(scheduled) do
    %{
      publish_at: scheduled.publish_at,
      publish_failure: scheduled.failure && Atom.to_string(scheduled.failure)
    }
  end

  # Where `search_subgroups` looks: one group the app keeps groups in
  # (`under`, as in `children_parent/2`), the sub-groups of the direct
  # sub-group `root` (a site's sections in its `.site`), or all the app's
  # direct sub-groups but apps and its file groups.
  defp search_parents(%{"under" => under} = params, socket) when not is_nil(under) do
    with {:ok, section} <- children_parent(params, socket), do: {:ok, [section.id]}
  end

  defp search_parents(%{"root" => root}, socket) when not is_nil(root) do
    case section_group(socket.assigns.group, viewer(socket), root, :one) do
      %Group{} = base -> {:ok, Social.visible_section_ids(base, viewer(socket))}
      nil -> {:error, error("not_found", nil)}
    end
  end

  defp search_parents(_params, socket),
    do: {:ok, Social.visible_section_ids(socket.assigns.group, viewer(socket))}

  defp insert_child(profile, parent, attrs, true),
    do: Social.create_editors_only_group(profile, parent, attrs)

  defp insert_child(profile, parent, attrs, _plain),
    do: Social.create_group(profile, parent, attrs)

  # A save that started from an older read, while someone else saved, would
  # write over their work: the app sends the `updated_at` it read.
  defp unchanged_since(_child, nil, _profile), do: :ok

  defp unchanged_since(%Group{updated_at: updated_at} = child, since, profile)
       when is_binary(since) do
    case DateTime.from_iso8601(since) do
      {:ok, ^updated_at, _offset} ->
        :ok

      {:ok, _other, _offset} ->
        {:error,
         %{
           ok: false,
           error: "conflict",
           message: gettext("Someone else saved this in the meantime."),
           group: child_payload(child, profile)
         }}

      {:error, _reason} ->
        {:error, error("invalid_date", nil)}
    end
  end

  defp unchanged_since(_child, _since, _profile), do: {:error, error("invalid_date", nil)}

  # A group that is an app keeps its code away from other apps.
  defp fetch_editable_child(params, socket) do
    with {:ok, child} <- fetch_child(params, socket) do
      if editable_child?(child, socket.assigns.current_profile) do
        {:ok, child}
      else
        {:error, error("forbidden", gettext("Your roles in this group do not allow that."))}
      end
    end
  end

  defp editable_child?(%Group{uses_api: true}, _profile), do: false
  defp editable_child?(child, profile), do: Access.can?(profile, child, :edit_group)

  defp child_attrs(params) do
    attrs = Map.take(params, @child_fields)

    case params["picture"] do
      picture when is_binary(picture) -> Map.put(attrs, "group_picture_url", picture)
      _none -> attrs
    end
  end

  # A story keeps the comments of its feed, and goes to guests when the feed's
  # stories do: apps need not know of open chats or of guests.
  defp new_child_attrs(params, place, group) do
    params
    |> child_attrs()
    |> Map.merge(place)
    |> Map.merge(access_flags(group))
  end

  defp access_flags(%Group{} = group) do
    %{
      "has_public_chat" => group.has_public_chat,
      "description_for_guests" => group.description_for_guests
    }
  end

  defp child_place(params) do
    case place_attrs(params) do
      {:ok, place} -> {:ok, place}
      :error -> {:error, error("invalid_group", gettext("Could not save the group."))}
    end
  end

  # Where a sub-group stands on a map: `lat` and `lng` both or neither, both
  # null for no place, and its `pin` (`GroupPins`), null for its kind's.
  # Raw `latitude` or `pin_icon` keys are not taken.
  defp place_attrs(params) do
    with {:ok, place} <- child_coordinates(params),
         {:ok, pin} <- child_pin(params) do
      {:ok, Map.merge(place, pin)}
    end
  end

  defp child_coordinates(params) do
    case {Map.has_key?(params, "lat") or Map.has_key?(params, "lng"), params["lat"],
          params["lng"]} do
      {false, _lat, _lng} ->
        {:ok, %{}}

      {true, nil, nil} ->
        {:ok, %{"latitude" => nil, "longitude" => nil}}

      {true, lat, lng} ->
        with {:ok, lat} <- coordinate(lat, 90),
             {:ok, lng} <- coordinate(lng, 180) do
          {:ok, %{"latitude" => lat, "longitude" => lng}}
        end
    end
  end

  defp child_pin(%{"pin" => pin}) do
    with {:ok, pin} <- place_pin(pin), do: {:ok, %{"pin_icon" => pin}}
  end

  defp child_pin(_params), do: {:ok, %{}}

  defp on_existing(nil), do: :ok
  defp on_existing("skip"), do: :ok

  defp on_existing(_other),
    do: {:error, error("invalid_group", gettext("Could not save the group."))}

  # The children as `Social.create_children/3` takes them, each checked as
  # `create_child` checks one; the first that fails answers with its index.
  defp new_children(children, group)
       when is_list(children) and children != [] and
              length(children) <= @max_children_per_call do
    children
    |> Enum.with_index()
    |> Enum.reduce_while({[], MapSet.new()}, fn {child, index}, {made, keys} ->
      case new_child(child, group, keys) do
        {:ok, attrs, keys} -> {:cont, {[attrs | made], keys}}
        :error -> {:halt, {:error, invalid_child(index)}}
      end
    end)
    |> case do
      {:error, reply} -> {:error, reply}
      {made, _keys} -> {:ok, Enum.reverse(made)}
    end
  end

  defp new_children(children, _group) when is_list(children) do
    {:error,
     error(
       "too_large",
       gettext("From 1 to %{count} groups at a time.", count: @max_children_per_call)
     )}
  end

  defp new_children(_children, _group),
    do: {:error, error("invalid_group", gettext("Could not save the group."))}

  # No picture in a batch: up to a million characters each, a hundred times.
  defp new_child(%{"name" => name} = child, group, keys)
       when is_binary(name) and not is_map_key(child, "picture") do
    with {:ok, place} <- place_attrs(child),
         {:ok, key} <- child_key(child["key"], keys) do
      attrs =
        child
        |> new_child_attrs(place, group)
        |> then(&if(key, do: Map.put(&1, "external_key", key), else: &1))

      {:ok, attrs, if(key, do: MapSet.put(keys, key), else: keys)}
    end
  end

  defp new_child(_child, _group, _keys), do: :error

  defp child_key(nil, _keys), do: {:ok, nil}

  defp child_key(key, keys) when is_binary(key) do
    length = String.length(key)

    if length in 1..@max_key_length and not String.match?(key, ~r/[\x00-\x1f\x7f]/) and
         not MapSet.member?(keys, key),
       do: {:ok, key},
       else: :error
  end

  defp child_key(_key, _keys), do: :error

  defp invalid_child(index) do
    %{
      ok: false,
      error: "invalid_group",
      message: gettext("Could not save the group."),
      index: index
    }
  end

  defp children_turn(profile) do
    case RateLimit.hit(:app_create_children, profile.id) do
      :ok ->
        :ok

      {:error, :rate_limited, _retry_after} ->
        {:error,
         error("rate_limited", gettext("Too many changes in a short time. Try again shortly."))}
    end
  end

  defp max_places, do: Application.get_env(:potok_ide, :app_max_places, @max_places)

  # Every place of a map that holds few enough, as a map got them before views.
  defp all_places(socket, extra) do
    with :ok <- heavy_read(socket) do
      {places, truncated?} =
        Social.list_visible_placed_children(socket.assigns.group, viewer(socket), max_places())

      areas = GroupAreas.among(places)

      {%{ok: true, places: Enum.map(places, &map_place_payload(&1, areas)), truncated: truncated?}
       |> Map.merge(extra), socket}
    else
      {:error, reply} -> {reply, socket}
    end
  end

  # A big map's view: the box `[west, south, east, north]`, as the root's map
  # sends it, the zoom, the filters, and what else the map asks for.
  defp places_view(params) do
    with [_, _, _, _] = bbox <- map_numbers(params["bbox"]),
         zoom when is_integer(zoom) and zoom in 0..24 <- params["zoom"],
         {:ok, filters} <- places_filters(params, nil) do
      {:ok,
       %{
         bbox: bbox,
         zoom: zoom,
         filters: filters,
         extent?: params["extent"] == true,
         counts?: params["counts"] == true
       }}
    else
      {:error, reply} -> {:error, reply}
      _invalid -> {:error, error("invalid_place", nil)}
    end
  end

  # `search` on the name and `pins` (keys of `GroupPins` and "kind"), over the
  # direct sub-groups of `group`.
  defp places_filters(params, group) do
    with search when is_nil(search) or is_binary(search) <- params["search"],
         pins when is_nil(pins) or is_list(pins) <- params["pins"] do
      {:ok,
       %{
         parent_id: group && group.id,
         search: search && String.slice(search, 0, 100),
         pins: pins && Enum.filter(pins, &is_binary/1)
       }}
    else
      _invalid -> {:error, error("invalid_place", nil)}
    end
  end

  defp places_in_view(view, socket) do
    group = socket.assigns.group
    viewer = viewer(socket)
    filters = %{view.filters | parent_id: group.id}

    with :ok <- map_view_turn(socket),
         {:ok, %{view: cells, extent: extent}} <- load_child_map(viewer, filters, view),
         {:ok, pins} <- child_pin_counts(group, viewer, view.counts?) do
      areas = GroupAreas.among(cells.places)

      reply =
        %{
          ok: true,
          mode: "view",
          places: Enum.map(cells.places, &map_place_payload(&1, areas)),
          clusters: cells.clusters,
          total: cells.total,
          truncated: cells.truncated
        }
        |> then(&if(extent, do: Map.put(&1, :extent, extent), else: &1))
        |> then(&if(pins, do: Map.put(&1, :pins, pins), else: &1))

      {reply, socket}
    else
      {:error, :timeout} -> {map_timeout(), socket}
      {:error, reply} -> {reply, socket}
    end
  end

  defp load_child_map(viewer, filters, %{extent?: true} = view) do
    Social.load_map(viewer, filters, %{bbox: view.bbox, zoom: view.zoom})
  end

  defp load_child_map(viewer, filters, view) do
    with {:ok, cells} <- Social.list_map_cells(viewer, filters, view.bbox, view.zoom) do
      {:ok, %{view: cells, extent: nil}}
    end
  end

  defp child_pin_counts(_group, _viewer, false), do: {:ok, nil}

  defp child_pin_counts(group, viewer, true) do
    with {:ok, counts} <- Social.count_child_places_by_pin(group, viewer) do
      {:ok, Enum.map(counts, fn {pin, count} -> %{pin: pin, count: count} end)}
    end
  end

  defp map_view_turn(socket), do: limited(:app_map_view, rate_key(socket))

  defp map_timeout,
    do: error("timeout", gettext("The map took too long. Zoom in and try again."))

  defp map_numbers(list) when is_list(list) do
    if Enum.all?(list, &(is_number(&1) and abs(&1) <= 100_000)), do: list
  end

  defp map_numbers(_other), do: nil

  defp child_reply({:ok, %Group{} = child}, socket) do
    {%{ok: true, group: child_payload(child, socket.assigns.current_profile)},
     remember_made(socket, closed_ids(child))}
  end

  defp child_reply({:error, %Ecto.Changeset{}}, socket) do
    {error("invalid_group", gettext("Could not save the group.")), socket}
  end

  defp child_reply({:error, _not_allowed}, socket) do
    {error("forbidden", gettext("Your roles in this group do not allow that.")), socket}
  end

  defp description_format(nil), do: {:ok, :markdown}
  defp description_format("markdown"), do: {:ok, :markdown}
  defp description_format("html"), do: {:ok, :html}

  defp description_format(_format) do
    {:error, error("invalid_description", gettext("Could not update group description."))}
  end

  defp update_description(%{assigns: %{active_alt_description: nil}} = socket, attrs) do
    case Social.update_group_description(
           socket.assigns.current_profile,
           socket.assigns.group,
           attrs
         ) do
      {:ok, group} -> {:ok, assign(socket, :group, group)}
      error -> error
    end
  end

  defp update_description(%{assigns: %{active_alt_description: alt}} = socket, attrs) do
    case Social.update_alt_description(
           socket.assigns.current_profile,
           socket.assigns.group,
           alt,
           attrs
         ) do
      {:ok, alt} -> {:ok, assign(socket, :active_alt_description, alt)}
      error -> error
    end
  end

  # "group": the values of every app the viewer can open in the group.
  defp list_scope("group", assigns),
    do: {:group, Enum.map(assigns.visible_alt_descriptions, & &1.id)}

  defp list_scope(_scope, %{active_alt_description: alt}), do: {:app, alt && alt.id}

  defp description_source(%{active_alt_description: nil, group: group}), do: group
  defp description_source(%{active_alt_description: alt}), do: alt

  # Whether the app on screen is one of Potok's builds of the map: only it
  # takes pictures and videos for the places a member adds.
  defp map_app?(socket) do
    html = Map.get(description_source(socket.assigns), :description) || ""
    AppBuilds.shipped?(html) and AppBuilds.identify(html) == "potok-mapa"
  end

  # Potok's dialogs of a process stand on the group's page only, not in a
  # sheet over another page.
  defp page_dialogs(socket, key) do
    if Map.has_key?(socket.assigns, key),
      do: :ok,
      else: {:error, error("not_here", gettext("Open the group's page to do that."))}
  end

  # A task as an app reads it: what it is, of which process, until when, and
  # what a person picks (a decision) or fills in (a form).
  defp task_payload(task) do
    %{
      id: task.id,
      process: %{id: task.process.id, name: task.process.name},
      element: task.element,
      label: task.label,
      kind: if(task.form?, do: "form", else: "decision"),
      title: task[:title],
      text: task[:text],
      deadline_at: task.deadline_at,
      outcomes: if(task.form?, do: [], else: task.outcomes),
      attributes: if(task.form?, do: task.attributes, else: []),
      started_by_viewer: task.by_viewer?
    }
  end

  defp startable_payload(process) do
    attributes =
      case process do
        %{entry_entity_id: id, graph: %{"types" => types}} when is_integer(id) ->
          PotokIde.Processes.Types.attributes(types, id) || []

        _plain ->
          nil
      end

    %{
      id: process.id,
      name: process.name,
      takes: if(attributes, do: "entity", else: "text"),
      attributes: attributes || []
    }
  end

  defp require_member(socket, message) do
    if socket.assigns.is_member, do: :ok, else: {:error, error("not_a_member", message)}
  end

  defp take_write_token(socket) do
    now = System.monotonic_time(:millisecond)
    %{tokens: tokens, refilled_at: refilled_at} = socket.assigns.app_api_bucket
    refill = (now - refilled_at) * @write_burst / @write_window_ms
    tokens = min(@write_burst, tokens + refill)

    # The page's own tokens first, then what all the viewer's pages may write.
    with true <- tokens >= 1,
         :ok <- RateLimit.hit(:app_write, rate_key(socket)) do
      {:ok, assign(socket, :app_api_bucket, %{tokens: tokens - 1, refilled_at: now})}
    else
      _used_up ->
        {:error,
         error("rate_limited", gettext("Too many changes in a short time. Try again shortly."))}
    end
  end

  # Counts and sums scan every value the app keeps and hold the page while they
  # run, so a viewer gets only so many a minute, on all their pages together.
  defp heavy_read(socket), do: limited(:app_heavy_read, rate_key(socket))

  defp limited(name, id) do
    case RateLimit.hit(name, id) do
      :ok ->
        :ok

      {:error, :rate_limited, _retry_after} ->
        {:error,
         error("rate_limited", gettext("Too many requests in a short time. Try again shortly."))}
    end
  end

  # A viewer on all its pages, or a guest's page.
  defp rate_key(%{assigns: %{current_profile: nil}}), do: {:page, self()}
  defp rate_key(%{assigns: %{current_profile: profile}}), do: profile.id

  # A guest's page is no live view of the router, so it loads the next one.
  defp navigate(%{assigns: %{current_profile: nil}} = socket, path),
    do: redirect(socket, to: path)

  defp navigate(socket, path), do: push_navigate(socket, to: path)

  defp personal_error(reason)
       when reason in [:invalid_key, :invalid_value, :too_big, :too_many_keys],
       do: error(Atom.to_string(reason), nil)

  defp personal_error(_reason), do: error("invalid_params", nil)

  defp error(code, nil), do: %{ok: false, error: code}
  defp error(code, message), do: %{ok: false, error: code, message: message}

  # `id` is the group's; `description_id` is nil for the default description.
  defp description_payload(%{group: group, active_alt_description: alt} = assigns) do
    source = description_source(assigns)

    %{
      id: group.id,
      description_id: alt && alt.id,
      name: if(alt, do: alt.name, else: group.description_name),
      description: source.description || "",
      description_format: to_string(source.description_format)
    }
  end

  # A group that is an app runs on its description tab.
  defp open_group_target(%Group{id: id} = group, _profile, id, tab)
       when tab in ["settings", "templates"],
       do: group

  defp open_group_target(%Group{id: id}, _profile, id, _tab), do: nil
  defp open_group_target(group, profile, id, _tab), do: reachable_group(group, profile, id)

  defp group_tab_path(group, "description"), do: ~p"/groups/#{group.id}/group_home"
  defp group_tab_path(group, "settings"), do: ~p"/groups/#{group.id}/edit_group"

  defp group_tab_path(group, "templates"),
    do: ~p"/groups/#{group.id}/edit_group?section=templates"

  defp group_tab_path(group, _chat), do: ~p"/groups/#{group.id}/values"

  # What an app needs to know about the place it stands in. `parent` is nil
  # where `viewer` cannot see that group.
  defp group_payload(%{group: group, access: access, current_profile: profile}, viewer) do
    %{
      id: group.id,
      name: group.name,
      is_public: group.is_public,
      inherits_members: group.inherits_members,
      inherit_role_keys: group.inherit_role_keys,
      parent: parent_payload(group, viewer),
      can_manage_children: manages_children?(access),
      can_create_children: manages_children?(access) and Access.can?(access, :create_subgroups),
      # Then any member can put a group here by hand, past the app.
      everyone_creates_subgroups: Access.everyone_can?(access, :create_subgroups),
      can_start_polls: Rules.can_create?(access, group),
      signed_in: not is_nil(profile),
      # What the groups it makes get (`applyAccessToChildren`): its description
      # goes to guests, and outsiders write in its chat.
      for_guests: group.description_for_guests,
      public_chat: group.has_public_chat
    }
  end

  defp parent_payload(%Group{parent_id: nil}, _viewer), do: nil

  defp parent_payload(%Group{parent_id: parent_id}, viewer) do
    case Social.get_visible_group(viewer, parent_id) do
      %Group{} = parent ->
        %{
          id: parent.id,
          name: parent.name,
          is_public: parent.is_public,
          uses_api: parent.uses_api
        }

      nil ->
        nil
    end
  end

  # `description_html` is sanitized, so an app can put it in its page. The raw
  # description would run there with the viewer's rights. An app in a sub-group
  # has no text to show, only what it says about itself. A guest reads the text
  # of a group open to guests only, and learns nothing of who made it.
  # A brief one carries the text of the group's card instead (`summary`), as a
  # list of a site's articles needs no more and a whole page of them would be
  # heavy; the same rule for guests.
  defp subgroup_payload(%Group{} = group, stats) do
    readable? = stats.profile != nil or Group.guest_description?(group)

    %{
      id: group.id,
      name: group.name,
      description_html:
        if(readable? and not stats.brief?, do: Components.description_html(group)),
      summary: if(readable? and stats.brief?, do: PublicPreview.summary(group)),
      app_description: if(group.uses_api, do: PublicPreview.own_description(group)),
      uses_api: group.uses_api,
      picture_url: Avatars.group_avatar_url(group),
      # Whether that is a picture of its own, not its initials: what a card shows.
      has_picture: MapSet.member?(stats.pictures, group.id),
      is_public: group.is_public,
      inherits_members: group.inherits_members,
      creator_id: if(stats.profile, do: group.creator_id),
      inserted_at: group.inserted_at,
      published_at: group.published_at,
      last_value_at: group.last_value_at,
      comment_count: Map.get(stats.comments, group.id, 0),
      reactions: stats.reactions |> Map.get(group.id, []) |> Enum.map(&reaction_payload/1),
      can_react:
        Access.can_react_to_group?(stats.profile, Map.fetch!(stats.access, group.id), group)
    }
  end

  # What is read per group goes in one query for the page. The names of who
  # reacted stay on the group's page: an app needs only how many.
  defp subgroup_payloads(groups, profile, brief? \\ false) do
    ids = Enum.map(groups, & &1.id)

    stats = %{
      brief?: brief?,
      pictures: Social.group_ids_with_pictures(ids),
      profile: profile,
      comments: Social.group_comment_counts(ids),
      reactions: Social.group_reaction_summaries(ids, profile),
      access: Access.for_profile_in_groups(profile, groups)
    }

    Enum.map(groups, &subgroup_payload(&1, stats))
  end

  defp reaction_payload(reaction) do
    %{emoji: reaction.emoji, count: reaction.count, mine: reaction.mine?}
  end

  # The source goes only to who may change it, and never for a group that is an
  # app. `member_count` tells a closed group that still holds people from one
  # that holds only its author.
  defp child_payload(%Group{} = child, profile) do
    can_edit? = editable_child?(child, profile)

    [child]
    |> subgroup_payloads(profile)
    |> with_publications()
    |> hd()
    |> Map.merge(%{
      description: if(can_edit?, do: child.description || ""),
      description_format: to_string(child.description_format),
      can_edit: can_edit?,
      inherit_role_keys: child.inherit_role_keys,
      # Read again: a group just made or changed comes back from its write.
      member_count: Social.count_group_members(child),
      updated_at: child.updated_at,
      key: child.external_key,
      parent_id: child.parent_id,
      for_guests: child.description_for_guests,
      public_chat: child.has_public_chat,
      lat: child.latitude,
      lng: child.longitude,
      pin: GroupPins.pin(child)
    })
  end

  defp profile_payload(nil, _group, _access), do: nil

  # `roles` are the role names (handles) the profile holds in the group. The
  # details and the description are those the group's members see
  # (`ProfileDetails.for_app/3`).
  defp profile_payload(profile, group, %Access{} = access) do
    roles = if access.manifest, do: access.manifest.roles, else: []

    %{details: details, description?: description?} =
      ProfileDetails.for_app(profile, group, access)

    %{
      id: profile.id,
      username: profile.username,
      profile_picture_url: Avatars.profile_avatar_url(profile),
      description: if(description?, do: profile.description),
      description_format: profile.description_format,
      details: details,
      sharing: profile.sharing,
      inserted_at: profile.inserted_at,
      updated_at: profile.updated_at,
      admin: access.admin?,
      roles: for(role <- roles, role.key in access.role_keys, do: role.name)
    }
  end

  defp clamp_limit(nil), do: nil
  defp clamp_limit(limit), do: min(limit, @max_list_limit)

  # `around_id` starts from a group that can lie any number of pages down. The
  # groups an app keeps its files in are no posts or places of it.
  defp subgroups_reply(parent, params, socket) do
    with {:ok, page} <- subgroup_page(params) do
      page = Keyword.put(page, :except, Social.app_file_group_ids(parent))
      viewer = viewer(socket)

      {groups, has_more?, has_newer?} =
        case non_negative_integer(params["around_id"]) do
          nil ->
            {groups, has_more?} =
              Social.list_visible_child_groups_newest_first(parent, viewer, page)

            {groups, has_more?, false}

          id ->
            Social.list_visible_child_groups_around(parent, viewer, id, page)
        end

      {:ok,
       %{
         ok: true,
         groups:
           subgroup_payloads(groups, socket.assigns.current_profile, params["brief"] == true),
         has_more: has_more?,
         has_newer: has_newer?
       }}
    end
  end

  # A period comes as moments, not days: only the app knows its viewer's zone.
  defp subgroup_page(params) do
    with {:ok, from} <- moment(params["from"]),
         {:ok, to} <- moment(params["to"]) do
      {:ok,
       [
         limit: subgroup_limit(params["limit"]),
         before_id: non_negative_integer(params["before_id"]),
         from: from,
         to: to
       ]}
    end
  end

  defp moment(nil), do: {:ok, nil}

  defp moment(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, moment, _offset} -> {:ok, moment}
      {:error, _reason} -> {:error, error("invalid_date", nil)}
    end
  end

  defp moment(_value), do: {:error, error("invalid_date", nil)}

  defp subgroup_limit(limit) do
    min(non_negative_integer(limit) || @default_subgroup_limit, @max_subgroup_limit)
  end

  defp non_negative_integer(value) when is_integer(value) and value >= 0, do: value

  defp non_negative_integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} when integer >= 0 -> integer
      _ -> nil
    end
  end

  defp non_negative_integer(_value), do: nil

  defp optional_string(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp optional_string(_value), do: nil

  defp string_param(value, _default) when is_binary(value), do: value
  defp string_param(_value, default), do: default
end
