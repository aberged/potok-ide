defmodule PotokIdeWeb.DomainCopy do
  @moduledoc """
  The words of the domain map at `/domain`, in the `domain_map` Gettext domain,
  and the data the page hands to `assets/js/domain_map.js`.

  Texts mark code as `` `name` `` and a link to an entity as
  `<Value>a value</Value>`; `parts/1` splits them. `mix potok.sr_cyrl` leaves
  both in Latin.

  Columns are described in words and never named: `map/1` leaves their names
  out of what reaches the browser. Code in the texts is for what visitors see
  as it is, like the roles `admin` and `everyone`. A new column needs a line in
  `own_field/2` or `common_field/1`; a test fails until it has one.
  """

  use Gettext, backend: PotokIdeWeb.Gettext

  alias PotokIde.DomainMap
  alias PotokIde.Social.GroupRole

  @markup ~r/`[^`]+`|<([A-Z]\w+)>.+?<\/\1>/

  @doc "The page's data for the current locale, ready for `Jason.encode!/1`."
  def map(%{entities: entities, edges: edges}) do
    %{
      counts: counts(edges, entities),
      domains: Enum.map(DomainMap.domains(), &%{id: &1, name: domain_name(&1)}),
      entities: Map.new(entities, &{&1.id, entity(&1, edges)}),
      edges: Enum.map(edges, &public_edge/1),
      labels: labels()
    }
  end

  def counts(edges, entities) do
    keys = Enum.filter(edges, &(&1.kind == :key))

    %{
      entities: length(entities),
      domains: length(DomainMap.domains()),
      keys: length(keys),
      soft: length(edges) - length(keys),
      hub_keys: Enum.count(keys, &(&1.to in ["Profile", "Group"]))
    }
  end

  defp entity(entity, edges) do
    deletion = DomainMap.deletion(entity.id, edges)

    %{
      id: entity.id,
      domain: entity.domain,
      table: entity.table,
      file: entity.file,
      name: entity_name(entity.id),
      description: entity_description(entity.id, edges),
      fields: Enum.map(entity.fields, &public_field(entity.id, &1)),
      virtual: Enum.map(entity.virtual, &public_field(entity.id, &1)),
      unique: Enum.map(entity.unique, &public_index(entity.id, &1)),
      checks: for(%{name: name} <- entity.checks, text = check_text(name), do: %{text: text}),
      deletion: %{
        blocked_by: Enum.map(deletion.blocked_by, &public_edge/1),
        cascades: deletion.cascades,
        clears: Enum.map(deletion.clears, &public_edge/1)
      }
    }
  end

  defp public_field(entity, field) do
    %{field | name: label(entity, to_string(field.name))}
  end

  defp public_edge(%{kind: :soft} = edge) do
    %{edge | columns: labels_of(edge), target: label(edge.to, edge.target)}
  end

  defp public_edge(%{kind: :key} = edge), do: %{edge | columns: labels_of(edge)}

  defp labels_of(edge), do: Enum.map(edge.columns, &label(edge.from, &1))

  defp public_index(entity, %{columns: columns, where: where}) do
    %{
      columns: Enum.map_join(columns, " + ", &index_column(entity, &1)),
      condition: condition(entity, where)
    }
  end

  defp index_column(entity, "lower(" <> column) do
    field = label(entity, String.trim_trailing(column, ")"))
    dgettext("domain_map", "%{field}, in any letter case", field: field)
  end

  defp index_column(entity, column), do: label(entity, column)

  defp condition(_entity, nil), do: nil

  defp condition(entity, where) do
    case String.split(where) do
      [column, "IS", "NULL"] ->
        dgettext("domain_map", "while this is empty: %{field}", field: label(entity, column))

      [column, "IS", "NOT", "NULL"] ->
        dgettext("domain_map", "when this is set: %{field}", field: label(entity, column))

      [column] ->
        dgettext("domain_map", "when this holds: %{field}", field: label(entity, column))

      ["NOT", column] ->
        dgettext("domain_map", "unless this holds: %{field}", field: label(entity, column))

      [column, "=", value] ->
        dgettext("domain_map", "where %{field} is %{value}",
          field: label(entity, column),
          value: value
        )

      _other ->
        nil
    end
  end

  defp label(entity, column) do
    field_name(entity, column) || dgettext("domain_map", "other field")
  end

  @doc "What a column or virtual field of an entity is, in words; nil when nobody wrote it down."
  def field_name(entity, column), do: own_field(entity, column) || common_field(column)

  defp own_field("Account", "email"), do: dgettext("domain_map", "email address")
  defp own_field("Account", "hashed_password"), do: dgettext("domain_map", "password hash")
  defp own_field("Account", "password"), do: dgettext("domain_map", "password as typed")
  defp own_field("Account", "confirmed_at"), do: dgettext("domain_map", "email confirmed at")
  defp own_field("Account", "authenticated_at"), do: dgettext("domain_map", "last log-in")

  defp own_field("Account", "invited_by_id"),
    do: dgettext("domain_map", "profile that invited it")

  defp own_field("Account", "current_profile_id"), do: dgettext("domain_map", "current profile")
  defp own_field("Account", "default_profile_id"), do: dgettext("domain_map", "default profile")
  defp own_field("Account", "suspended_at"), do: dgettext("domain_map", "suspended at")
  defp own_field("Account", "suspended_until"), do: dgettext("domain_map", "suspended until")

  defp own_field("AccountToken", "token"), do: dgettext("domain_map", "token")
  defp own_field("AccountToken", "context"), do: dgettext("domain_map", "purpose")
  defp own_field("AccountToken", "sent_to"), do: dgettext("domain_map", "sent to")
  defp own_field("AccountToken", "authenticated_at"), do: dgettext("domain_map", "logged in at")

  defp own_field("PushSubscription", "subscription_type") do
    dgettext("domain_map", "delivery type")
  end

  defp own_field("PushSubscription", "device_token"), do: dgettext("domain_map", "device token")

  defp own_field("PushSubscription", "device_platform") do
    dgettext("domain_map", "device platform")
  end

  defp own_field("PushSubscription", "endpoint"), do: dgettext("domain_map", "delivery address")
  defp own_field("PushSubscription", "p256dh"), do: dgettext("domain_map", "encryption key")
  defp own_field("PushSubscription", "auth"), do: dgettext("domain_map", "authentication secret")
  defp own_field("PushSubscription", "expires_at"), do: dgettext("domain_map", "expires at")
  defp own_field("PushSubscription", "user_agent"), do: dgettext("domain_map", "browser")

  defp own_field("PushSubscription", "last_success_at"),
    do: dgettext("domain_map", "last success")

  defp own_field("PushSubscription", "last_failure_at"),
    do: dgettext("domain_map", "last failure")

  defp own_field("PushSubscription", "failure_reason"),
    do: dgettext("domain_map", "failure reason")

  defp own_field("PushSubscription", "locale"), do: dgettext("domain_map", "device language")

  defp own_field("GmailRefreshToken", "provider"), do: dgettext("domain_map", "provider")

  defp own_field("GmailRefreshToken", "refresh_token"),
    do: dgettext("domain_map", "refresh token")

  defp own_field("Profile", "username"), do: dgettext("domain_map", "username")
  defp own_field("Profile", "profile_picture_url"), do: dgettext("domain_map", "profile picture")
  defp own_field("Profile", "sharing"), do: dgettext("domain_map", "sharing")
  defp own_field("Profile", "notice_push"), do: dgettext("domain_map", "push of notices")
  defp own_field("Profile", "kind"), do: dgettext("domain_map", "person, process or deleted")

  defp own_field("Profile", "discovery"), do: dgettext("domain_map", "who may find it")

  defp own_field("Profile", "description_audience"),
    do: dgettext("domain_map", "who reads the description")

  defp own_field("Profile", "description_group_ids"),
    do: dgettext("domain_map", "groups reading description")

  defp own_field("ProfileField", "key"), do: dgettext("domain_map", "which detail")
  defp own_field("ProfileField", "value"), do: dgettext("domain_map", "what it says")
  defp own_field("ProfileField", "audience"), do: dgettext("domain_map", "who sees it")
  defp own_field("ProfileField", "group_ids"), do: dgettext("domain_map", "groups that see it")

  defp own_field("Group", "group_picture_url"), do: dgettext("domain_map", "group picture")

  defp own_field("Group", "description_name") do
    dgettext("domain_map", "name of the default description")
  end

  defp own_field("Group", "home_page"), do: dgettext("domain_map", "home page")
  defp own_field("Group", "has_public_chat"), do: dgettext("domain_map", "public chat")

  defp own_field("Group", "description_for_guests"),
    do: dgettext("domain_map", "description open to guests")

  defp own_field("Group", "is_direct"), do: dgettext("domain_map", "direct conversation")
  defp own_field("Group", "is_root"), do: dgettext("domain_map", "root")
  defp own_field("Group", "is_root_public"), do: dgettext("domain_map", "public from the root")
  defp own_field("Group", "inherits_members"), do: dgettext("domain_map", "inherits members")

  defp own_field("Group", "inherit_role_keys"),
    do: dgettext("domain_map", "roles it inherits by")

  defp own_field("Group", "join_mode"), do: dgettext("domain_map", "how admission is decided")
  defp own_field("Group", "join_poll"), do: dgettext("domain_map", "rules of a vote on admission")

  defp own_field("Group", "elects_admins"),
    do: dgettext("domain_map", "admins come by election")

  defp own_field("Group", "last_value_at"), do: dgettext("domain_map", "newest value at")
  defp own_field("Group", "published_at"), do: dgettext("domain_map", "published at")
  defp own_field("Group", "preset"), do: dgettext("domain_map", "ready setup")
  defp own_field("Group", "latitude"), do: dgettext("domain_map", "latitude on a map")
  defp own_field("Group", "longitude"), do: dgettext("domain_map", "longitude on a map")
  defp own_field("Group", "pin_icon"), do: dgettext("domain_map", "pin on a map")
  defp own_field("Group", "external_key"), do: dgettext("domain_map", "an app's own key")
  defp own_field("Group", "area"), do: dgettext("domain_map", "area on a map, as its border")
  defp own_field("Group", "route"), do: dgettext("domain_map", "route on a map, as its line")

  defp own_field("Group", "name_folded"),
    do: dgettext("domain_map", "name as a search reads it, in Latin and without diacritics")

  defp own_field("Group", "text_folded"),
    do: dgettext("domain_map", "description as a search reads it, without its markup")

  defp own_field("Group", "area_size"), do: dgettext("domain_map", "size of the area")
  defp own_field("Group", "area_west"), do: dgettext("domain_map", "western edge of the area")
  defp own_field("Group", "area_south"), do: dgettext("domain_map", "southern edge of the area")
  defp own_field("Group", "area_east"), do: dgettext("domain_map", "eastern edge of the area")
  defp own_field("Group", "area_north"), do: dgettext("domain_map", "northern edge of the area")
  defp own_field("Group", "area_span"), do: dgettext("domain_map", "width of the area on a map")

  defp own_field("Group", "route_length"),
    do: dgettext("domain_map", "length of the route, in metres")

  defp own_field("Group", "route_west"), do: dgettext("domain_map", "western edge of the route")
  defp own_field("Group", "route_south"), do: dgettext("domain_map", "southern edge of the route")
  defp own_field("Group", "route_east"), do: dgettext("domain_map", "eastern edge of the route")
  defp own_field("Group", "route_north"), do: dgettext("domain_map", "northern edge of the route")
  defp own_field("Group", "route_span"), do: dgettext("domain_map", "width of the route on a map")
  defp own_field("Group", "parent_id"), do: dgettext("domain_map", "parent group")
  defp own_field("Group", "parent_value_id"), do: dgettext("domain_map", "value of the thread")

  defp own_field("Group", "home_alt_description_id"),
    do: dgettext("domain_map", "home description")

  defp own_field("Group", "member_count"), do: dgettext("domain_map", "member count")

  defp own_field("Group", "listed_member_count"),
    do: dgettext("domain_map", "member count in a list of sub-groups")

  defp own_field("Group", "sub_group_count"), do: dgettext("domain_map", "sub-group count")
  defp own_field("Group", "viewer_is_member"), do: dgettext("domain_map", "viewer is a member")
  defp own_field("Group", "last_value"), do: dgettext("domain_map", "newest value, for a member")
  defp own_field("Group", "shortcut_id"), do: dgettext("domain_map", "shortcut it is listed by")

  defp own_field("GroupAccountInvitation", "email"),
    do: dgettext("domain_map", "address the inviter typed")

  defp own_field("GroupAccountInvitation", "account_id") do
    dgettext("domain_map", "invited account")
  end

  defp own_field("GroupAltDescription", "visible_role_keys") do
    dgettext("domain_map", "roles that see it")
  end

  defp own_field("GroupAltDescription", "for_guests"),
    do: dgettext("domain_map", "guests read it too")

  defp own_field("GroupJoinRequestApproval", "approved_at"),
    do: dgettext("domain_map", "approved at")

  defp own_field("GroupJoinRequestApproval", "approver_id"),
    do: dgettext("domain_map", "who approved")

  defp own_field("GroupJoinRequestApproval", "poll_id"),
    do: dgettext("domain_map", "vote that admitted")

  defp own_field("GroupJoinRequest", "note"), do: dgettext("domain_map", "why they ask")
  defp own_field("GroupJoinRequest", "role_keys"), do: dgettext("domain_map", "roles asked for")
  defp own_field("GroupJoinRequest", "poll_id"), do: dgettext("domain_map", "vote on admission")
  defp own_field("GroupRoleRequest", "profile_id"), do: dgettext("domain_map", "member")

  defp own_field("GroupRoleRequest", "role_keys"),
    do: dgettext("domain_map", "roles still waiting")

  defp own_field("GroupRoleRequest", "note"), do: dgettext("domain_map", "why they ask")
  defp own_field("GroupRequestDecision", "profile_id"), do: dgettext("domain_map", "who asked")

  defp own_field("GroupRequestDecision", "role_key"),
    do: dgettext("domain_map", "role, none for admission")

  defp own_field("GroupRequestDecision", "decision"),
    do: dgettext("domain_map", "what was decided")

  defp own_field("GroupRequestDecision", "decider_id"), do: dgettext("domain_map", "who decided")
  defp own_field("GroupRequestDecision", "poll_id"), do: dgettext("domain_map", "vote it went to")
  defp own_field("GroupRequestDecision", "reason"), do: dgettext("domain_map", "reason given")
  defp own_field("GroupAccessChange", "actor_id"), do: dgettext("domain_map", "who did it")

  defp own_field("GroupAccessChange", "subject_id"),
    do: dgettext("domain_map", "whom it was done to")

  defp own_field("GroupAccessChange", "poll_id"),
    do: dgettext("domain_map", "decision that did it")

  defp own_field("GroupAccessChange", "kind"), do: dgettext("domain_map", "what changed")
  defp own_field("GroupAccessChange", "role_key"), do: dgettext("domain_map", "role it was about")

  defp own_field("GroupAccessChange", "data"),
    do: dgettext("domain_map", "what it was, in a few values")

  defp own_field("RunEvent", "run_id"), do: dgettext("domain_map", "run of a process")
  defp own_field("RunEvent", "app_process_id"), do: dgettext("domain_map", "process")
  defp own_field("RunEvent", "kind"), do: dgettext("domain_map", "what it did")
  defp own_field("RunEvent", "element"), do: dgettext("domain_map", "step")
  defp own_field("RunEvent", "label"), do: dgettext("domain_map", "what the step was called")
  defp own_field("RunEvent", "type"), do: dgettext("domain_map", "what kind of step")
  defp own_field("RunEvent", "outcome"), do: dgettext("domain_map", "how it went")
  defp own_field("RunEvent", "actor_id"), do: dgettext("domain_map", "who did it")
  defp own_field("RunEvent", "vars"), do: dgettext("domain_map", "variables it changed")
  defp own_field("RunEvent", "count"), do: dgettext("domain_map", "how many times")
  defp own_field("RunEvent", "at"), do: dgettext("domain_map", "when")
  defp own_field("RunEvent", "last_at"), do: dgettext("domain_map", "last time at")
  defp own_field("GroupChange", "subject_type"), do: dgettext("domain_map", "kind of thing")
  defp own_field("GroupChange", "subject_id"), do: dgettext("domain_map", "what changed")

  defp own_field("GroupChange", "op"),
    do: dgettext("domain_map", "made, changed or deleted")

  defp own_field("GroupChange", "fields"), do: dgettext("domain_map", "what of it changed")
  defp own_field("GroupChange", "before"), do: dgettext("domain_map", "what it was before")
  defp own_field("GroupChange", "actor_id"), do: dgettext("domain_map", "who did it")
  defp own_field("GroupChange", "creator_id"), do: dgettext("domain_map", "whose it is")

  defp own_field("GroupChange", "alt_description_id"),
    do: dgettext("domain_map", "description of the app")

  defp own_field("GroupChange", "collection"), do: dgettext("domain_map", "collection")

  defp own_field("GroupChange", "anonymous"),
    do: dgettext("domain_map", "the author is not shown")

  defp own_field("GroupChange", "keys_before"),
    do: dgettext("domain_map", "roles that saw it before")

  defp own_field("GroupChange", "keys_after"),
    do: dgettext("domain_map", "roles that see it after")

  defp own_field("GroupChange", "cause"), do: dgettext("domain_map", "what it came of")
  defp own_field("GroupChange", "op_id"), do: dgettext("domain_map", "the act it is part of")
  defp own_field("GroupChange", "listed"), do: dgettext("domain_map", "stands for the act")
  defp own_field("GroupChange", "at"), do: dgettext("domain_map", "when")

  defp own_field("GroupChange", "last_at"),
    do: dgettext("domain_map", "last change of the burst at")

  defp own_field("GroupChange", "purged_at"), do: dgettext("domain_map", "emptied at")

  defp own_field("GroupChange", "closing?"),
    do: dgettext("domain_map", "whether a poll ended")

  defp own_field("GroupChange", "moved"),
    do: dgettext("domain_map", "where a moved sub-group went or came from")

  defp own_field("GroupChange", "purged_by_id"), do: dgettext("domain_map", "who emptied it")

  defp own_field("GroupMemberRole", "profile_id"), do: dgettext("domain_map", "member")
  defp own_field("GroupMemberRole", "role_key"), do: dgettext("domain_map", "role")

  defp own_field("GroupMemberRole", "poll_id"),
    do: dgettext("domain_map", "decision that gave it")

  defp own_field("GroupRole", "key"), do: dgettext("domain_map", "role key")
  defp own_field("GroupRole", "allowed"), do: dgettext("domain_map", "allowed permissions")
  defp own_field("GroupRole", "denied"), do: dgettext("domain_map", "denied permissions")
  defp own_field("GroupRole", "manifest_id"), do: dgettext("domain_map", "manifest")
  defp own_field("GroupRole", "request_mode"), do: dgettext("domain_map", "how the role is had")
  defp own_field("GroupRole", "request_poll"), do: dgettext("domain_map", "rules of a vote on it")

  defp own_field("GroupValueRead", "last_read_value_id") do
    dgettext("domain_map", "last read value")
  end

  defp own_field("ProfileInvitation", "profile_id"), do: dgettext("domain_map", "shared profile")

  defp own_field("Value", "content"), do: dgettext("domain_map", "content")
  defp own_field("Value", "content_format"), do: dgettext("domain_map", "content format")

  defp own_field("Value", "content_folded"),
    do: dgettext("domain_map", "text as a search reads it, in Latin and without diacritics")

  defp own_field("Value", "is_data"), do: dgettext("domain_map", "app data")
  defp own_field("Value", "data"), do: dgettext("domain_map", "stored data")
  defp own_field("Value", "mentions"), do: dgettext("domain_map", "mentions")

  defp own_field("Value", "mentioned_profile_ids"),
    do: dgettext("domain_map", "mentioned profiles")

  defp own_field("Value", "link_preview"), do: dgettext("domain_map", "link preview")

  defp own_field("Value", "link_preview_dismissed") do
    dgettext("domain_map", "link preview dismissed")
  end

  defp own_field("Value", "link_preview_visible"),
    do: dgettext("domain_map", "whether the viewer sees the card of a form for its members")

  defp own_field("Value", "link_message"),
    do: dgettext("domain_map", "the message a link names, as the viewer may read it now")

  defp own_field("Value", "alt_description_id"), do: dgettext("domain_map", "app description")
  defp own_field("Value", "collection"), do: dgettext("domain_map", "collection of app data")
  defp own_field("Value", "anonymous"), do: dgettext("domain_map", "anonymous when written")
  defp own_field("Value", "lock_version"), do: dgettext("domain_map", "revision")
  defp own_field("Value", "managed"), do: dgettext("domain_map", "score and grades")
  defp own_field("Value", "parent_id"), do: dgettext("domain_map", "replies to")

  defp own_field("ScheduledValue", "content"), do: dgettext("domain_map", "content")
  defp own_field("ScheduledValue", "files"), do: dgettext("domain_map", "files that wait with it")
  defp own_field("ScheduledValue", "send_at"), do: dgettext("domain_map", "when it goes out")
  defp own_field("ScheduledValue", "send_local"), do: dgettext("domain_map", "time in the form")
  defp own_field("ScheduledValue", "failure"), do: dgettext("domain_map", "why it was not sent")
  defp own_field("ScheduledValue", "profile_id"), do: dgettext("domain_map", "whose it is")
  defp own_field("ScheduledValue", "parent_id"), do: dgettext("domain_map", "replies to")

  defp own_field("ValueAttachment", "storage_key"), do: dgettext("domain_map", "place in storage")
  defp own_field("ValueAttachment", "filename"), do: dgettext("domain_map", "file name")

  defp own_field("ValueAttachment", "filename_folded"),
    do: dgettext("domain_map", "file name as a search reads it, in Latin and without diacritics")

  defp own_field("ValueAttachment", "content_type"), do: dgettext("domain_map", "file type")
  defp own_field("ValueAttachment", "byte_size"), do: dgettext("domain_map", "size")
  defp own_field("ValueAttachment", "profile_id"), do: dgettext("domain_map", "who added it")

  defp own_field("AppProcess", "profile_id"), do: dgettext("domain_map", "profile of the process")

  defp own_field("AppProcess", "alt_description_id"),
    do: dgettext("domain_map", "app description")

  defp own_field("AppProcess", "collection"), do: dgettext("domain_map", "collection of app data")
  defp own_field("AppProcess", "owner_profile_id"), do: dgettext("domain_map", "owner")
  defp own_field("AppProcess", "active"), do: dgettext("domain_map", "active")
  defp own_field("AppProcess", "drawn"), do: dgettext("domain_map", "drawn in Potok")
  defp own_field("AppProcess", "graph"), do: dgettext("domain_map", "graph of a drawn process")
  defp own_field("AppProcess", "layout"), do: dgettext("domain_map", "places on the drawing")
  defp own_field("AppProcess", "lock_version"), do: dgettext("domain_map", "revision")
  defp own_field("AppProcess", "trigger"), do: dgettext("domain_map", "what starts it")

  defp own_field("AppProcess", "trigger_config"),
    do: dgettext("domain_map", "settings of what starts it")

  defp own_field("AppProcess", "next_run_at"), do: dgettext("domain_map", "next scheduled start")
  defp own_field("AppProcess", "entry_entity_id"), do: dgettext("domain_map", "entity it takes")

  defp own_field("AppProcess", "hears_related"),
    do: dgettext("domain_map", "hears groups above and below")

  defp own_field("AppProcess", "return_entity_id"),
    do: dgettext("domain_map", "entity it hands back")

  defp own_field("ValueProcess", "app_process_id"), do: dgettext("domain_map", "process")
  defp own_field("ValueProcess", "value_id"), do: dgettext("domain_map", "value that started it")

  defp own_field("ValueProcess", "subject_group_id"),
    do: dgettext("domain_map", "sub-group that started it")

  defp own_field("ValueProcess", "data"), do: dgettext("domain_map", "fields for its texts")
  defp own_field("ValueProcess", "status"), do: dgettext("domain_map", "status")

  defp own_field("ValueProcess", "element"),
    do: dgettext("domain_map", "where it stands in the graph")

  defp own_field("ValueProcess", "graph"), do: dgettext("domain_map", "graph it started with")
  defp own_field("ValueProcess", "groups"), do: dgettext("domain_map", "sub-groups it made")
  defp own_field("ValueProcess", "started_by_id"), do: dgettext("domain_map", "who started it")

  defp own_field("ValueProcess", "triggered_by_id"),
    do: dgettext("domain_map", "who set off its step")

  defp own_field("ValueProcess", "wake_at"), do: dgettext("domain_map", "when it wakes")
  defp own_field("ValueProcess", "steps"), do: dgettext("domain_map", "steps taken")
  defp own_field("ValueProcess", "error"), do: dgettext("domain_map", "why it stopped")
  defp own_field("ValueProcess", "log"), do: dgettext("domain_map", "decisions of people")
  defp own_field("ValueProcess", "awaiting_id"), do: dgettext("domain_map", "run it waits for")

  defp own_field("ValueProcess", "related_signal"),
    do: dgettext("domain_map", "signal from groups around")

  defp own_field("GroupField", "value"), do: dgettext("domain_map", "text it keeps")
  defp own_field("GroupField", "type"), do: dgettext("domain_map", "type of what it holds")
  defp own_field("GroupField", "options"), do: dgettext("domain_map", "choices of a choice")

  defp own_field("GroupField", "app_process_id"),
    do: dgettext("domain_map", "process that wrote it last")

  defp own_field("GroupEntity", "attributes"),
    do: dgettext("domain_map", "attributes and their types")

  defp own_field("GroupEntity", "lock_version"), do: dgettext("domain_map", "revision")

  defp own_field("AppProfileEntry", "alt_description_id"),
    do: dgettext("domain_map", "app description")

  defp own_field("AppProfileEntry", "profile_id"), do: dgettext("domain_map", "whose it is")
  defp own_field("AppProfileEntry", "key"), do: dgettext("domain_map", "name the app gives it")
  defp own_field("AppProfileEntry", "value"), do: dgettext("domain_map", "what the app keeps")

  defp own_field("GroupTemplate", "group_id"),
    do: dgettext("domain_map", "its group and those below")

  defp own_field("GroupTemplate", "creator_id"), do: dgettext("domain_map", "who made it")

  defp own_field("GroupTemplate", "name"),
    do: dgettext("domain_map", "name in the list of templates")

  defp own_field("GroupTemplate", "purpose"), do: dgettext("domain_map", "what it is for")
  defp own_field("GroupTemplate", "fields"), do: dgettext("domain_map", "the fields of its form")

  defp own_field("GroupTemplate", "html"),
    do: dgettext("domain_map", "the HTML its fields go into")

  defp own_field("GroupTemplate", "rev"),
    do: dgettext("domain_map", "version, which a description keeps")

  defp own_field("GroupTemplate", "position"),
    do: dgettext("domain_map", "place in the group's list")

  defp own_field("ValueProcess", "depth"),
    do: dgettext("domain_map", "how many processes deep")

  defp own_field("ValueProcess", "results"),
    do: dgettext("domain_map", "what its waits brought back")

  defp own_field("ValueProcess", "vars"), do: dgettext("domain_map", "what its variables hold")

  defp own_field("ValueProcess", "asks_role"),
    do: dgettext("domain_map", "role its wait asks")

  defp own_field("ValueProcess", "asks_profile_id"),
    do: dgettext("domain_map", "person its wait asks")

  defp own_field("GroupMembership", "muted_until"),
    do: dgettext("domain_map", "until when the member silenced it")

  defp own_field("GroupMembership", "last_push_value_id"),
    do: dgettext("domain_map", "the last of its values the member got a push for")

  defp own_field("GroupMembership", "last_pushed_at"),
    do: dgettext("domain_map", "when it last pushed the member")

  defp own_field("ValueReaction", "emoji"), do: dgettext("domain_map", "emoji")
  defp own_field("GroupReaction", "emoji"), do: dgettext("domain_map", "emoji")
  defp own_field("GroupBlock", "blocked_by_id"), do: dgettext("domain_map", "who blocked")
  defp own_field("ProfileBlock", "blocker_id"), do: dgettext("domain_map", "who blocked")
  defp own_field("ProfileBlock", "blocked_id"), do: dgettext("domain_map", "who is blocked")
  defp own_field("ValueReport", "reporter_id"), do: dgettext("domain_map", "who reported")
  defp own_field("ValueReport", "reason"), do: dgettext("domain_map", "why")
  defp own_field("ValueReport", "note"), do: dgettext("domain_map", "note")
  defp own_field("ValueReport", "dismissed_at"), do: dgettext("domain_map", "dismissed at")
  defp own_field("ValueReport", "dismissed_by_id"), do: dgettext("domain_map", "who dismissed it")

  defp own_field("ValueReport", "to_operators"),
    do: dgettext("domain_map", "also to system admins")

  defp own_field("ValueReport", "operator_dismissed_at"),
    do: dgettext("domain_map", "system admins dismissed it at")

  defp own_field("ValueReport", "operator_dismissed_by_id"),
    do: dgettext("domain_map", "system admin who dismissed")

  defp own_field("Measure", "kind"), do: dgettext("domain_map", "which measure")
  defp own_field("Measure", "rule"), do: dgettext("domain_map", "rule of the Terms")
  defp own_field("Measure", "note"), do: dgettext("domain_map", "note to whom it concerns")
  defp own_field("Measure", "actor_profile_id"), do: dgettext("domain_map", "who took it")

  defp own_field("Measure", "actor_account_id"),
    do: dgettext("domain_map", "account that took it")

  defp own_field("Measure", "target_profile_id"),
    do: dgettext("domain_map", "whom it concerns")

  defp own_field("Measure", "value_id"), do: dgettext("domain_map", "removed message")
  defp own_field("Measure", "group_id"), do: dgettext("domain_map", "group")
  defp own_field("Measure", "group_name"), do: dgettext("domain_map", "group's name then")

  defp own_field("Measure", "group_public"),
    do: dgettext("domain_map", "was the group public")

  defp own_field("Measure", "accounts_count"),
    do: dgettext("domain_map", "how many accounts")

  defp own_field("Measure", "suspended_until"),
    do: dgettext("domain_map", "suspended until")

  defp own_field("GroupShortcut", "parent_id"), do: dgettext("domain_map", "group it stands in")

  defp own_field("ScheduledPublication", "publish_at"),
    do: dgettext("domain_map", "when it opens")

  defp own_field("ScheduledPublication", "is_public"),
    do: dgettext("domain_map", "public from then on")

  defp own_field("ScheduledPublication", "inherits_members"),
    do: dgettext("domain_map", "takes all members of the group above then")

  defp own_field("ScheduledPublication", "failure"),
    do: dgettext("domain_map", "why it did not open")

  defp own_field("ScheduledPublication", "profile_id"),
    do: dgettext("domain_map", "in whose name it opens")

  defp own_field("GroupShortcut", "target_id"), do: dgettext("domain_map", "group it opens")
  defp own_field("PinnedGroup", "profile_id"), do: dgettext("domain_map", "who pinned it")

  defp own_field("Event", "title"), do: dgettext("domain_map", "title")
  defp own_field("Event", "location"), do: dgettext("domain_map", "location")
  defp own_field("Event", "place_group_id"), do: dgettext("domain_map", "group it takes place at")
  defp own_field("Event", "latitude"), do: dgettext("domain_map", "latitude of its point")
  defp own_field("Event", "longitude"), do: dgettext("domain_map", "longitude of its point")
  defp own_field("Event", "area"), do: dgettext("domain_map", "its area on a map, as its border")
  defp own_field("Event", "route"), do: dgettext("domain_map", "its route on a map, as its line")
  defp own_field("Event", "all_day"), do: dgettext("domain_map", "all day")
  defp own_field("Event", "starts_at"), do: dgettext("domain_map", "start")
  defp own_field("Event", "ends_at"), do: dgettext("domain_map", "end")
  defp own_field("Event", "time_zone"), do: dgettext("domain_map", "time zone")
  defp own_field("Event", "recurrence"), do: dgettext("domain_map", "repeats")
  defp own_field("Event", "recurrence_interval"), do: dgettext("domain_map", "repeat interval")
  defp own_field("Event", "recurrence_weekdays"), do: dgettext("domain_map", "repeat weekdays")
  defp own_field("Event", "recurrence_monthly"), do: dgettext("domain_map", "monthly repeat mode")
  defp own_field("Event", "recurrence_until"), do: dgettext("domain_map", "repeats until")
  defp own_field("Event", "excluded_dates"), do: dgettext("domain_map", "cancelled occurrences")
  defp own_field("Event", "reminder_minutes"), do: dgettext("domain_map", "organizer's reminders")

  defp own_field("Event", "reminded_through") do
    dgettext("domain_map", "reminders handled until")
  end

  defp own_field("Event", "next_reminder_at"), do: dgettext("domain_map", "next reminder")
  defp own_field("Event", "cancelled_at"), do: dgettext("domain_map", "cancelled at")
  defp own_field("Event", "sequence"), do: dgettext("domain_map", "schedule version")
  defp own_field("Event", "value_id"), do: dgettext("domain_map", "announcing value")
  defp own_field("Event", "app_key"), do: dgettext("domain_map", "an app's own key")
  defp own_field("Event", "start_date"), do: dgettext("domain_map", "start date")
  defp own_field("Event", "start_time"), do: dgettext("domain_map", "start time")
  defp own_field("Event", "end_date"), do: dgettext("domain_map", "end date")
  defp own_field("Event", "end_time"), do: dgettext("domain_map", "end time")

  defp own_field("Response", "occurs_on"), do: dgettext("domain_map", "occurrence date")
  defp own_field("Response", "status"), do: dgettext("domain_map", "answer")

  defp own_field("Poll", "question"), do: dgettext("domain_map", "question")
  defp own_field("Poll", "kind"), do: dgettext("domain_map", "one answer or several")
  defp own_field("Poll", "max_choices"), do: dgettext("domain_map", "most answers on a ballot")
  defp own_field("Poll", "allow_change"), do: dgettext("domain_map", "vote can change")
  defp own_field("Poll", "secret"), do: dgettext("domain_map", "secret")

  defp own_field("Poll", "allow_member_options") do
    dgettext("domain_map", "members can add answers")
  end

  defp own_field("Poll", "closes_at"), do: dgettext("domain_map", "deadline")
  defp own_field("Poll", "closed_at"), do: dgettext("domain_map", "ended at")

  defp own_field("Poll", "reminder_minutes"),
    do: dgettext("domain_map", "reminder before the end")

  defp own_field("Poll", "remind_at"), do: dgettext("domain_map", "reminder is due at")
  defp own_field("Poll", "last_nudged_at"), do: dgettext("domain_map", "last reminder by hand")
  defp own_field("Poll", "voter_role_keys"), do: dgettext("domain_map", "roles that vote")
  defp own_field("Poll", "unique_votes"), do: dgettext("domain_map", "unique profiles vote")
  defp own_field("Poll", "shared_votes"), do: dgettext("domain_map", "how shared profiles vote")

  defp own_field("Poll", "results_role_keys"),
    do: dgettext("domain_map", "roles that see results")

  defp own_field("Poll", "details_role_keys"),
    do: dgettext("domain_map", "roles that see details")

  defp own_field("Poll", "results_when"), do: dgettext("domain_map", "results show from")
  defp own_field("Poll", "details_when"), do: dgettext("domain_map", "details show from")
  defp own_field("Poll", "quorum_percent"), do: dgettext("domain_map", "quorum")
  defp own_field("Poll", "majority"), do: dgettext("domain_map", "majority asked for")
  defp own_field("Poll", "eligible_count"), do: dgettext("domain_map", "how many could vote")
  defp own_field("Poll", "outcome"), do: dgettext("domain_map", "decision")
  defp own_field("Poll", "voters_count"), do: dgettext("domain_map", "how many voted")
  defp own_field("Poll", "winner_option_id"), do: dgettext("domain_map", "winning answer")
  defp own_field("Poll", "value_id"), do: dgettext("domain_map", "carrying value")
  defp own_field("Poll", "closes_local"), do: dgettext("domain_map", "deadline in local time")
  defp own_field("Poll", "effect"), do: dgettext("domain_map", "what the decision changes")
  defp own_field("Poll", "effect_role_key"), do: dgettext("domain_map", "role it names")
  defp own_field("Poll", "effect_profile_id"), do: dgettext("domain_map", "member it names")

  defp own_field("Poll", "effect_replace"),
    do: dgettext("domain_map", "the elected one takes the others' place")

  defp own_field("Poll", "effect_status"), do: dgettext("domain_map", "what came of it")

  defp own_field("Poll", "from_request"), do: dgettext("domain_map", "raised by a request")

  defp own_field("Poll", "process_instance_id"),
    do: dgettext("domain_map", "process run waiting for it")

  defp own_field("Value", "poll_view"),
    do: dgettext("domain_map", "what the viewer sees of its poll")

  defp own_field("Value", "process_trigger"),
    do: dgettext("domain_map", "who set the process going")

  defp own_field("Value", "reaction_summary"),
    do: dgettext("domain_map", "reactions by emoji, with how many and the first names")

  defp own_field("PollOption", "text"), do: dgettext("domain_map", "text")
  defp own_field("PollOption", "votes_count"), do: dgettext("domain_map", "votes")
  defp own_field("PollOption", "profile_id"), do: dgettext("domain_map", "candidate")

  defp own_field("PollOption", "approves"),
    do: dgettext("domain_map", "carries the decision out")

  defp own_field("PollBallot", "option_ids"), do: dgettext("domain_map", "chosen answers")
  defp own_field("PollBallot", "changed_at"), do: dgettext("domain_map", "vote changed at")

  defp own_field("PollBallot", "by_holder"),
    do: dgettext("domain_map", "one holder of a shared profile")

  defp own_field("MemberSetting", "reminder_minutes"), do: dgettext("domain_map", "own reminders")

  defp own_field("GroupFollow", "profile_id"), do: dgettext("domain_map", "follower")
  defp own_field("GroupFollow", "push"), do: dgettext("domain_map", "push to devices")

  defp own_field("GroupNotice", "creator_id"), do: dgettext("domain_map", "who sent it")
  defp own_field("GroupNotice", "body"), do: dgettext("domain_map", "text")
  defp own_field("GroupNotice", "recipients_count"), do: dgettext("domain_map", "how many got it")
  defp own_field("GroupNotice", "link_preview"), do: dgettext("domain_map", "link preview")

  defp own_field("GroupNoticeReceipt", "profile_id"), do: dgettext("domain_map", "recipient")
  defp own_field("GroupNoticeReceipt", "notice_id"), do: dgettext("domain_map", "notice")
  defp own_field("GroupNoticeReceipt", "read_at"), do: dgettext("domain_map", "read at")

  defp own_field("Tag", "owner_id"), do: dgettext("domain_map", "owner")

  defp own_field("Tagging", "tag_id"), do: dgettext("domain_map", "tag")
  defp own_field("Tagging", "added_by_id"), do: dgettext("domain_map", "who added it")
  defp own_field("Tagging", "attachment_id"), do: dgettext("domain_map", "file")

  defp own_field("CostHour", "hour"), do: dgettext("domain_map", "hour")
  defp own_field("CostHour", "category"), do: dgettext("domain_map", "what it pays for")
  defp own_field("CostHour", "item"), do: dgettext("domain_map", "which one")
  defp own_field("CostHour", "quantity"), do: dgettext("domain_map", "how much of it")
  defp own_field("CostHour", "amount_usd"), do: dgettext("domain_map", "cost in dollars")
  defp own_field("CostHour", "detail"), do: dgettext("domain_map", "what it was estimated from")

  defp own_field("Invoice", "month"), do: dgettext("domain_map", "month")
  defp own_field("Invoice", "amount_usd"), do: dgettext("domain_map", "billed in dollars")
  defp own_field("Invoice", "note"), do: dgettext("domain_map", "note")

  defp own_field(_entity, _column), do: nil

  defp common_field("id"), do: dgettext("domain_map", "identifier")
  defp common_field("inserted_at"), do: dgettext("domain_map", "created at")
  defp common_field("updated_at"), do: dgettext("domain_map", "last changed at")
  defp common_field("account_id"), do: dgettext("domain_map", "account")
  defp common_field("profile_id"), do: dgettext("domain_map", "profile")
  defp common_field("group_id"), do: dgettext("domain_map", "group")
  defp common_field("event_id"), do: dgettext("domain_map", "event")
  defp common_field("poll_id"), do: dgettext("domain_map", "poll")
  defp common_field("value_id"), do: dgettext("domain_map", "value")
  defp common_field("creator_id"), do: dgettext("domain_map", "creator")
  defp common_field("inviter_id"), do: dgettext("domain_map", "who invited")
  defp common_field("invitee_id"), do: dgettext("domain_map", "who is invited")
  defp common_field("requester_id"), do: dgettext("domain_map", "who asks to join")
  defp common_field("accepted_at"), do: dgettext("domain_map", "accepted at")
  defp common_field("name"), do: dgettext("domain_map", "name")
  defp common_field("description"), do: dgettext("domain_map", "description")
  defp common_field("description_format"), do: dgettext("domain_map", "description format")
  defp common_field("uses_api"), do: dgettext("domain_map", "is an app")
  defp common_field("position"), do: dgettext("domain_map", "order")
  defp common_field("is_public"), do: dgettext("domain_map", "public")
  defp common_field("inherited"), do: dgettext("domain_map", "inherited")
  defp common_field("tags"), do: dgettext("domain_map", "tags the viewer sees")
  defp common_field(_column), do: nil

  @doc """
  Splits a text into `{:text, text}`, `{:code, name}` and
  `{:entity, id, text}`.
  """
  def parts(text) do
    @markup
    |> Regex.split(text, include_captures: true, trim: true)
    |> Enum.map(&part/1)
  end

  defp part("`" <> rest), do: {:code, String.trim_trailing(rest, "`")}

  defp part("<" <> rest = text) do
    case Regex.run(~r/^([A-Z]\w+)>(.+)<\/\1>$/, rest) do
      [_, id, label] -> {:entity, id, label}
      nil -> {:text, text}
    end
  end

  defp part(text), do: {:text, text}

  def title, do: dgettext("domain_map", "The Potok domain model")

  def lead do
    dgettext(
      "domain_map",
      "All the entities and the links between them, as they stand in the code and in the database schema."
    )
  end

  def domain_name("account"), do: dgettext("domain_map", "Account and identity")
  def domain_name("profiles"), do: dgettext("domain_map", "Profiles")
  def domain_name("group"), do: dgettext("domain_map", "Group and roles")
  def domain_name("content"), do: dgettext("domain_map", "Content")
  def domain_name("calendar"), do: dgettext("domain_map", "Calendar")
  def domain_name("polls"), do: dgettext("domain_map", "Polls")
  def domain_name("notices"), do: dgettext("domain_map", "Following and notices")
  def domain_name("tags"), do: dgettext("domain_map", "Tags")
  def domain_name("joining"), do: dgettext("domain_map", "Joining a group")
  def domain_name("requests"), do: dgettext("domain_map", "Requests, decisions and history")
  def domain_name("hosting"), do: dgettext("domain_map", "Hosting costs")

  def entity_name("Account"), do: dgettext("domain_map", "Account")
  def entity_name("AccountToken"), do: dgettext("domain_map", "Account token")
  def entity_name("PushSubscription"), do: dgettext("domain_map", "Push subscription")
  def entity_name("GmailRefreshToken"), do: dgettext("domain_map", "Gmail token")
  def entity_name("Profile"), do: dgettext("domain_map", "Profile")
  def entity_name("AccountProfile"), do: dgettext("domain_map", "Account–profile link")
  def entity_name("ProfileField"), do: dgettext("domain_map", "Profile detail")
  def entity_name("ProfileBlock"), do: dgettext("domain_map", "Profile block")
  def entity_name("Group"), do: dgettext("domain_map", "Group")
  def entity_name("GroupManifest"), do: dgettext("domain_map", "Manifest")
  def entity_name("GroupRole"), do: dgettext("domain_map", "Role")
  def entity_name("GroupMembership"), do: dgettext("domain_map", "Membership")
  def entity_name("GroupMemberRole"), do: dgettext("domain_map", "Member role")
  def entity_name("GroupAltDescription"), do: dgettext("domain_map", "Alt. description")
  def entity_name("Value"), do: dgettext("domain_map", "Value")
  def entity_name("ValueAttachment"), do: dgettext("domain_map", "File")
  def entity_name("ValueReaction"), do: dgettext("domain_map", "Reaction")
  def entity_name("ScheduledValue"), do: dgettext("domain_map", "Scheduled message")
  def entity_name("ValueReport"), do: dgettext("domain_map", "Report")
  def entity_name("GroupReaction"), do: dgettext("domain_map", "Group reaction")
  def entity_name("GroupBlock"), do: dgettext("domain_map", "Block")
  def entity_name("GroupShortcut"), do: dgettext("domain_map", "Shortcut")
  def entity_name("ScheduledPublication"), do: dgettext("domain_map", "Scheduled publication")
  def entity_name("PinnedGroup"), do: dgettext("domain_map", "Pinned group")
  def entity_name("GroupValueRead"), do: dgettext("domain_map", "Read marker")
  def entity_name("AppProcess"), do: dgettext("domain_map", "App process")
  def entity_name("ValueProcess"), do: dgettext("domain_map", "Process instance")
  def entity_name("GroupField"), do: dgettext("domain_map", "Group field")
  def entity_name("GroupEntity"), do: dgettext("domain_map", "Entity definition")
  def entity_name("AppProfileEntry"), do: dgettext("domain_map", "Personal app memory")
  def entity_name("GroupTemplate"), do: dgettext("domain_map", "Template")
  def entity_name("Event"), do: dgettext("domain_map", "Event")
  def entity_name("Response"), do: dgettext("domain_map", "Event response")
  def entity_name("MemberSetting"), do: dgettext("domain_map", "Personal reminders")
  def entity_name("Poll"), do: dgettext("domain_map", "Poll")
  def entity_name("PollOption"), do: dgettext("domain_map", "Answer")
  def entity_name("PollBallot"), do: dgettext("domain_map", "Ballot")
  def entity_name("GroupFollow"), do: dgettext("domain_map", "Following")
  def entity_name("GroupNotice"), do: dgettext("domain_map", "Notice")
  def entity_name("GroupNoticeReceipt"), do: dgettext("domain_map", "Received notice")
  def entity_name("Tag"), do: dgettext("domain_map", "Tag")
  def entity_name("Tagging"), do: dgettext("domain_map", "Tagging")
  def entity_name("GroupInvitation"), do: dgettext("domain_map", "Group invitation")
  def entity_name("GroupAccountInvitation"), do: dgettext("domain_map", "Account invitation")
  def entity_name("ProfileInvitation"), do: dgettext("domain_map", "Profile invitation")
  def entity_name("GroupJoinRequest"), do: dgettext("domain_map", "Join request")
  def entity_name("GroupJoinRequestApproval"), do: dgettext("domain_map", "Approved request")
  def entity_name("GroupRoleRequest"), do: dgettext("domain_map", "Request for roles")
  def entity_name("GroupRequestDecision"), do: dgettext("domain_map", "Decision on a request")
  def entity_name("GroupAccessChange"), do: dgettext("domain_map", "Change of access")
  def entity_name("RunEvent"), do: dgettext("domain_map", "Step of a run")
  def entity_name("GroupChange"), do: dgettext("domain_map", "Change in a group")
  def entity_name("Measure"), do: dgettext("domain_map", "Measure")
  def entity_name("CostHour"), do: dgettext("domain_map", "Hour of costs")
  def entity_name("Invoice"), do: dgettext("domain_map", "Invoice")

  defp entity_description("Account", _edges) do
    dgettext(
      "domain_map",
      "A person's identity: the email and password they log in with. It takes no part in groups, where a profile acts. An account remembers which profile it is using now, which one it falls back to, and which profile invited it. A system administrator may suspend it, until a time or for good: it then has no session and does not log in."
    )
  end

  defp entity_description("AccountToken", _edges) do
    dgettext(
      "domain_map",
      "Tokens of sessions and of links in emails, such as log-in, invitation and email change. Each token says what it is for, and once no check accepts it any more, it is deleted."
    )
  end

  defp entity_description("PushSubscription", _edges) do
    dgettext(
      "domain_map",
      "One device or browser that receives notifications, through web push or FCM. The Potok app saves it by itself after a sign-in, once the phone allows notifications, and a browser from the account settings. Logging out on that device deletes it. It remembers the last successful send and the last error."
    )
  end

  defp entity_description("GmailRefreshToken", _edges) do
    dgettext(
      "domain_map",
      "A technical table with no links to the rest of the domain: the `OAuth` refresh token the app uses to send email through `Gmail`."
    )
  end

  defp entity_description("Profile", edges) do
    keys = Enum.filter(edges, &(&1.kind == :key))

    dgettext(
      "domain_map",
      "An account's face in groups: username, picture, description and details. The code does not distinguish purposes such as business, private or club. Everything that happens in a group is signed by a profile, so %{count} of the %{total} foreign keys point at this table. A profile either belongs to one account or several accounts share it. The profile of an app's process belongs to none.",
      count: Enum.count(keys, &(&1.to == "Profile")),
      total: length(keys)
    )
  end

  defp entity_description("ProfileField", _edges) do
    dgettext(
      "domain_map",
      "One detail of a profile, only while it is filled: first or last name, occupation, place, phone, contact email or links. Each says who sees it: only the accounts that hold the profile, members of the groups it picks, anyone who is in a group with it, or anyone signed in."
    )
  end

  defp entity_description("AccountProfile", _edges) do
    dgettext(
      "domain_map",
      "A join table: which account may use which profile. A unique profile allows only one account. The code checks that, the database does not know about it."
    )
  end

  defp entity_description("Group", _edges) do
    dgettext(
      "domain_map",
      "The basic unit of Potok. One model covers the root, ordinary groups and sub-groups, direct conversations and threads. Exactly one group is the root, and every other has a parent and a creator."
    )
  end

  defp entity_description("GroupManifest", _edges) do
    dgettext(
      "domain_map",
      "The set of roles of a group. A group without its own manifest uses that of its nearest ancestor that has one. The root always has one."
    )
  end

  defp entity_description("GroupRole", _edges) do
    dgettext(
      "domain_map",
      "A role of a manifest. For each of the %{count} permissions it says allowed, denied or nothing, and a denial wins. The built-in ones are `admin`, which has everything, and `everyone`, which every member has.",
      count: length(GroupRole.permissions())
    )
  end

  defp entity_description("GroupMembership", _edges) do
    dgettext(
      "domain_map",
      "A profile is a member of a group. An inherited membership exists only through the parent group and leaves with the membership there."
    )
  end

  defp entity_description("GroupMemberRole", _edges) do
    dgettext(
      "domain_map",
      "A role given to a member in one group. In the database it points at the membership, so it cannot exist without one, although the schema in the code says it points at a profile. The role is kept as text, by its key, as it can come from an ancestor's manifest. `everyone` is never written here."
    )
  end

  defp entity_description("GroupAltDescription", _edges) do
    dgettext(
      "domain_map",
      "An additional description of a group next to the default one. Like it, it can be text or an app with its own data. It can be limited to certain roles, and without a limit everyone who sees the group's description sees it."
    )
  end

  defp entity_description("Value", _edges) do
    dgettext(
      "domain_map",
      "The content of a group. In a conversation it is a message, and as data of an app it does not appear in the conversation. A value can reply to another value, and a thread opened from a value is a group that points back at it."
    )
  end

  defp entity_description("ValueAttachment", _edges) do
    dgettext(
      "domain_map",
      "A file attached to a value. The bytes are in storage, and the row keeps what the browser reported about the file."
    )
  end

  defp entity_description("ProfileBlock", _edges) do
    dgettext(
      "domain_map",
      "A profile that blocked another. While either of the two has blocked the other, their direct conversation stays readable and nobody writes in it, and neither opens a new one. It touches nothing else: the two still meet in the groups they share. Only the one who blocked sees it and lifts it."
    )
  end

  defp entity_description("ValueReport", _edges) do
    dgettext(
      "domain_map",
      "A message someone reported to the admins of its group, with a reason and a note. The admins see it until one of them dismisses it or deletes the message, which takes the report along. A profile reports the same message only once, and the author never learns who reported it. It goes to Potok's system administrators too when the reporter sends it to them or no group above has an admin; they see it without who reported it, and dismiss it only for themselves."
    )
  end

  defp entity_description("ScheduledPublication", _edges) do
    dgettext(
      "domain_map",
      "A draft group that opens by itself at a time its editor picked, as a site's article on a Monday morning: whether it turns public, and whether it takes all the members of the group above. At its time it opens as if its editor did it then, so one who may no longer edit it opens nothing, and the reason stays for the editors. Publishing it by hand or closing it again takes the time away."
    )
  end

  defp entity_description("ScheduledValue", _edges) do
    dgettext(
      "domain_map",
      "A message a member wrote to go out later, with its files and the value it replies to. Only those who use its profile see it, and it is gone once it is sent or deleted. One that could not be sent keeps the reason and waits for its author."
    )
  end

  defp entity_description("ValueReaction", _edges) do
    dgettext(
      "domain_map",
      "An emoji of one profile on a value. A profile cannot use the same emoji twice on the same value."
    )
  end

  defp entity_description("GroupReaction", _edges) do
    dgettext(
      "domain_map",
      "An emoji of one profile on a group, as on a story in a news feed. A profile cannot use the same emoji twice on the same group."
    )
  end

  defp entity_description("GroupBlock", _edges) do
    dgettext(
      "domain_map",
      "A profile a group has blocked. Until the block is lifted it does not write or react in the group's open chat, and cannot ask to join or be invited. Membership comes first: a member answers to their roles."
    )
  end

  defp entity_description("GroupShortcut", _edges) do
    dgettext(
      "domain_map",
      "A group shown among the sub-groups of another group too, as a shortcut on a computer: a tap opens it where it stands. It has no members, values or counts of its own. Deleting either group takes it along."
    )
  end

  defp entity_description("PinnedGroup", _edges) do
    dgettext(
      "domain_map",
      "A group a profile keeps at the top of its column of groups. Only that profile sees it. Deleting the group or the profile takes it along."
    )
  end

  defp entity_description("GroupValueRead", _edges) do
    dgettext(
      "domain_map",
      "How far a profile has read a group. Everything newer than the last read value is unread. That value is kept as a plain number, with no foreign key."
    )
  end

  defp entity_description("ValueProcess", _edges) do
    dgettext(
      "domain_map",
      "One run of a process: the graph it started with, the element it stands on and when it wakes next. What set it going is a value of a collection or a chat message, a new sub-group, or nothing for a run started by hand or by a schedule, which keeps the fields its texts read. A run another process started, by a call or a signal, is one level deeper than that one, shares its subject and keeps the fields it was given; a caller that waits for it points at it, and what each wait brought back stays with the run that waited. A value or a sub-group has at most one instance of each process that its trigger started. Deleting it or the process takes the instance along, and what it wrote stays."
    )
  end

  defp entity_description("GroupField", _edges) do
    dgettext(
      "domain_map",
      "A field the processes drawn in a group keep for each other: a step sets it, or adds a number to it, and every drawn process of the group reads it. It has a type, a text, a number, a yes or no, a date, a date and time, or one of its choices, and keeps a value of that type as a text. The group's editors declare it, or a drawing that sets it brings it along. A group has at most 50, each name once, and one a drawn process uses cannot be deleted. Deleting the group takes them along, and the process that wrote one last may go first."
    )
  end

  defp entity_description("GroupEntity", _edges) do
    dgettext(
      "domain_map",
      "What the data of the processes drawn in a group looks like, as its editors define it: a name and up to 30 attributes, each with the type of what it holds. An attribute holds a text, a number, a yes or no, a date, a date and time, one of the choices it lists, or another entity of the group, and may be a list of them. A text may also ask for a format, a regular expression of at most 300 characters that the whole of what a person types for it must fit. Entities nest at most four deep and never in a circle. A group has at most 50, each name once in any letter case, and one that another holds, or that a process drawn in the group keeps a variable of, cannot be deleted. Deleting the group takes them along."
    )
  end

  defp entity_description("GroupTemplate", _edges) do
    dgettext(
      "domain_map",
      "A template of a group's own for descriptions: the fields of a form and the HTML they go into, with tags that take them and nothing that runs. It serves its group and every group below it, and whoever may edit the group makes it there, up to 30 in a group. A description made with it keeps its HTML when the template changes, and takes the new version when it is saved again; deleting the template leaves those descriptions as they are."
    )
  end

  defp entity_description("AppProfileEntry", _edges) do
    dgettext(
      "domain_map",
      "What one app, or a site in its frame, keeps for one profile alone, such as how far its reader got: a key and a value. Nobody else reads it, not even the app's editors, and the person sees and deletes it in the settings. An app keeps up to 100 keys per profile, each value up to 16 KB. Deleting the app, its group or the account takes them along."
    )
  end

  defp entity_description("AppProcess", _edges) do
    dgettext(
      "domain_map",
      "The process of one collection of an app, with the profile that signs what it does and its owner, the editor who saved its rule. Removing the rule makes it inactive, and its profile stays as the author of what it wrote. A process an editor drew in Potok keeps its graph and the places of its steps here, where no save of the app reaches it; a collection has at most one process of the app's own, and may have drawn ones beside it."
    )
  end

  defp entity_description("Event", _edges) do
    dgettext(
      "domain_map",
      "An event in a group's calendar, once or repeating. The start and the end are those of the first occurrence, and repeats keep the local time of the event's time zone. A value can announce an event. Its place is words, and on a map the place of a group or a point, an area or a route of its own."
    )
  end

  defp entity_description("Response", _edges) do
    dgettext(
      "domain_map",
      "A member's answer for one occurrence, named by its local start date. Whoever declined gets no reminders for that occurrence."
    )
  end

  defp entity_description("Poll", _edges) do
    dgettext(
      "domain_map",
      "A question put to a vote in a group, with the rules of who votes, who sees the results and who sees the details. A value can carry a poll, and the two go together. When it ends it writes down how many could vote and what was decided, so that a later change of members leaves that as it was."
    )
  end

  defp entity_description("PollOption", _edges) do
    dgettext(
      "domain_map",
      "An answer of a poll, with its count of votes. In a secret poll that count is the only record of the votes. It has no timestamps, as the time of the last change would show what the last voter chose."
    )
  end

  defp entity_description("PollBallot", _edges) do
    dgettext(
      "domain_map",
      "That a profile voted, and for what. In a secret poll it holds no answers, so nothing ties a voter to one. Both profile and account stay empty when their rows are deleted, so a vote that was given stays counted."
    )
  end

  defp entity_description("GroupFollow", _edges) do
    dgettext(
      "domain_map",
      "A profile follows a group, to receive its notices. Anyone who sees the group may follow it, a public one without being a member. It says whether the group's notices push to the follower's devices."
    )
  end

  defp entity_description("GroupNotice", _edges) do
    dgettext(
      "domain_map",
      "A notice a group sent to those who follow it: one text, never edited. It remembers who sent it, how many followers it reached and the preview of its first link. Deleting it deletes it for everyone who received it."
    )
  end

  defp entity_description("GroupNoticeReceipt", _edges) do
    dgettext(
      "domain_map",
      "A notice that reached one profile, and whether it was read. It is written when the notice is sent, for every follower who sees the group then, so it stays after unfollowing. Unread ones make the counter of notices."
    )
  end

  defp entity_description("MemberSetting", _edges) do
    dgettext(
      "domain_map",
      "A member's own reminders for every occurrence, in place of the organizer's. An empty list turns them off, and without a row the member gets the event's reminders."
    )
  end

  defp entity_description("Tag", _edges) do
    dgettext(
      "domain_map",
      "A tag without an owner is public and part of one vocabulary for the whole app. A tag with an owner is private and only that profile sees it."
    )
  end

  defp entity_description("Tagging", _edges) do
    dgettext(
      "domain_map",
      "One tag on one item. Exactly one of the five target columns is set, and the database checks that."
    )
  end

  defp entity_description("GroupInvitation", _edges) do
    dgettext(
      "domain_map",
      "A profile invites another profile to a group. Accepting it creates the membership. An invitation to a unique profile can also be accepted by another unique profile of the same account, which it then names. One not accepted within 30 days lapses and is deleted, and the profile can be invited again."
    )
  end

  defp entity_description("GroupAccountInvitation", _edges) do
    dgettext(
      "domain_map",
      "An invitation to a group sent to an email address, and so to the account behind it, never to one of its profiles. The person picks which of their profiles accepts it, or makes a new one, and only then does the inviter learn which: an accepted group invitation naming it takes the place of this row. Until then the inviter sees the address they typed. The first profile, made in the window the invitation's link opens, goes straight into the group of the oldest one. It lapses after 30 days."
    )
  end

  defp entity_description("ProfileInvitation", _edges) do
    dgettext(
      "domain_map",
      "An invitation for one more account to connect to a shared profile. Accepting it adds a row to the account–profile link."
    )
  end

  defp entity_description("GroupJoinRequest", _edges) do
    dgettext(
      "domain_map",
      "A profile asks to join a public group, with the roles it would like there and, if it wants, why. While a vote decides it, it names that poll. An accepted request is deleted, and an approval stays in its place."
    )
  end

  defp entity_description("GroupJoinRequestApproval", _edges) do
    dgettext(
      "domain_map",
      "A lasting record of who admitted whom to a group and when: a member who manages requests, or a vote. It is created in the same transaction that deletes the request and creates the membership."
    )
  end

  defp entity_description("GroupRoleRequest", _edges) do
    dgettext(
      "domain_map",
      "A member asks for roles, saying why if it wants. It holds only the roles still waiting for whoever manages requests, one row per member and group, and goes with the membership."
    )
  end

  defp entity_description("GroupAccessChange", _edges) do
    dgettext(
      "domain_map",
      "One change of who may do what in a group: a role given or taken, by an admin, a decision of a poll or an approved request, the statute or a setting that lets people in changed, a member admitted, removed, blocked or gone of their own accord, and who did it. It is written in the same transaction as the change. Every member reads it, blocks only those who may remove members, and deleting a profile leaves only that someone did it."
    )
  end

  defp entity_description("RunEvent", _edges) do
    dgettext(
      "domain_map",
      "One thing a run of a process did: it started, passed a step, waited, was answered by a person, woke, failed, was taken up again, was cancelled or ended, and when. The database writes it as the run moves. It keeps the step's name as it was drawn then, and for 30 days what the step made of the run's variables. A run goes with its value; its trace stays with the group."
    )
  end

  defp entity_description("Measure", _edges) do
    dgettext(
      "domain_map",
      "A measure one of Potok's system administrators took by the Terms: a message or a group removed, the accounts of a profile suspended, or a suspension lifted. It names the rule, who took it and when, with a note that goes by email to the people it concerns. Every account reads the log without the note, the message or the suspended person; what was removed stays only as its id and the group's name as it was."
    )
  end

  defp entity_description("GroupChange", _edges) do
    dgettext(
      "domain_map",
      "One change of what a group keeps: its description and settings, an app's record, a drawn process, an entity or a field, a poll, an event, a template, a shortcut, a sub-group. The database writes it in the same transaction as the change, with what it was before, so nothing passes it by; the app adds who did it. Of a message, a reaction and a notice it keeps only that it was changed or deleted, never the text. Votes are not followed at all. Members read it by the rules of the thing itself."
    )
  end

  defp entity_description("GroupRequestDecision", _edges) do
    dgettext(
      "domain_map",
      "What became of admission or of one role asked for: given, refused or put to a vote, by whom (nobody when the rule put it to a vote) and why. The one who asked reads it too."
    )
  end

  defp entity_description("CostHour", _edges) do
    dgettext(
      "domain_map",
      "A technical table with no links to the rest of the domain: what one hour of one thing Potok runs on cost at `Fly.io`, a machine, the database, the stored files, the IP addresses or the data sent out, estimated by Potok itself from what `Fly.io` reports and its price list."
    )
  end

  defp entity_description("Invoice", _edges) do
    dgettext(
      "domain_map",
      "What `Fly.io` actually billed for one month, copied from the invoice, so the estimate of that month stands next to the real sum."
    )
  end

  @doc "A check of the database in words; nil for one nobody wrote down."
  def check_text("groups_root_private_check"),
    do: dgettext("domain_map", "The root is not public.")

  def check_text("groups_root_parent_check") do
    dgettext("domain_map", "The root has no parent, every other group does.")
  end

  def check_text("groups_root_creator_check") do
    dgettext("domain_map", "The root has no creator, every other group does.")
  end

  def check_text("groups_root_public_requires_public_check") do
    dgettext("domain_map", "A group public from the root must be public.")
  end

  def check_text("groups_inherits_members_check") do
    dgettext("domain_map", "The root and direct groups do not inherit members.")
  end

  def check_text("groups_thread_inherits_members_check") do
    dgettext(
      "domain_map",
      "A thread always inherits from its group, taking its members in as they take part."
    )
  end

  def check_text("groups_inherit_role_keys_check") do
    dgettext(
      "domain_map",
      "Only a group that inherits members, and is not a thread, picks roles to inherit them by."
    )
  end

  def check_text("scheduled_publications_audience_check") do
    dgettext(
      "domain_map",
      "A scheduled publication opens its group to someone: it turns public, or takes the members of the group above, or both."
    )
  end

  def check_text("group_shortcuts_not_self_check") do
    dgettext("domain_map", "A shortcut never opens the group it stands in.")
  end

  def check_text("groups_location_check") do
    dgettext(
      "domain_map",
      "A place on a map has both coordinates, each within its range, or neither."
    )
  end

  def check_text("groups_external_key_check") do
    dgettext("domain_map", "An app's key for a group has from 1 to 64 characters.")
  end

  def check_text("groups_area_check") do
    dgettext("domain_map", "An area on a map always has its pin as well.")
  end

  def check_text("groups_route_check") do
    dgettext(
      "domain_map",
      "A route on a map always has its pin as well, and a place is never an area and a route at once."
    )
  end

  def check_text("group_alt_descriptions_for_guests_check") do
    dgettext("domain_map", "A description only some roles see never goes to guests.")
  end

  def check_text("group_member_roles_role_key_check") do
    dgettext("domain_map", "The role `everyone` is not written here.")
  end

  def check_text("taggings_one_target"), do: dgettext("domain_map", "Exactly one target.")

  def check_text("group_events_ends_after_start") do
    dgettext("domain_map", "The end is not before the start.")
  end

  def check_text("group_events_app_key_check") do
    dgettext("domain_map", "An app's key for an event has from 1 to 64 characters.")
  end

  def check_text("group_events_recurrence_interval_check") do
    dgettext("domain_map", "The repeat interval is from 1 to 99.")
  end

  def check_text("group_events_place_check") do
    dgettext(
      "domain_map",
      "An event's point has both coordinates, each within its range, or neither, and an event at a group's place has no point of its own."
    )
  end

  def check_text("group_events_shape_check") do
    dgettext(
      "domain_map",
      "An event's area or route always has its pin as well, and an event never has an area and a route at once."
    )
  end

  def check_text("polls_max_choices_check"), do: dgettext("domain_map", "At least one answer.")

  def check_text("polls_quorum_percent_check") do
    dgettext("domain_map", "A quorum is between 1 and 100 percent.")
  end

  def check_text("polls_voters_count_check") do
    dgettext("domain_map", "The number of voters is never negative.")
  end

  def check_text("polls_secret_check") do
    dgettext(
      "domain_map",
      "A secret poll takes no change of a vote and no answers from members, and shows results only at the end."
    )
  end

  def check_text("polls_votes_check") do
    dgettext("domain_map", "Somebody votes: unique profiles, shared ones, or both.")
  end

  def check_text("poll_options_votes_count_check") do
    dgettext("domain_map", "The number of votes is never negative.")
  end

  def check_text("polls_effect_kind_check") do
    dgettext(
      "domain_map",
      "A decision gives a role, takes it, elects someone to it or ends the election of admins."
    )
  end

  def check_text("polls_effect_status_check") do
    dgettext(
      "domain_map",
      "Only a decision that changes roles says what came of it: done, not passed, the member left, the role is gone, the role is held through the parent, or the group would lose its last admin."
    )
  end

  def check_text("polls_effect_check") do
    dgettext(
      "domain_map",
      "A decision that changes roles takes one answer, is put to all who may vote, is not public, and ends at a deadline, with a quorum and a majority; only an election may be won by the most votes."
    )
  end

  def check_text("poll_options_effect_check") do
    dgettext("domain_map", "An answer either stands for a candidate or carries a decision out.")
  end

  def check_text("group_join_request_approvals_by_check") do
    dgettext("domain_map", "Someone admitted a member, or a vote did.")
  end

  def check_text("group_access_changes_role_check") do
    dgettext("domain_map", "A change of a role names the role.")
  end

  def check_text("group_changes_purged_check") do
    dgettext("domain_map", "A change that was emptied no longer holds what it was before.")
  end

  def check_text("group_role_requests_role_keys_check") do
    dgettext("domain_map", "A request for roles waits for at least one role.")
  end

  def check_text("groups_join_poll_check") do
    dgettext(
      "domain_map",
      "Admission that may go to a vote has the rules of that vote, and only then."
    )
  end

  def check_text("group_roles_request_poll_check") do
    dgettext(
      "domain_map",
      "A role that may go to a vote has the rules of that vote, and only then; everyone is never asked for."
    )
  end

  def check_text("groups_elects_admins_check") do
    dgettext(
      "domain_map",
      "The root, direct conversations and threads do not elect their admins."
    )
  end

  def check_text("group_notices_body_check") do
    dgettext("domain_map", "The text has 1 to 2,000 characters, and not only spaces.")
  end

  def check_text("value_attachments_byte_size_check") do
    dgettext("domain_map", "The size is not negative.")
  end

  def check_text("app_processes_collection_check") do
    dgettext("domain_map", "The collection is named as an app names its own.")
  end

  def check_text("app_processes_drawn_graph_check") do
    dgettext("domain_map", "Only a process drawn in Potok keeps a graph here.")
  end

  def check_text("app_processes_trigger_collection_check") do
    dgettext("domain_map", "Only a process that starts on a new value hangs on a collection.")
  end

  def check_text("app_processes_hears_related_check") do
    dgettext(
      "domain_map",
      "Only a process drawn in Potok that starts on a signal hears the groups above and below."
    )
  end

  def check_text("app_processes_public_check") do
    dgettext("domain_map", "Only a process drawn in Potok that another calls can be public.")
  end

  def check_text("app_processes_trigger_check") do
    dgettext(
      "domain_map",
      "A process starts on a value, a message, a sub-group, a schedule, by hand, when another process calls it or on a signal."
    )
  end

  def check_text("app_profile_entries_key_check") do
    dgettext("domain_map", "The key has 1 to 64 letters, digits and the characters _ . : -.")
  end

  def check_text("app_profile_entries_value_check") do
    dgettext("domain_map", "The value has at most 16 KB.")
  end

  def check_text("profile_fields_value_check") do
    dgettext("domain_map", "The text has 1 to 500 characters.")
  end

  def check_text("profile_fields_group_ids_check") do
    dgettext("domain_map", "Only a detail shown to picked groups names groups.")
  end

  def check_text("profiles_description_group_ids_check") do
    dgettext("domain_map", "Only a description shown to picked groups names groups.")
  end

  def check_text("group_fields_name_check") do
    dgettext("domain_map", "The name has 1 to 40 characters.")
  end

  def check_text("group_fields_value_check") do
    dgettext("domain_map", "The text has at most 1,000 characters.")
  end

  def check_text("group_fields_type_check") do
    dgettext(
      "domain_map",
      "A text, a number, a yes or no, a date, a date and time, or a choice."
    )
  end

  def check_text("group_fields_options_check") do
    dgettext("domain_map", "Only a choice has choices, at most 30.")
  end

  def check_text("group_entities_name_check") do
    dgettext("domain_map", "The name has 1 to 40 characters.")
  end

  def check_text("group_entities_attributes_check") do
    dgettext("domain_map", "The attributes are kept as a list.")
  end

  def check_text("value_processes_depth_check") do
    dgettext("domain_map", "A run is never less than zero processes deep.")
  end

  def check_text("values_collection_check") do
    dgettext(
      "domain_map",
      "Only app data has a collection, named with small letters, digits, - and _."
    )
  end

  def check_text("hosting_cost_hours_amount_check") do
    dgettext("domain_map", "Neither the cost nor the amount is negative.")
  end

  def check_text("hosting_invoices_month_check") do
    dgettext("domain_map", "A month is written as its first day.")
  end

  def check_text("hosting_invoices_amount_check") do
    dgettext("domain_map", "The sum is not negative, and the note has up to 500 characters.")
  end

  def check_text("profile_blocks_not_self") do
    dgettext("domain_map", "A profile does not block itself.")
  end

  def check_text("value_reports_note_length") do
    dgettext("domain_map", "The note of a report has at most 500 characters.")
  end

  def check_text(_name), do: nil

  @doc "The short names on the arrows of the core view."
  def core_labels do
    %{
      uses: dgettext("domain_map", "uses"),
      writes: dgettext("domain_map", "writes"),
      carries: dgettext("domain_map", "carries"),
      is_member: dgettext("domain_map", "is a member"),
      in_group: dgettext("domain_map", "in a group"),
      holds_roles: dgettext("domain_map", "holds roles"),
      by_key: dgettext("domain_map", "by key"),
      contains: dgettext("domain_map", "contains"),
      opens_thread: dgettext("domain_map", "opens a thread"),
      descriptions: dgettext("domain_map", "descriptions"),
      app_data: dgettext("domain_map", "app data"),
      calendar: dgettext("domain_map", "calendar"),
      has_manifest: dgettext("domain_map", "has a manifest"),
      defines: dgettext("domain_map", "defines"),
      sub_group: dgettext("domain_map", "sub-group"),
      sub_group_of: dgettext("domain_map", "of a group"),
      reply: dgettext("domain_map", "reply"),
      reply_to: dgettext("domain_map", "to a value")
    }
  end

  defp labels do
    %{
      core: core_labels(),
      keys: Map.new(2..8, &{&1, key_count(&1)}),
      close: dgettext("domain_map", "Close"),
      keys_here: dgettext("domain_map", "Keys of this table"),
      no_keys: dgettext("domain_map", "This table points at nothing."),
      pointing_here: dgettext("domain_map", "Pointing here"),
      nobody: dgettext("domain_map", "Nothing."),
      deleting: dgettext("domain_map", "Deleting a row in the database"),
      blocked_by: dgettext("domain_map", "Blocked by:"),
      cascades: dgettext("domain_map", "Takes with it:"),
      clears: dgettext("domain_map", "Clears the fields:"),
      nothing_else: dgettext("domain_map", "Nothing else changes."),
      fields: dgettext("domain_map", "Fields"),
      virtual: dgettext("domain_map", "Virtual fields, not in the database"),
      rules: dgettext("domain_map", "Rules in the database"),
      unique: dgettext("domain_map", "Unique"),
      source: dgettext("domain_map", "Source"),
      table: dgettext("domain_map", "table"),
      primary: dgettext("domain_map", "primary"),
      key: dgettext("domain_map", "key"),
      cascade: dgettext("domain_map", "cascades"),
      nilify: dgettext("domain_map", "clears the field"),
      restrict: dgettext("domain_map", "blocks"),
      soft: dgettext("domain_map", "soft"),
      legend_cascade: dgettext("domain_map", "deletes with it"),
      legend_nilify: dgettext("domain_map", "clears the field"),
      legend_restrict: dgettext("domain_map", "blocks deleting"),
      legend_soft: dgettext("domain_map", "soft link, no key"),
      legend_hubs: dgettext("domain_map", "key to Profile, Group"),
      tag_note: dgettext("domain_map", "goes on everything marked #"),
      core_description:
        dgettext(
          "domain_map",
          "The core of the domain: an account uses profiles, a profile is a member of groups, a group contains values, and a value opens a thread, which is a group again."
        ),
      tables_description:
        dgettext(
          "domain_map",
          "All the tables of the domain by area, with their foreign keys and soft links."
        )
    }
  end

  defp key_count(count) do
    dngettext("domain_map", "%{count} key", "%{count} keys", count)
  end

  def stats(counts) do
    [
      {counts.entities, dngettext("domain_map", "entity", "entities", counts.entities)},
      {counts.domains, dngettext("domain_map", "area", "areas", counts.domains)},
      {counts.keys, dngettext("domain_map", "foreign key", "foreign keys", counts.keys)},
      {counts.soft, dngettext("domain_map", "soft link", "soft links", counts.soft)}
    ]
  end

  def caption(:core, _counts) do
    dgettext(
      "domain_map",
      "A group contains values, and a value opens a thread, which is a group again. That is why sub-groups and threads share one model. The arrows read as sentences, from subject to object. These are the main entities, and all of them are under All tables."
    )
  end

  def caption(:tables, counts) do
    dgettext(
      "domain_map",
      "An arrow goes from the table holding the key to the table the key points at. %{count} of the %{total} keys go to Profile and Group, so they are hidden behind the marks P and G. Select an entity to see all its links. Its neighbours then show the column that joins them.",
      count: counts.hub_keys,
      total: counts.keys
    )
  end

  def caption(:soft, _counts) do
    dgettext(
      "domain_map",
      "Only soft links are shown. They point at another table with text, a number or a list. The database does not check them, so whether they are right depends on the code."
    )
  end

  def views_label, do: dgettext("domain_map", "View")
  def areas_label, do: dgettext("domain_map", "Areas")

  def view_name(:core), do: dgettext("domain_map", "Core")
  def view_name(:tables), do: dgettext("domain_map", "All tables")

  def only_soft_links(count) do
    dgettext("domain_map", "Only soft links (%{count})", count: count)
  end

  def all_links(count), do: dgettext("domain_map", "All links (%{count})", count: count)

  def swipe_hint, do: dgettext("domain_map", "The diagram scrolls left and right.")

  def overview do
    %{
      title: dgettext("domain_map", "Overview"),
      hint:
        dgettext(
          "domain_map",
          "Select an entity on the diagram and its fields, links and rules appear here."
        ),
      blocking: dgettext("domain_map", "Keys that block deleting"),
      blocking_hint:
        dgettext(
          "domain_map",
          "These keys do not let a row be deleted while something uses it. The others delete the dependent rows or clear the field."
        ),
      soft: dgettext("domain_map", "Soft links"),
      soft_hint:
        dgettext(
          "domain_map",
          "They point at another table, but the database does not check them."
        ),
      composite: dgettext("domain_map", "Composite keys"),
      composite_hint:
        dgettext(
          "domain_map",
          "A key over two columns holds both rows in the same group. The schema in the code does not show that."
        )
    }
  end

  @doc "What a description can do as an app: an overview, not a guide to building one."
  def apps do
    %{
      title: dgettext("domain_map", "What a description can do as an app"),
      lead:
        dgettext(
          "domain_map",
          "A group's description does not have to be text. The default description and every <GroupAltDescription>alternative description</GroupAltDescription> can be an app: a program written by members who may edit the group, which runs on the group's page, in a frame of its own, for everyone who opens it."
        ),
      flow: [
        {dgettext("domain_map", "The app"), dgettext("domain_map", "asks")},
        {dgettext("domain_map", "Potok checks the permissions"), dgettext("domain_map", "saves")},
        {dgettext("domain_map", "The group's values"), dgettext("domain_map", "live")},
        {dgettext("domain_map", "Members who have it open"), nil}
      ],
      capabilities: [
        %{
          icon: "hero-circle-stack",
          title: dgettext("domain_map", "Keeps its own data"),
          text:
            dgettext(
              "domain_map",
              "Each app has its own <Value>values</Value>, apart from the other apps of the group. It can search them, sort them, count them, add them up and read them page by page, the newest first if it likes."
            )
        },
        %{
          icon: "hero-bolt",
          title: dgettext("domain_map", "Works live"),
          text:
            dgettext(
              "domain_map",
              "A new value reaches right away, with no refresh, everyone who has the app open and may see it."
            )
        },
        %{
          icon: "hero-signal",
          title: dgettext("domain_map", "Knows who is there"),
          text:
            dgettext(
              "domain_map",
              "Members who have the same app open can send each other short messages that reach the others at once and are never saved, and the app sees which of them are there right now. That is how a game shows a move while it is being played."
            )
        },
        %{
          icon: "hero-squares-2x2",
          title: dgettext("domain_map", "Sees the other apps"),
          text:
            dgettext(
              "domain_map",
              "It can also read the values of the group's other apps, except those kept under rules, and it writes only to its own."
            )
        },
        %{
          icon: "hero-clipboard-document-check",
          title: dgettext("domain_map", "Collects answers by its own rules"),
          text:
            dgettext(
              "domain_map",
              "An app can keep its <Value>values</Value> under rules its editors set: which <GroupRole>roles</GroupRole> write and which read everything, one answer per person, changing one's own answer, a deadline, anonymous answers and, in a public group, answers from signed-in non-members. Potok also scores a quiz by a key only the editors see, counts the answers for a summary, keeps the files sent with them in two sub-groups of the app's group, and sends a push about each new answer to whoever asks for it. That is how a group becomes a form."
            )
        },
        %{
          icon: "hero-cog-6-tooth",
          title: dgettext("domain_map", "Runs a process"),
          text:
            dgettext(
              "domain_map",
              "A collection's rule can carry the graph of a process, which Potok checks as the app saves it and runs for every new <Value>value</Value>: messages, sub-groups and pushes signed by the process's own <Profile>profile</Profile>, tasks for the people of a role, deadlines and timers. The app lists the <ValueProcess>instances</ValueProcess> of the values its viewer may read, offers a task's decision to whoever holds its role, to be confirmed in Potok's own dialog, and lets its editors take a failed one up again or cancel one. Each move reaches the app live. Of the processes the group's editors draw in Potok, the app sees what waits for its viewer, opens their forms and decisions in Potok's own dialogs, and the Start of one the viewer may start by hand the same way; their drawings stay out of its sight."
            )
        },
        %{
          icon: "hero-newspaper",
          title: dgettext("domain_map", "Reads the groups below it"),
          text:
            dgettext(
              "domain_map",
              "It can list the <Group>groups</Group> under one of its sub-groups, found by name or by id, or under a group right under one, all of them or those of a chosen period, show their descriptions or only the text of their cards, open a single one wherever it stands, find those whose name or text holds a word, and take the viewer to their chat or their page. A link can open it on one of those groups, and its pages can be entries of the browser's history, so Back moves between them inside the app. That is how a group becomes a news feed, with one story in each group, or a site. The groups an app keeps its files in stay out of such lists."
            )
        },
        %{
          icon: "hero-face-smile",
          title: dgettext("domain_map", "Gathers reactions and comments"),
          text:
            dgettext(
              "domain_map",
              "For each <Group>group</Group> below it, it gets the number of messages in its chat and its <GroupReaction>reactions</GroupReaction>. It can add the viewer's reaction and open the sharing of the group's link. That is how a story in a feed gets comments, reactions and a share button."
            )
        },
        %{
          icon: "hero-map",
          title: dgettext("domain_map", "Shows its groups on a map"),
          text:
            dgettext(
              "domain_map",
              "It gets the <Group>groups</Group> right under it that have a place on a map, with the pin each one shows, and whoever may make a sub-group there can add one where they tap. A tap on a pin opens that group's description over the app, where its own app, a form or a poll, works with that group's rights. Among them, groups that cover an area come with their borders, groups that run along a route with their lines and lengths, and each place with the areas it lies in or passes through, so the app draws the areas and routes and shows only the groups inside one area. A map of more than 2000 places gets only what its view shows, which the server gathers into numbered circles as on the root's map, filtered by name and by the pins the groups show. That is how a group becomes a map. The root needs no such app: it has a map of its own. Any app can also take the viewer to the root's map at a point it keeps in its own data, such as a farm or where goods are handed out, with the group's picture on the pin: the group's own place stays as it is."
            )
        },
        %{
          icon: "hero-calendar-days",
          title: dgettext("domain_map", "Keeps events in the calendar"),
          text:
            dgettext(
              "domain_map",
              "It can put <Event>events</Event> in its group's calendar, each under a key of its own, change them and cancel them, with the rights its viewer has in the calendar, and give the viewer a reminder of their own. Its events are never announced in the chat, and it never reaches an event a person added. That is how each round of a joint order gets its deadline, its trip to the producer and its handout, at their places on the map, with a reminder an hour before for those they concern."
            )
        },
        %{
          icon: "hero-folder-plus",
          title: dgettext("domain_map", "Keeps the groups below it"),
          text:
            dgettext(
              "domain_map",
              "For a viewer who may edit its group, an app can make <Group>groups</Group> right under it, change them and take them back, and put them on a map with a pin. A new one opens its chat if the app's group has. It can inherit the members of the app's group, all of them or only those with the roles the app picks. It can also make up to a hundred at once, all or none, each with a key of its own, so that the same list brought in again makes no duplicates: that is how the rows of an open dataset become groups on a map. It can keep groups up to two levels deeper too, under a sub-group it names and under the groups in it that only editors add to, move one between two such groups side by side, refuse a save that started before someone else's, give its groups the app's group's guests and open chat again, and have a draft open by itself at a time its editor picked. That is how one app writes what another shows, a feed gets its editors' desk, and a site its sections and articles."
            )
        },
        %{
          icon: "hero-rectangle-group",
          title: dgettext("domain_map", "Writes with the group's templates"),
          text:
            dgettext(
              "domain_map",
              "For a viewer who may edit its group, an app gets the <GroupTemplate>templates</GroupTemplate> of that group and of the groups above it, each with a picture of how it looks, and has Potok turn what its form holds into a description: the same HTML the group's own page writes with them. It can send pictures and videos for those descriptions too. That is how FeedCreator writes posts with an organization's own templates."
            )
        },
        %{
          icon: "hero-identification",
          title: dgettext("domain_map", "Knows who is looking"),
          text:
            dgettext(
              "domain_map",
              "It gets the viewer's <Profile>profile</Profile> and their <GroupRole>roles</GroupRole> in the group, so it can show different things to different members. Of the profile's <ProfileField>details</ProfileField> and description it gets only what the group's members see, never what the profile keeps for itself."
            )
        },
        %{
          icon: "hero-pencil-square",
          title: dgettext("domain_map", "Changes itself"),
          text:
            dgettext(
              "domain_map",
              "An app can rewrite its own description, when the viewer may edit the group."
            )
        },
        %{
          icon: "hero-eye",
          title: dgettext("domain_map", "Reaches those it is meant for"),
          text:
            dgettext(
              "domain_map",
              "An <GroupAltDescription>alternative description</GroupAltDescription> can be limited to certain <GroupRole>roles</GroupRole>, and it can be the page a group opens on."
            )
        },
        %{
          icon: "hero-moon",
          title: dgettext("domain_map", "Fits in"),
          text:
            dgettext(
              "domain_map",
              "It follows the light or dark theme, and keeps each viewer's settings in their browser."
            )
        },
        %{
          icon: "hero-window",
          title: dgettext("domain_map", "Shows a site from elsewhere"),
          text:
            dgettext(
              "domain_map",
              "A description can show a site from another address, in a frame inside its own. Potok tells that site the viewer's theme and language, so the site can follow them, and passes on only the calls the description lists for it. It remembers the page the reader got to, and a link to the group can open a chapter of the site. That is how a handbook published elsewhere reads as a part of the group."
            )
        },
        %{
          icon: "hero-window",
          title: dgettext("domain_map", "Makes a site"),
          text:
            dgettext(
              "domain_map",
              "An app can be a whole site, as the Site preset's is: its menus, home page, theme and the roles of its editors are its config, which it can open to everyone who sees the app, guests too, while its secret part stays with its editors. Its sections are in one sub-group of the site, which comes with the kind, together with the two groups that keep its pictures and documents, and only editors add to the sections; its pages and articles are <Group>groups</Group> under them, with their own chat for comments, reactions and link cards, written in blocks whose HTML Potok cleans and lets say what each block is. Its editors put documents in them too (PDF, Word, LibreOffice), which anyone who reads the page downloads. A visitor moves between its pages as on any site, Back and Forward included."
            )
        },
        %{
          icon: "hero-bookmark",
          title: dgettext("domain_map", "Remembers for each person"),
          text:
            dgettext(
              "domain_map",
              "An app, or a site in its frame, keeps a <AppProfileEntry>personal memory</AppProfileEntry> for each viewer: how far they read, what they marked. It is the same on every device and only that person reads it, not even the app's editors; a guest's stays in the browser."
            )
        },
        %{
          icon: "hero-chart-bar",
          title: dgettext("domain_map", "Shows the group's polls"),
          text:
            dgettext(
              "domain_map",
              "It reads the <Poll>polls</Poll> of its group as far as their rules show them to the viewer, hears when one changes, and opens Potok's own form and voting over itself."
            )
        },
        %{
          icon: "hero-share",
          title: dgettext("domain_map", "Speaks for itself"),
          text:
            dgettext(
              "domain_map",
              "An app in the default description decides what the card of a shared link says about the group. A link into the app that names a public group it reaches, such as a story of a feed, gets that group's card, marked with the app's name and picture."
            )
        },
        %{
          icon: "hero-globe-alt",
          title: dgettext("domain_map", "Opens to guests"),
          text:
            dgettext(
              "domain_map",
              "Where a public <Group>group</Group> opens its description to guests, its app runs for people without an account too. It then lists the public groups below it and shows the descriptions of those open to guests, maps them and reads public <Poll>polls</Poll>, and a tap on a group opens its text over the app. That is how a feed or a map can be read by anyone with the link."
            )
        }
      ],
      limits_title: dgettext("domain_map", "Where it stops"),
      limits: [
        dgettext(
          "domain_map",
          "An app runs apart from Potok's page, so it gets only what Potok hands it."
        ),
        dgettext(
          "domain_map",
          "A site inside an app gets the theme, the language and the calls its description lists, and no more. Potok cannot tell which page stands in that frame, so the list holds for whatever opens there."
        ),
        dgettext("domain_map", "The server checks every call again, whatever the app asks for."),
        dgettext(
          "domain_map",
          "What an app keeps for one person, nobody else reads, not even its editors."
        ),
        dgettext(
          "domain_map",
          "Members read and save values, and so do signed-in non-members where an app's rules open that to them in a public group. Rules can narrow it further, and the number of saves is limited."
        ),
        dgettext(
          "domain_map",
          "A guest saves, reacts and votes in nothing. Of an app's values it gets only the settings and counts that public rules show everyone."
        ),
        dgettext(
          "domain_map",
          "Potok checks who answers, when, how many times and how much, not what an answer says."
        ),
        dgettext(
          "domain_map",
          "What Potok hands it, an app can send on: its code is written by whoever edits its group, and Potok does not check where it goes."
        ),
        dgettext(
          "domain_map",
          "Below its group it sees only what the viewer sees, and no further than two levels under a direct sub-group. An app that is not Potok's own gets a closed group there only when everyone who may edit the app sees it too."
        ),
        dgettext(
          "domain_map",
          "It writes to groups only for a viewer who may edit its own group, no further than three levels below it, and it neither deletes a group nor makes one an app."
        ),
        dgettext(
          "domain_map",
          "A reaction is the exception: an app adds it for any viewer who may react, only to a group below it, and the viewer can take it back."
        ),
        dgettext(
          "domain_map",
          "It does not vote and does not change a poll: a vote can be final, so that takes place on Potok's own page."
        ),
        dgettext(
          "domain_map",
          "In the calendar it reaches only the events it keeps under its own keys, with the viewer's rights there, and of the reminders it sets only the viewer's own."
        ),
        dgettext(
          "domain_map",
          "The data of an app goes with its description, and it can be deleted from the group's settings."
        )
      ]
    }
  end

  def mechanisms_title, do: dgettext("domain_map", "What holds the domain together")

  def mechanisms do
    [
      %{
        title:
          dgettext(
            "domain_map",
            "The account is the identity, the profile is the face in a group"
          ),
        text:
          dgettext(
            "domain_map",
            "<Account>The account</Account> is the identity: an email and a password. Everything in groups is done by a <Profile>profile</Profile>. One account can have several profiles, say a business, a private and a club one. The code does not tell them apart by purpose, only unique from shared. A shared profile is used by every account that accepts a <ProfileInvitation>profile invitation</ProfileInvitation>."
          )
      },
      %{
        title: dgettext("domain_map", "Each detail of a profile has its own audience"),
        text:
          dgettext(
            "domain_map",
            "A <Profile>profile</Profile> may tell its first and last name, occupation, place, phone, contact email and links, each a <ProfileField>detail</ProfileField> of its own, and its description. Each says who sees it: only the accounts that hold the profile, members of the <Group>groups</Group> it picks, anyone who is in a group with it, or anyone signed in. A group counts when both are its members, inherited too, except the root, where everyone is, direct conversations, which anyone may open, threads and an app's records. A picked group the profile leaves stops counting. A profile's card shows each viewer only what is theirs to see, and whoever the profile invites into a group, or whoever decides its request to join one, sees it as a member of that group would. Details are read on their own, never with the profile, and go with a deleted account."
          )
      },
      %{
        title: dgettext("domain_map", "Who can find a profile"),
        text:
          dgettext(
            "domain_map",
            "A <Profile>profile</Profile> chooses who may find it: everyone signed in, also among the suggestions when inviting and in a <Tag>tag</Tag>'s list; whoever knows its exact username or is in a <Group>group</Group> with it, as every profile starts; or only whoever is in a group with it, while anyone else invites it by email. The suggestions offer only people the inviter shares a group with and profiles open to everyone, never one <GroupBlock>blocked</GroupBlock> in the group. A hidden name answers as one nobody has, a link that carries only an id opens a direct conversation only with a profile open to everyone or one already talked to, and looking names up counts against the account's limit. The address of a profile's picture is signed, so an id alone shows no one's. On a group's page the group decides instead: whoever it shows there opens."
          )
      },
      %{
        title: dgettext("domain_map", "What a profile did, only the profile reads"),
        text:
          dgettext(
            "domain_map",
            "A <Profile>profile</Profile> reads on one page what it did over all its <Group>groups</Group>, the newest first: its <Value>values</Value> in chats, its reactions and those others put on its values, one row for a value, its <PollBallot>ballots</PollBallot> and <Poll>polls</Poll>, <Event>events</Event> and its answers to them, groups it made, joined or left, records it wrote into apps, what it did in <AppProcess>processes</AppProcess>, requests it decided, <GroupNotice>notices</GroupNotice>, <GroupFollow>followings</GroupFollow> and <Tag>tags</Tag>. Nothing is kept for it: the page reads the things themselves by the rights the profile has now, so what is deleted is gone from it, and what is in a group it does not read any more is left out until it is back. Every account that holds a shared profile reads all of it, except a ballot another holder gave as themself. Of a secret poll it says only that the profile voted, and of records how many there are, never what they hold. A run of a process counts when the profile started it by hand, decided in it or filled in its form, not when its message or record set it off."
          )
      },
      %{
        title: dgettext("domain_map", "A deleted account leaves what was written"),
        text:
          dgettext(
            "domain_map",
            "Its person deletes <Account>an account</Account>, in the settings or by a link sent to its address. A <Profile>profile</Profile> only that account used stays as a deleted one, with no name, picture, description or details of theirs, and is left out wherever people are listed, mentioned or invited. Its <Value>values</Value>, <ValueAttachment>files</ValueAttachment>, <Poll>polls</Poll> and <Event>events</Event> stay in the groups, while its <GroupMembership>memberships</GroupMembership>, reactions, <GroupFollow>followings</GroupFollow>, <Tag>tags</Tag>, <ScheduledValue>scheduled messages</ScheduledValue> and invitations go. A profile other accounts share stays theirs. A <Group>group</Group> where it is the only admin among people waits until someone else is made one, and one where it is alone goes with it. An account opened by an invitation nobody took up goes after 90 days."
          )
      },
      %{
        title: dgettext("domain_map", "A thread is an ordinary group"),
        text:
          dgettext(
            "domain_map",
            "A <Group>group</Group> opened from a <Value>value</Value> is a thread. One value has at most one thread. A thread inherits from its group only those who take part in it: whoever opened it, the author of its value, and a member of the group who opens it, writes in it or is mentioned in it. They hold the roles they hold in the group and leave with it. There is one root, with no parent and no creator. All other groups have both, even direct conversations, which sit right under the root."
          )
      },
      %{
        title: dgettext("domain_map", "What deleting a group takes"),
        text:
          dgettext(
            "domain_map",
            "Only an admin of a <Group>group</Group> deletes it, and never the root. Its <Value>values</Value> and <ValueAttachment>files</ValueAttachment> go with it, and so do its parts: the threads of its values, the records its apps made and the groups they keep their files in. Its sub-groups go only when the admin asks for them too and is an admin in every one of them; one where they are none keeps the whole tree. The groups go one by one, the deepest first, so a deletion that stops on the way leaves a smaller tree that is whole. <GroupShortcut>Shortcuts</GroupShortcut> to them in other groups go, cards of links to them stop showing, an <Event>event</Event> of another group held at one of them keeps only the name of its place, and the runs of other groups that call a public <AppProcess>process</AppProcess> among them fail. Their <GroupChange>history</GroupChange> goes with them, and the group above keeps a line that a public sub-group went."
          )
      },
      %{
        title: dgettext("domain_map", "How permissions come about"),
        text:
          dgettext(
            "domain_map",
            "The group's <GroupManifest>manifest</GroupManifest> applies or, if it has none, that of its nearest ancestor. Every member has `everyone`, so that <GroupRole>role</GroupRole> is not stored, and `admin` has everything. With the other roles a permission holds when at least one allows it and none denies it. `everyone` can only allow. A <GroupReaction>reaction to a group</GroupReaction> also reaches past the members: while `everyone` may react, so may a signed-in profile that is not a member of a public group, unless it is <GroupBlock>blocked</GroupBlock> there."
          )
      },
      %{
        title: dgettext("domain_map", "A poll carries its own rules"),
        text:
          dgettext(
            "domain_map",
            "A <Poll>poll</Poll> names the <GroupRole>roles</GroupRole> that vote, that see the results and that see the details, and the organizer and those who manage polls always see them. Once a <PollBallot>ballot</PollBallot> is in, what voters saw no longer changes, except the deadline, and in a decision that changes roles not even that. One account gives one vote, whichever of its profiles it uses. The poll says whether unique profiles vote, and whether a profile several accounts share votes on its own, once for all of them, or each of its holders votes through it as themself, counted on their own account, or it does not vote; somebody always does. A secret poll keeps no answers on its ballots, only the count of each <PollOption>answer</PollOption> grows, so neither the group's admins nor an app can see who voted for what. No counts show before its end, and a finished one is not opened again. A public poll also takes the votes of signed-in non-members of a public group. Deleting the <Value>value</Value> that carries a poll deletes the poll."
          )
      },
      %{
        title: dgettext("domain_map", "A decision of a poll can give and take roles"),
        text:
          dgettext(
            "domain_map",
            "A <Poll>poll</Poll> may say what its decision changes: it gives a member a <GroupRole>role</GroupRole>, takes it, elects one of its candidates to it, ends the election of admins, or admits someone who asked to join. Voters read it before they vote. Such a poll is put to every member who may vote, as it says for unique and shared profiles, takes one answer, is decided by a majority with a quorum and ends at its deadline, not before; it is not opened again, and once it has a vote neither it nor its <Value>value</Value> is deleted. As it closes the decision is carried out in the same step, and the poll keeps what came of it. A <GroupMemberRole>member role</GroupMemberRole> it gave keeps the poll. A role held through the parent is not taken, and a group never loses its last admin this way either. In a group run by its founders only an admin puts such a decision to a vote; in a group that elects its admins anyone who may start a poll does. A drawn process puts one to the vote with the step that raises a poll: the decision carries the role over, as the process holds no more than `everyone`, and where the founders run the group its owner must be an admin. A run whose poll is deleted stops there, for an editor to take up again, which puts it anew; one that is cancelled ends a poll that only asks, while a decision on a role goes on to its deadline. A request raises such a poll by the rule written down beforehand, in the name of whoever asked, and it is never deleted."
          )
      },
      %{
        title: dgettext("domain_map", "A group may elect its admins"),
        text:
          dgettext(
            "domain_map",
            "A <Group>group</Group> that elects its admins gives and takes `admin` only by decisions of <Poll>polls</Poll>: nobody assigns it by hand, and only a decision removes an admin from the group, though an admin may leave of their own accord. An admin switches it on, and the admins it has stay for the time being, until a decision takes the role from them or an election puts its winner in their place in the same step; an election does that only when it says so, as one called from the list of members does. Only a decision switches it off, or an elected admin could stay for good. An admin inherited from the parent stays an admin. The root, direct conversations and threads do not elect their admins."
          )
      },
      %{
        title: dgettext("domain_map", "Every member sees who may do what"),
        text:
          dgettext(
            "domain_map",
            "The access overview of a <Group>group</Group> tells every member what each <GroupRole>role</GroupRole> of the <GroupManifest>manifest</GroupManifest> lets one do there, and why, also for roles picked together, where a denial wins over what another role allows; and what someone outside a public group, a blocked profile or a guest may. It asks the same rules the group's page does, so it cannot say anything the page does not do. It counts who holds the permissions that act on others from the <GroupMemberRole>roles</GroupMemberRole> people hold, and lists the rules of the things the member sees: <GroupAltDescription>alternative descriptions</GroupAltDescription>, <Poll>polls</Poll>, the collections of apps and the processes. Someone outside a public group sees only what they may do there and how one comes in, with no names. An admin can also open the group's page as the roles picked would see it, as a preview in which nothing changes."
          )
      },
      %{
        title: dgettext("domain_map", "Every change of access stays on record"),
        text:
          dgettext(
            "domain_map",
            "Each <GroupMemberRole>role</GroupMemberRole> given or taken, by an admin, a decision of a <Poll>poll</Poll> or an approved request, each change of a <GroupRole>role</GroupRole> of the statute or of its permissions, a <GroupManifest>manifest</GroupManifest> made or dropped, each setting of a <Group>group</Group> that lets people in, who sees an <GroupAltDescription>alternative description</GroupAltDescription>, and each member admitted, removed, blocked or gone of their own accord, with the roles they held, is written as a <GroupAccessChange>change of access</GroupAccessChange>, in the same step as the change, with who did it. What follows from these by itself, such as members coming into an inheriting sub-group, is not written, nor are invitations. Every member of the group reads the changes, and a <GroupBlock>block</GroupBlock> only those who may remove members."
          )
      },
      %{
        title: dgettext("domain_map", "Every change in a group stays on record"),
        text:
          dgettext(
            "domain_map",
            "The database itself writes a <GroupChange>change in a group</GroupChange> for each thing a <Group>group</Group> keeps that is made, changed or deleted: its own description and settings, <GroupAltDescription>alternative descriptions</GroupAltDescription>, <GroupTemplate>templates</GroupTemplate>, the records of its apps, drawn <AppProcess>processes</AppProcess>, <GroupEntity>entities</GroupEntity> and <GroupField>fields</GroupField>, <Poll>polls</Poll>, <Event>events</Event> and <GroupShortcut>shortcuts</GroupShortcut>, with what it was before, in the same step, whichever way the change came. Who did it and why, a decision of a poll, a step of a process or a deadline, the app adds. Of a <Value>value</Value> in the chat, a <ValueReaction>reaction</ValueReaction> and a <GroupNotice>notice</GroupNotice> only the fact stays: who changed or deleted it and when, never the text or the emoji. A <PollBallot>ballot</PollBallot>, the number of votes and the secret part of an app's config are never written, nor is a group's picture, and the author of an anonymous record stays one. Changes one person makes to the same description, process or config within five minutes are one change. Members read it by the rules of the thing today and by those of that time: whoever did not see an alternative description then does not see what it was. Whoever may make a change may also put back what it took away, a deleted description with the records of its app too, and that is a change of its own. Of one thing the last 200 old versions are kept, and an admin may empty them earlier, so that only the fact stays. Each <ValueProcess>run of a process</ValueProcess> leaves its <RunEvent>steps</RunEvent> as well, which those who edit the group read whole and others where they had a part. Direct conversations keep no history. It starts with the first change after it was introduced, and goes with the group."
          )
      },
      %{
        title: dgettext("domain_map", "How a role is had"),
        text:
          dgettext(
            "domain_map",
            "Each <GroupRole>role</GroupRole> of a statute says how it is had: nobody asks for it, whoever manages requests gives or refuses it, the same or they put it to a vote, or every request goes to a vote, whose rules the role writes down beforehand. Whoever asks reads that before sending. A member asks with a <GroupRoleRequest>request for roles</GroupRoleRequest>, which holds only what still waits; one asking to join names the roles in the <GroupJoinRequest>join request</GroupJoinRequest>, and what is left of them on admission waits as the new member's request. A role that goes to a vote raises a poll that gives it, in the name of whoever asked. Admin is given on request only by an admin, and only by a vote where the group elects its admins. Each part decided stays as a <GroupRequestDecision>decision on a request</GroupRequestDecision>, with who decided and why, and after a refusal or a vote that did not carry, the same request waits seven days."
          )
      },
      %{
        title: dgettext("domain_map", "A group sends notices to those who follow it"),
        text:
          dgettext(
            "domain_map",
            "A profile can follow a <Group>group</Group> it sees, a public one without being a member: that is a <GroupFollow>following</GroupFollow>. The root, direct conversations and threads are not followed. Whoever holds the permission to send notices sends a <GroupNotice>notice</GroupNotice>, and `admin` holds it as it holds every permission. The notice is written as a <GroupNoticeReceipt>received notice</GroupNoticeReceipt> for every follower who sees the group at that moment, never for its author, so it stays after unfollowing, and a later follower finds the older ones on the group's page. Unread received notices make their own counter, apart from unread messages, and opening the list of notices or the group's notices reads them. A push goes out while both the following and the profile allow it. Deleting a notice takes it from everyone who received it. The preview of a notice's first link comes a moment after it is sent, and whoever may delete the notice may remove the preview, for everyone. At the root, the groups a profile follows stay on its lists and on the map of groups while the other public groups are hidden, and its sub-groups can be narrowed to them."
          )
      },
      %{
        title: dgettext("domain_map", "A public group can open its chat"),
        text:
          dgettext(
            "domain_map",
            "While a <Group>group</Group> is public, its chat can reach past the members. A signed-in profile that is not a member then reads its <Value>values</Value> and files, and writes and reacts as far as `everyone` may. It sends no files, opens no threads and has a limit on how much it writes. Its message pushes only to those it mentions or answers, and a reply reaches it the same way. A <GroupBlock>block</GroupBlock> stops one profile from writing and reacting there, asking to join or being invited. A member answers to their roles, so blocking one also removes them from the group."
          )
      },
      %{
        title:
          dgettext(
            "domain_map",
            "A block closes a direct conversation, a report goes to the admins"
          ),
        text:
          dgettext(
            "domain_map",
            "A <Profile>profile</Profile> may block another one: a <ProfileBlock>profile block</ProfileBlock>. While either of the two has blocked the other, both stay members of their direct conversation and read what was written, but hold no permission there, so nobody writes, reacts or edits, and neither opens a new one. Only the one who blocked lifts it, from the card of the other profile or from the conversation itself. Whoever reads a chat may report a <Value>value</Value> someone else wrote: a <ValueReport>report</ValueReport>, once, with a reason. It goes to those who hold `admin` in the <Group>group</Group>; for a thread, in the group it hangs from, and when a group has no admin, in the nearest one above it that has. They get a push and find it under Requests, and they delete the value, also in a thread where they hold no role, or dismiss the report. The reporter may send it to Potok's system administrators too, and it goes to them anyway when no group up the chain has an admin; they see the value and the reason, never who reported it, and each side dismisses it only for itself. A direct conversation has no reports: its member blocks instead. Neither is written in a group's history, and a deleted account takes its blocks and reports along."
          )
      },
      %{
        title: dgettext("domain_map", "A system administrator's measure is public"),
        text:
          dgettext(
            "domain_map",
            "Potok's system administrators are named by the emails of their <Account>accounts</Account> on the server; nothing in the app makes one. They resolve the <ValueReport>reports</ValueReport> sent to them and take the measures of the Terms: they remove a <Value>value</Value>, or a <Group>group</Group> with everything below it, or suspend the accounts that hold a <Profile>profile</Profile>, for some days or for good, which ends their sessions and forgets their devices. Each is a <Measure>measure</Measure> that names its rule, with a note that goes by email to the people it concerns. Every account reads the log, without the note, the message or the suspended person, and the name of a private group never shows there. They act as their own profile, which the group's history names, and they open no private group: one is reached only through a report from it."
          )
      },
      %{
        title: dgettext("domain_map", "A public group can open its description to guests"),
        text:
          dgettext(
            "domain_map",
            "Anyone with the link of a public <Group>group</Group> sees its name, its picture and a piece of its description, without an account. Whoever may edit the group can open the whole description to such guests, and then each <GroupAltDescription>alternative description</GroupAltDescription> marked for them goes along; one that only some <GroupRole>roles</GroupRole> see never does. A description that is an app runs for guests too, and only reads: the public groups below it, the descriptions of those open to guests, a map of them, public <Poll>polls</Poll> and what public rules show. The chat, the members and who reacted stay behind the login, and search engines do not list the page. A group that stops being public closes it, and keeps the choice for when it opens again."
          )
      },
      %{
        title: dgettext("domain_map", "Unread is measured from one marker"),
        text:
          dgettext(
            "domain_map",
            "A <GroupValueRead>read marker</GroupValueRead> holds, for one profile in one group, the last <Value>value</Value> it has read, and everything newer is unread. Only members have one, and a chat opened while still empty gets one too. Whoever joins, by an invitation, a request or through the parent, gets it at the newest value, so the history is there to read but not counted. Opening the chat moves the marker to the newest value, and the line that shows where the unread values begin stands where the marker was before. A group counts at most 100 unread values, shown as 99+, and every sum above it adds what its groups counted. A group's newest value shows in the lists only to its members, as only their pages hear of new values. The sub-groups can be narrowed to those with something new at or below them: unread values outside silenced groups, what waits for the profile in a process, the requests it decides and the notices it has not read. A search of the chat finds what the chat shows: a member's also takes the group's threads, and someone reading an open chat from outside does not find announcements of events that are not public."
          )
      },
      %{
        title: dgettext("domain_map", "A member can silence a group"),
        text:
          dgettext(
            "domain_map",
            "A <GroupMembership>membership</GroupMembership> remembers until when its member silenced the group: an hour, eight hours, a week or until they turn it on again. Until then nothing that goes to everyone reaches them as a push: new values, polls, events, an app's notices, a process's push to everyone. What is meant for them still does: a mention, an answer to their value, a reaction, a process asking them or their role. The group's unread values leave the home badge and the sums of the groups above it, while its own row still shows them, in grey. The threads of a silenced group are silent too."
          )
      },
      %{
        title: dgettext("domain_map", "A message can go out later"),
        text:
          dgettext(
            "domain_map",
            "A member writes a message and picks when it goes out, up to a year ahead. Until then it is a <ScheduledValue>scheduled message</ScheduledValue>: only those who use its <Profile>profile</Profile> see it, change it or delete it, and its files already wait in storage. At its time it becomes a <Value>value</Value> like any other, in the transaction that takes it from what waits, so it goes out once. Who may write, whom it mentions and which processes it starts are decided then, not when it was written: without the right to write it waits for its author, with the reason, and whoever leaves the group takes theirs along. One that would be more than an hour late, as nothing was running, waits for its author too. It moves the author's <GroupValueRead>read marker</GroupValueRead> only when nothing else is unread, as the author may not be looking. Whoever writes in an open chat without being a member cannot schedule."
          )
      },
      %{
        title: dgettext("domain_map", "A group pushes once until it is read"),
        text:
          dgettext(
            "domain_map",
            "A <GroupMembership>membership</GroupMembership> also remembers the last of the group's <Value>values</Value> its member got a push for, and when. The next value of the group pushes them again only once they have read up to that one, or five minutes later. Picking the members and marking them is one statement, so values posted at the same moment still make one push. A mention and an answer to their value always go out and leave the mark as it was. A thread waits on its own, with its own memberships. Polls, events, reminders, notices, reactions and a process's pushes are not held back. The messages of a group share one notification on a device, the newest replacing the one before, and once the member reads the group or writes in it on any page, its notifications leave every device where Potok is open."
          )
      },
      %{
        title: dgettext("domain_map", "Members are inherited down the tree"),
        text:
          dgettext(
            "domain_map",
            "A group can inherit members: it then holds all the members of its parent and their roles. Those rows in <GroupMembership>memberships</GroupMembership> and <GroupMemberRole>member roles</GroupMemberRole> are marked as inherited and leave with the membership in the parent. Members added in the group itself stay. When a group stops inheriting, the inherited rows become its own and nobody falls out. The exception is an app withdrawing a group: the inherited members then leave and the direct ones stay. It can also take in only the parent's members who hold one of the <GroupRole>roles</GroupRole> it picks: they come with all their roles from there and leave when they lose the last of the picked ones, while a member added in the group itself loses only what came from the parent. When the pick narrows, those who no longer fit leave, except whoever narrowed it. A role deleted in the parent leaves the pick, and a pick left empty stops the inheriting instead of taking everyone in."
          )
      },
      %{
        title: dgettext("domain_map", "A shortcut shows a group in one more place"),
        text:
          dgettext(
            "domain_map",
            "A <GroupShortcut>shortcut</GroupShortcut> puts a <Group>group</Group> that stands deeper in the tree among the sub-groups of another group, the root as well, and a tap opens it where it stands. Whoever may make sub-groups there places one to a group they see, and it shows only to those who see that group, by the same rule as the other sub-groups. The row shows the group itself, with its newest value and what is unread in it, but the counts above it hold that unread once, where the group stands. It never leads to the root, a thread, a direct conversation or an app's record, nor to a group already standing there. Its author or an admin of the group it stands in removes it, which leaves the group as it is. Apps do not see shortcuts among the sub-groups."
          )
      },
      %{
        title: dgettext("domain_map", "The column of your groups is a tree"),
        text:
          dgettext(
            "domain_map",
            "Beside a group's page, a wide screen shows the profile's groups as a tree: its <GroupMembership>memberships</GroupMembership>, the public groups it <GroupFollow>follows</GroupFollow> and the <Group>groups</Group> on the way to them, without threads or the records apps keep as groups; direct conversations stand in a list of their own below it. A closed folder counts everything unread below it, an open one only what its open sub-groups do not show, so every unread value can be followed down to its group. Above the tree stand the <PinnedGroup>pinned groups</PinnedGroup>: up to 20 groups the profile sees, never the root or a direct conversation, in the order it puts them in. Nobody else sees them, and a group it no longer sees drops out of the list. A narrower screen opens the same tree in a panel from a button in the group's header, and the pinned groups also stand at the top of the root's list of groups."
          )
      },
      %{
        title: dgettext("domain_map", "A preset starts a group, and its kind can change"),
        text:
          dgettext(
            "domain_map",
            "A new <Group>group</Group> can start from a preset: chat, folder, feed, polls, form, map, ordering, budget, site, page, projects or flyers. A preset sets what any group can have, so all of it can be changed later. The group also starts with its kind's icon as its picture, its own from then on. The group keeps only the preset's name: its avatar shows that kind while the group still fits it, and the list of sub-groups can be narrowed to one kind. A feed is two groups, one with the Feed app and one below it with FeedCreator, and each keeps its own copy of its app: a new version reaches an older group when someone who edits it refreshes the app in its description, Potok replacing only a copy it knows for one of its own builds, and the app's data stay. A group for polls, a form, a map, a group for ordering, a budget, a site, a board of projects and flyers keep a copy of their app the same way, a form gets its two groups for files only once it needs them, and a site comes with a sub-group for its sections, which it makes there on its editors' first visit. The root offers no map, as it has one of its own. Whoever edits a group can give it another kind later: the new kind brings its description, the page the group opens on, and its picture while the group still has the old kind's or none. An app that would be overwritten, or a text an app takes the place of, goes to an <GroupAltDescription>alternative description</GroupAltDescription> that only those who edit the group see, with everything its app kept, so the new app starts empty and the old one can come back as the default. A feed that becomes something else keeps the sub-group with its posts, and takes it back when it becomes a feed again; a site does the same with the sub-group of its sections. Only the root, direct conversations, threads and the groups an app keeps for itself have no kind to change."
          )
      },
      %{
        title: dgettext("domain_map", "A site keeps sections, and drafts its editors share"),
        text:
          dgettext(
            "domain_map",
            "A site's sections are <Group>groups</Group> in a sub-group of the site that comes with its kind, takes its members and uses its <GroupManifest>manifest</GroupManifest> as it is, so a role made in the site later counts there too. The sections are made so that only the editors add to them: in a <GroupManifest>manifest</GroupManifest> of the section's own, All members lose the permission to make sub-groups and every <GroupRole>role</GroupRole> that may edit the group gets it, so an editor who is no admin can still write there. A role added above later reaches a section only when an admin adds it there too. An article is a group under a section. As a draft it is private and inherits only the members who hold the editors' roles, so every editor sees it and nobody else; a group that is private and inherits only by roles counts as unpublished, so it gets its date of publication only when it opens to everyone it may reach, and loses it when it turns back. Its editor can move it to another section of the same site, and the history of both sections tells of it, naming the other one only to whoever sees it."
          )
      },
      %{
        title: dgettext("domain_map", "A draft can open at a set time"),
        text:
          dgettext(
            "domain_map",
            "Whoever may edit a draft <Group>group</Group> can give it a time, up to a year ahead, and say whether it then turns public or takes all the members of the group above: a <ScheduledPublication>scheduled publication</ScheduledPublication>. At that time it opens as if its editor opened it then, in their name, so the history shows them, and one who may no longer edit it opens nothing and leaves the reason for the editors. A time that passed while nothing ran still opens it. Publishing it by hand, closing it again or giving it a new time replaces the old one, and a deleted account takes its schedules along."
          )
      },
      %{
        title: dgettext("domain_map", "A group can stand on a map"),
        text:
          dgettext(
            "domain_map",
            "A <Group>group</Group> can have a place: both coordinates or neither, set by whoever may edit it, with a pin picked from a list or the one of its kind, and a picked pin keeps the kind's mark in its corner, as the group's picture does. A map app shows the places of the groups right under its own, each to whoever sees that group. A group added from the map is an ordinary sub-group, made by whoever may make one there. The map's pictures come through Potok, so the map service does not see who is looking. The root has no map app but a map of its own: the places of every group the viewer sees, at any depth, which the server gathers into numbered circles where they stand close, narrowed by the filters of the sub-groups, by the pins the groups show and by when a group appeared or was last written in, at any time until the viewer picks a time frame. A search by a group's name, there and among the sub-groups, takes no notice of diacritics or of a name written in Latin or Cyrillic."
          )
      },
      %{
        title: dgettext("domain_map", "Records stay on their own map"),
        text:
          dgettext(
            "domain_map",
            "A <Group>group</Group> an app made with a key of its own is a record, such as one row of an open dataset brought in with thousands of others. The key is set once and is unique under its parent, so bringing the same list in again makes no duplicates. A record is an ordinary group, seen by whoever may see it, but it stands only on its own map: the root's map and the place picker of events leave records out, and the unread counts of the profile that brought them in do not follow them. Pages hear of a hundred records made at once as of one change."
          )
      },
      %{
        title: dgettext("domain_map", "A place can be an area"),
        text:
          dgettext(
            "domain_map",
            "A <Group>group</Group>'s place can be an area instead of a point, as a local community covers its streets: a border drawn on the map or brought from a GeoJSON file, set by whoever may edit the group. The area keeps a pin, which the server puts inside it by itself. An area holds a group when it holds that group's pin, so every place shows the areas around it, smallest first, and an area inside a bigger one lies in it too. Each viewer sees only the areas of the groups they see. On the root's map an area is only the shape of its group: the filters keep it or leave it out like any group, and once it is wide enough it also shows its border, under the pins. An area that holds others whose borders show inside it gets a wide soft band under every border, so its own border shows where theirs lie on it. A tap on the map lists the areas there, and a filter keeps only the groups inside chosen areas, which stay outlined."
          )
      },
      %{
        title: dgettext("domain_map", "A place can be a route"),
        text:
          dgettext(
            "domain_map",
            "A <Group>group</Group>'s place can also be a route, as a walk, a race, a march or a bike path runs: a line drawn on the map or brought from a GPX, KML or GeoJSON file, set by whoever may edit the group. A place is a point, an area or a route, never an area and a route at once. The route keeps its pin at its start, where people meet, which the server puts there by itself, and the map marks its end with a ring. A route lies in every area it passes through, not only in the one it starts in, so its page lists those areas and the filter by area keeps it. On the root's map a route is only the shape of its group, as an area is: the filters keep it or leave it out, and once it is wide enough its line is drawn over the areas, under the pins, in a layer of its own; a tap on the line opens the group, and a link to the map can show one route, whatever the filters."
          )
      },
      %{
        title: dgettext("domain_map", "A group's description can be an app"),
        text:
          dgettext(
            "domain_map",
            "The default description and every <GroupAltDescription>alternative description</GroupAltDescription> can be an app. Its data are <Value>values</Value> marked as data, and each of them knows which app it belongs to and which of the app's collections holds it. A composite key holds them in the same group, and deleting an alternative description deletes its data too. When an alternative description becomes the default, each app takes along what it keeps: its data, its processes, its personal memory and the files sent with its values."
          )
      },
      %{
        title: dgettext("domain_map", "An app's data carry their own rules"),
        text:
          dgettext(
            "domain_map",
            "An app's settings are one <Value>value</Value> of its own: the app's data, a secret part only its editors read, and the rules of its other collections, which Potok holds to on every call. A rule names the <GroupRole>roles</GroupRole> that write and those that read everything; everyone else reads only what they wrote, and those who may edit the group always read all. A collection without a rule is closed the same way. One answer per person counts one account once, as a poll does. An answer written while its collection was anonymous never shows its author to anyone but the author, though its time shows, and whoever rewrites the app's code could still get around it. Files sent with answers are values with a <ValueAttachment>file</ValueAttachment> in two sub-groups of the app's group: a closed one, whose members alone open them, and one that inherits the members. Whoever sent a file can always open it."
          )
      },
      %{
        title: dgettext("domain_map", "A link to a form shows its card to whoever may open it"),
        text:
          dgettext(
            "domain_map",
            "A link to a form in a <Value>value</Value> gets a card with the form's own title and subtitle, read from its settings when the value is posted. The page asks for each reader whether they may open the form: its members may, and everyone may when the form takes non-members in a public <Group>group</Group>. The others see the card a guest would get, when the group is public, and otherwise only the link. A <GroupNotice>notice</GroupNotice> reaches followers nobody asks about, so it carries only a card anyone may see."
          )
      },
      %{
        title: dgettext("domain_map", "A link to a message shows it to whoever may read it"),
        text:
          dgettext(
            "domain_map",
            "A link to a chat message in a <Value>value</Value> keeps only which message it names, never its text, author or files, so a private message is never copied into another <Group>group</Group>. The page reads the message for each reader as it is now. A member of its group reads it, and so does anyone in an open chat, but for the announcement of an event that is not public. A member of the group a thread was opened in reads the thread's messages too, without their pictures until opening the thread takes them in. An edit shows on the next load, and a deleted message leaves no card. The others see the card a guest would get of a public group, or only the link. Only a chat does this: a <GroupNotice>notice</GroupNotice> shows such a link as before."
          )
      },
      %{
        title: dgettext("domain_map", "An app's process signs with a profile of its own"),
        text:
          dgettext(
            "domain_map",
            "Every <Value>value</Value> and every <Group>group</Group> but the root has a creator, so what an app's process does is signed by a <Profile>profile</Profile> of its own, which belongs to no <Account>account</Account>. It comes with the rule that gives a collection of the app a process, as an <AppProcess>app process</AppProcess> owned by the editor who saved that rule, and it joins the app's group with what `everyone` may do there. Nobody logs in as it or picks it, nobody mentions or invites it or opens a direct conversation with it, it is not counted among the members, and groups that inherit members do not take it in. Removing the rule makes the process inactive and takes it out of the group, and its values keep their author. It writes only in the app's group and in the sub-groups it made itself, as far as its permissions there go. In a sub-group it makes it is a plain member, and people are the admins: its owner, while the owner still edits the app, and whoever set the process going. It pushes to the people of a role only with the right to mention roles. In the app's group nobody removes or blocks it, as its rule takes it in and out; in the sub-groups it makes, people may."
          )
      },
      %{
        title: dgettext("domain_map", "A value sets an app's process going"),
        text:
          dgettext(
            "domain_map",
            "When a <Value>value</Value> comes to a collection whose process has a graph, a <ValueProcess>process instance</ValueProcess> starts in the same transaction, with a copy of the graph, so changing the rule later leaves it as it was. Each element runs in a transaction of its own together with the instance's move to the next, so what it writes happens once. The instance waits on a task until someone holding the task's role picks an outcome or the deadline passes, and on a timer until it is due; a scheduler on every server takes forward those whose time has come. An action that fails leaves the instance failed where it stopped, for an editor to take up again, and removing the rule cancels the instances that run or wait. A month after an instance ends, done or cancelled, it keeps its status and log but not the copy of the graph, its variables or what it started from; a failed one keeps everything, for a retry. Nobody learns from a process who wrote an anonymous value."
          )
      },
      %{
        title: dgettext("domain_map", "Editors can draw a process in Potok"),
        text:
          dgettext(
            "domain_map",
            "Besides the process an app writes into its rules, the editors of a group can draw processes of their own in Potok, as <AppProcess>app processes</AppProcess> that keep their graph outside any app's settings. One starts on a new value of a collection of an app, on a member's chat message holding one of its words, in which its regular expression finds something, or mentioning its role, on a sub-group made one at a time (not a record, a thread or what a process makes), whose name may have to fit a regular expression, on a schedule, when someone holding its role starts it by hand with a title and a text, when another process drawn in the group calls it, or on a signal one sends. An app replaces its settings whole when it saves them, so it could never keep a drawing safe; this way it neither sees nor overwrites them, and its own process runs beside them. A drawing is kept only when an instance could finish it, with roles the group has, and starts switched off. What its texts and conditions say are expressions over the names it has, such as what set it going and what a decision ended with, checked when it is kept, so a drawing that names what is not there is refused. What each named group of a message's regular expression caught becomes a field of what set the process going, and expressions may match, extract and replace by a regular expression written in them as a text, never by one a run comes to hold. Each reads the text as written, in any letter case, is at most 300 characters long and reads the first 10,000 characters of a text; one that would work too long is stopped by the work it has done, so on a message it starts nothing and in a step the instance fails. One kept before expressions is turned into them when its editor opens it, and an instance reads the language of the graph it started with. A drawing may also declare variables, each with the type of what it holds, a plain one or an <GroupEntity>entity</GroupEntity> of the group: a step sets one to what an expression gives, every instance keeps its own, and the drawing is kept with the entities as they were then, so an instance under way reads them the same after one changes. A step may also go through a list an item at a time, with steps of its own for each: it reads the list once, on its way in, at most 200 items, and hands each to those steps by a name. So that a drawing that runs in a circle stops, an instance takes at most 25 steps in a row without waiting, counted anew for each item, and 5,000 in its life; after 100 it gives way to the others, and the steps that write outside it (a message, a sub-group, a push, a field of the group, a signal, a call) are 60 a minute for a process at most. Switched on, its profile joins the group and each of these starts a <ValueProcess>process instance</ValueProcess> of it; a change applies to the instances that start after it, and switching it off cancels those that run or wait. The app knows nothing of their tasks, so the people of a task's role finish them on the group's Processes tab, where they see a <Value>value</Value> only as far as they may read it. Deleting the app takes the processes drawn on its collections along."
          )
      },
      %{
        title: dgettext("domain_map", "What a process takes is an entity"),
        text:
          dgettext(
            "domain_map",
            "A <AppProcess>process</AppProcess> drawn in Potok that starts on a call, on a signal, by hand or on a value may take an <GroupEntity>entity</GroupEntity> of its group. A call then hands it that entity's attributes, each a value of its type and every required one a value, checked when the caller is saved and again when the call is made, against the entity as the called process was saved with it; a call that does not fit fails where it stands and starts nothing. A process started by hand asks for the attributes in a form, lists and the entities it holds included. A signal is waited for with an entity, and a process sends it only with the entity those who wait for it expect, where someone does: whoever waits says what it waits for. A drawing whose entity changed since it was saved, or whose calls and signals no longer fit those they talk to, runs on as it was saved, and its editors are told to look it over."
          )
      },
      %{
        title: dgettext("domain_map", "A called process can hand an entity back"),
        text:
          dgettext(
            "domain_map",
            "A <AppProcess>process</AppProcess> that others call may name an <GroupEntity>entity</GroupEntity> of its group that it hands back. Each of its ends then fills it in, an attribute at a time, checked when the process is saved, and the caller reads it under the call's id, in its own group or in another: the process hands over exactly that and nothing else. One that names none hands back only the end it reached, and to a caller of its own group what it was given and what its waits brought back. An end whose values do not fit when the run gets there fails that run, and the caller waits for it as for any run it called."
          )
      },
      %{
        title: dgettext("domain_map", "A process asks a person with a form"),
        text:
          dgettext(
            "domain_map",
            "A step of a drawing may be a form: it stops the <ValueProcess>process instance</ValueProcess> until a person fills in an <GroupEntity>entity</GroupEntity>, each attribute as its type, a list a row per item and an entity it holds as a group of its own, as the drawing was saved with it. It may say something first, and start with something in some attributes, worked out from what the instance holds when the form is opened; the person may change it, and what they send counts. A text attribute that asks for a format takes only an answer whose whole fits it, item by item in a list, here and in a start by hand; what a call or a signal hands over is not held to it. It asks whoever started the instance, or the people of a role, and only a member of the group answers, once. The form opens by itself only for the one who started the instance, and only when it was their own step that led to it: a message they wrote, a start by hand, a form before it. Reached after a wait or someone else's decision, and for a role, it waits on the group's Processes tab. What was filled in is read by the steps that follow, an attribute at a time, with who filled it in, and whoever filled it in sets off those steps. Nobody starts a process on a schedule, so its form asks a role, and an instance nobody started fails on a form that asks whoever did. While it waits for a person, on a form or a decision, an instance keeps whom it asks, so a group's page counts what waits for its viewer without reading every waiting instance, and counts again only on news that is theirs. The same count stands on the bar's hand beside the join requests the person may approve, the Requests page lists those tasks by group, and an amber mark stands on the rows of the groups they wait in and of those above them."
          )
      },
      %{
        title:
          dgettext(
            "domain_map",
            "A process is private to its group, or public up and down the tree"
          ),
        text:
          dgettext(
            "domain_map",
            "A drawn <AppProcess>process</AppProcess> that others call is private until an editor makes it public. A private one is called by the processes of its own <Group>group</Group> alone. A public one is called from the groups above its group and from those below it too, never from a branch beside it, and the editors there see its name and what it takes. The <ValueProcess>run</ValueProcess> such a call starts in another group gets what the call hands over and nothing else: it has no subject and nobody set it off, as the caller's value and people are no part of that group, and the caller hears only which end it reached. Callers of other groups do not keep a public process from being deleted or made private again: their calls then fail where they stand, their editors are told to look the drawing over, and a caller left waiting for a run that went with its group fails as one whose run was cancelled."
          )
      },
      %{
        title: dgettext("domain_map", "Processes talk to each other only on purpose"),
        text:
          dgettext(
            "domain_map",
            "What a process writes starts no other process: its messages and the sub-groups it makes set nothing going, so two processes never keep each other running by chance. A drawn process talks to another only by a step drawn for it. A call starts a drawn <AppProcess>process</AppProcess> that starts when another calls it, of the same group or a public one of a group above or below, and hands over what it takes; the <ValueProcess>run</ValueProcess> it starts is one level deeper, and in its own group it shares the caller's subject. A caller that waits goes on when that run ends, knowing which end it reached, or gives up at its deadline and cancels it. Cancelling a run cancels the run it waits for, and a run whose called run is cancelled stops, for an editor to take up again, which calls anew. A step can also keep a <GroupField>field of the group</GroupField>, which every drawn process of the group reads as its type; adding to one takes its lock, so two runs never lose each other's count, and a value not of its type is refused. A signal wakes the runs of the group's drawn processes that wait for it just then, at most 100, and starts the processes that start on it; nothing keeps it for a run that comes to wait later, and a wait may take only a signal sent on its own subject. A wait or a start that hears the groups above and below also takes their signals, as the entity it expects, and a run started so gets nothing of the sender's subject or people; a group beside never hears them. Runs go at most three processes deep, and a process another one of its group calls cannot be deleted."
          )
      },
      %{
        title: dgettext("domain_map", "A picture in a description is a file in the chat"),
        text:
          dgettext(
            "domain_map",
            "A picture a description's template takes from the device is a <Value>value</Value> in the group's chat with its <ValueAttachment>file</ValueAttachment>, so it stays among the group's files; pictures picked together for a gallery are one value with up to ten files. A video goes the same way, as it is, and plays in the description. More people see a description than a chat, so the address of the picture or video is signed and needs no login. Deleting that value also removes it from the description. An alternative description takes no picture or video from the device: a chat value is seen by the whole group, while an alternative may be meant for certain roles. A gallery says in its HTML only which pictures and in which of four looks, the one attribute of its kind the sanitizer keeps; Potok draws the look, its buttons and its counter wherever the description shows, in an app's frame too."
          )
      },
      %{
        title: dgettext("domain_map", "A group's templates serve the groups below it"),
        text:
          dgettext(
            "domain_map",
            "Whoever may edit a <Group>group</Group> makes its <GroupTemplate>templates</GroupTemplate>: the fields of a form and the HTML they go into, with tags that take them and nothing that runs. They serve that group and every group below it, next to Potok's own, in the description of a group and in FeedCreator, so an organization writes them once at its top. Only Potok turns them into HTML, and the sanitizer still runs over it. A description keeps the HTML and the version it was made with: a changed template reaches it only when it is saved again, and a deleted one leaves it as it is, to be edited as text."
          )
      },
      %{
        title: dgettext("domain_map", "One tag, five kinds of items"),
        text:
          dgettext(
            "domain_map",
            "<Tagging>Tagging</Tagging> joins a <Tag>tag</Tag> with exactly one group, profile, event, value or file, and the database checks that. A tag without an owner is public. A tag with an owner is seen only by that profile."
          )
      },
      %{
        title: dgettext("domain_map", "How to get into a group"),
        text:
          dgettext(
            "domain_map",
            "A <GroupInvitation>group invitation</GroupInvitation> goes from profile to profile. One by email is an <GroupAccountInvitation>account invitation</GroupAccountInvitation>: it goes to whoever holds the address, and the answer to the inviter is the same whether the address has an account or not. The person picks which of their profiles accepts it, or makes a new one, and the inviter sees that profile only then; the first profile, made in the window the email's link opens, goes straight into the group of the oldest one. Either waits 30 days from when it was sent, then lapses. An invitation to a unique <Profile>profile</Profile> can also be accepted by another unique profile of the same <Account>account</Account>, or by a new one made for it, which joins in its place: the invitation then names that profile, and the inviter sees it. A <GroupJoinRequest>join request</GroupJoinRequest> goes the other way, with the roles one would like and, if one wants, why. The group's rule says who decides it: whoever manages requests, who may also put it to a vote, or always a vote. When accepted it is deleted, and an <GroupJoinRequestApproval>approved request</GroupJoinRequestApproval> stays with the name of whoever admitted the member, or the vote that did. An invitation still brings someone in at once. A member leaves of their own accord, unless they are held through the parent, which they leave instead, or are the group's last admin."
          )
      },
      %{
        title: dgettext("domain_map", "An event's occurrence has no row of its own"),
        text:
          dgettext(
            "domain_map",
            "An <Event>event</Event> keeps the repeat rule. A single occurrence is named by its local start date, so an <Response>event response</Response> carries that date, and cancelled occurrences are listed on the event."
          )
      },
      %{
        title: dgettext("domain_map", "An event can take place at a group"),
        text:
          dgettext(
            "domain_map",
            "An <Event>event</Event>'s place is words, and it can also stand on the map: at the place of a <Group>group</Group> or at a place of its own, never both. A place of its own is a point, an area or a route, as a group's is, drawn the same way, and an area or a route keeps its pin. Only a group with a place that the author sees can be picked, and the event then stands where the group stands, even after the group moves. Whoever does not see that group sees only the words, and deleting the group leaves the words as well. A link from a group opens the map of its group on its place when that group is a map, and otherwise the root's map; a link from an event opens the root's map on the event's place. The place stands out whatever the filters, and an event shows a card of its own there."
          )
      },
      %{
        title: dgettext("domain_map", "An app keeps its events under keys"),
        text:
          dgettext(
            "domain_map",
            "An app of a <Group>group</Group> puts an <Event>event</Event> in its calendar under a key of its own, unique in the group, and finds it again by that key, so a call sent twice makes no second one. It acts in its viewer's name: a new event needs the viewer's right to add events, a change or a cancellation the author or the right to change everyone's. It never reaches an event without a key, one a person added. Its events are never announced in the chat, and changing or cancelling one pushes nobody, while the reminders follow the new time; a save of a cancelled one brings it back. Each person sets their own <MemberSetting>reminders</MemberSetting> through it, and nobody else's, so the app gives a reminder to those an event concerns as each of them acts."
          )
      },
      %{
        title: dgettext("domain_map", "Potok estimates what it costs"),
        text:
          dgettext(
            "domain_map",
            "`Fly.io` gives no way to read its bills, so Potok estimates them itself. Every quarter of an hour it reads which machines run and how big they are, how big the database and the stored files are and how much data went out, and writes what each <CostHour>hour</CostHour> cost by the price list. The hours it missed, back to the start of the month, are filled in from `Fly.io`'s own metrics of those hours, which go back about ten days, and the rest from what runs now. Once a month is billed, one of the people who run Potok copies the sum from the <Invoice>invoice</Invoice>, and only they may. Everyone with an account sees both on the costs page; guests do not."
          )
      }
    ]
  end
end
