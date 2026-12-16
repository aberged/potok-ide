defmodule PotokIde.Social.Visibility do
  @moduledoc """
  Who sees a group, written once. There are two rules:

  * **may see**: a public group, or one the profile is a member of. A group
    page's sheet, the areas a group lies in, the area menu, borders.
  * **listed**: what the root's lists and map show, of the groups the profile
    may see: its memberships, and public groups, all of them while the root's
    "Public groups" switch is on, otherwise only those it follows and those
    on the way to one of its memberships or followed groups. The SQL needs
    the `mine` and `member_paths` tables of `Social`'s membership walk,
    where `member_paths` holds the followed groups too.
  * **reads the chat** (`in_read_chats/2`): a member, anyone signed in where the
    chat is open, and in a thread whoever may open it.

  Threads and direct conversations are never among plain groups.

  A guest, nil in place of a profile, may see the public plain groups, the ones
  it gets a preview of (`Group.guest_preview?/1`): what an app shows a visitor
  without an account at a group that opened its description to guests.

  An `AppViewer`, a profile looking through an app that is not one of Potok's
  builds, sees less than the profile: of the closed groups only those that
  everyone who may edit the app sees too.
  """

  import Ecto.Query

  alias PotokIde.Events.Event
  alias PotokIde.Social.{AppViewer, Group, GroupMembership, Profile}

  @doc """
  The plain groups the profile may see: public ones and its memberships. A
  guest (nil) sees the public ones; the root is never public. An `AppViewer`
  sees of its profile's closed groups those its app's editors are all in.
  """
  def plain_groups(nil) do
    from(g in Group,
      as: :group,
      where: is_nil(g.parent_value_id) and g.is_direct == false,
      where: g.is_public and not g.is_root
    )
  end

  def plain_groups(%Profile{id: profile_id}) do
    from(g in Group,
      as: :group,
      where: is_nil(g.parent_value_id) and g.is_direct == false,
      where:
        g.is_public or
          exists(
            from(m in GroupMembership,
              where: m.group_id == parent_as(:group).id and m.profile_id == ^profile_id
            )
          )
    )
  end

  # An app without editors gets the public groups alone.
  def plain_groups(%AppViewer{profile: profile, editor_ids: editor_ids, made_ids: made_ids}) do
    editors = length(editor_ids)

    editors_inside =
      from(m in GroupMembership,
        where: m.group_id == parent_as(:group).id and m.profile_id in ^editor_ids,
        select: count()
      )

    from(g in plain_groups(profile),
      where:
        g.is_public or g.id in ^made_ids or
          (^(editors > 0) and subquery(editors_inside) == ^editors)
    )
  end

  @doc """
  The chat values of `query` (its binding `:value`) in the chats `profile` reads
  now, as `Access.can_read_chat?/2` has it for one group: those of the groups it
  is in, and the open ones (`Group.open_chat?/1`), where someone outside does not
  see the announcement of an event that is not public. A thread is read by
  whoever may open it (`inside/1`): being in the thread itself is not asked, as
  that comes with opening it and goes with leaving the group.
  """
  def in_read_chats(query, %Profile{} = profile) do
    hidden =
      from(e in Event,
        where: e.value_id == parent_as(:value).id and not e.is_public,
        select: 1
      )

    inside = inside(profile)

    open =
      dynamic(
        [group: g],
        g.has_public_chat and g.is_public and not g.is_root and not g.is_direct and
          is_nil(g.parent_value_id) and not exists(hidden)
      )

    query
    |> join(:inner, [value: v], g in Group, on: g.id == v.group_id, as: :group)
    |> with_membership(profile)
    |> where(^dynamic(^inside or ^open))
  end

  @doc "Joins the profile's membership (`:membership`, nil outside) to the binding `:group`."
  def with_membership(query, %Profile{id: profile_id}) do
    join(query, :left, [group: g], m in GroupMembership,
      on: m.group_id == g.id and m.profile_id == ^profile_id,
      as: :membership
    )
  end

  @doc """
  Whether the profile is inside the group, for a query with the bindings
  `:group` and `:membership` (`with_membership/2`): a member, or of a thread
  one who may open it and so become one (`Social.join_thread/2`), as a member
  of a thread above it or of the group they all hang from.
  """
  def inside(%Profile{id: profile_id}) do
    dynamic(
      [group: g, membership: m],
      not is_nil(m.profile_id) or
        (not is_nil(g.parent_value_id) and
           fragment("potok_member_up(?, ?)", g.parent_id, type(^profile_id, :integer)))
    )
  end

  @doc "SQL: the profile in `profile` (a parameter) may see group `table`."
  def may_see_sql(table, profile) do
    "(#{table}.is_public OR EXISTS (SELECT 1 FROM group_memberships vm " <>
      "WHERE vm.group_id = #{table}.id AND vm.profile_id = #{profile}))"
  end

  @doc """
  `may_see_sql/2` for an `AppViewer`: `editors` and `made` are parameters with
  its `editor_ids` and `made_ids`. The rule of `plain_groups/1`.
  """
  def app_may_see_sql(table, profile, editors, made) do
    "(#{may_see_sql(table, profile)} AND (#{table}.is_public " <>
      "OR #{table}.id = ANY(#{made}::bigint[]) " <>
      "OR (cardinality(#{editors}::bigint[]) > 0 AND (SELECT count(*) " <>
      "FROM group_memberships em WHERE em.group_id = #{table}.id " <>
      "AND em.profile_id = ANY(#{editors}::bigint[])) = cardinality(#{editors}::bigint[]))))"
  end

  @doc """
  SQL: group `table` is listed for the profile, every public group with the
  switch on (`public?`), otherwise only the followed ones and those on the
  way to a membership or a follow.
  """
  def listed_sql(table, true = _public?),
    do: "(#{table}.is_public OR #{table}.id IN (SELECT group_id FROM mine))"

  def listed_sql(table, false = _public?) do
    "(#{table}.id IN (SELECT group_id FROM mine) OR " <>
      "(#{table}.is_public AND #{table}.id IN (SELECT id FROM member_paths)))"
  end
end
