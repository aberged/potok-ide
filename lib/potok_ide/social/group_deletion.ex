defmodule PotokIde.Social.GroupDeletion do
  @moduledoc """
  Deletes a group with what hangs below it, as its admin asks on Uredi grupu.

  What hangs below a group is of two sorts:

    * its parts, which go with it as its messages do: the threads of its
      messages, the records an app made in it (`external_key`) and the groups
      its apps keep their files in (`Social.app_file_group_ids/1`);
    * its sub-groups, every other group below it, which go only when the
      admin asks for them too (`with_subgroups: true`) and is an admin in
      every one of them: nobody gains a right here they do not have.

  The groups go one by one, the deepest first, each in a transaction of its
  own (`Social.remove_group/3`), as the database never deletes a group that
  still has one below it. A deletion that stops on the way leaves a smaller
  tree that is whole, and the next one goes on from there. Its pages all go
  to the parent of the top, which stays.

  A system administrator deletes a group as a measure of the Terms
  (`delete_by_operator/2`): the whole tree goes, with no admin asked, and
  the group's history says who did it and how (`via: :operator`).
  """

  import Ecto.Query

  alias PotokIde.Events.Event
  alias PotokIde.Processes.Engine
  alias PotokIde.Repo
  alias PotokIde.Social

  alias PotokIde.Social.{
    Access,
    AppProcess,
    Group,
    GroupMembership,
    GroupShortcut,
    Profile,
    Value,
    ValueAttachment
  }

  # How many times the tree is read again when a group appeared in it while
  # it went.
  @passes 3

  @type kind :: :top | :subgroup | :thread | :record | :files
  @type tree_node :: %{group: Group.t(), kind: kind(), depth: non_neg_integer()}

  @type preview :: %{
          group: Group.t(),
          subgroups: [%{group: Group.t(), depth: pos_integer()}],
          parts: %{
            threads: non_neg_integer(),
            records: non_neg_integer(),
            files: non_neg_integer()
          },
          blocking: [Group.t()],
          hidden_blocking: non_neg_integer(),
          counts: %{
            messages: non_neg_integer(),
            data: non_neg_integer(),
            files: non_neg_integer(),
            bytes: non_neg_integer(),
            people: non_neg_integer()
          },
          outside: %{
            shortcuts: non_neg_integer(),
            event_places: non_neg_integer(),
            public_processes: non_neg_integer()
          }
        }

  @doc """
  The group and every group below it: the group first, then each level below
  the one above it, with what each is (`:top`, `:subgroup`, or one of the
  parts `:thread`, `:record` and `:files`) and how deep it stands.
  """
  @spec tree(Group.t()) :: [tree_node()]
  def tree(%Group{} = group), do: walk([[%{group: group, kind: :top, depth: 0}]], [group], 1)

  defp walk(levels, parents, depth) do
    parent_ids = Enum.map(parents, & &1.id)

    case Repo.all(from(g in Group, where: g.parent_id in ^parent_ids, order_by: g.id)) do
      [] ->
        levels |> Enum.reverse() |> Enum.concat()

      children ->
        files = Social.app_file_group_ids_by_group(parent_ids)
        level = Enum.map(children, &%{group: &1, kind: kind(&1, files), depth: depth})
        walk([level | levels], children, depth + 1)
    end
  end

  defp kind(%Group{parent_value_id: value_id}, _files) when not is_nil(value_id), do: :thread
  defp kind(%Group{external_key: key}, _files) when not is_nil(key), do: :record

  defp kind(%Group{id: id, parent_id: parent_id}, files),
    do: if(id in Map.get(files, parent_id, []), do: :files, else: :subgroup)

  @doc """
  What deleting `group` would take, for the dialog that asks `profile` first:
  its sub-groups at every level, each below its parent with how deep it
  stands, how many parts go with it, the sub-groups where `profile` is no
  admin (`blocking`, named only when it sees them, the others only counted),
  what the groups hold, and what changes outside them.
  """
  @spec preview(Profile.t(), Group.t()) :: preview()
  def preview(%Profile{} = profile, %Group{} = group) do
    nodes = tree(group)
    ids = Enum.map(nodes, & &1.group.id)

    subgroups =
      for %{kind: :subgroup} = node <- depth_first(nodes),
          do: %{group: node.group, depth: node.depth}

    {blocking, hidden} =
      subgroups
      |> Enum.map(& &1.group)
      |> Enum.reject(&admin?(profile, &1))
      |> Enum.split_with(&sees?(profile, &1))

    %{
      group: group,
      subgroups: subgroups,
      parts: %{
        threads: Enum.count(nodes, &(&1.kind == :thread)),
        records: Enum.count(nodes, &(&1.kind == :record)),
        files: Enum.count(nodes, &(&1.kind == :files))
      },
      blocking: blocking,
      hidden_blocking: length(hidden),
      counts: counts(ids, profile),
      outside: outside(ids)
    }
  end

  @doc """
  Deletes `group` as `profile`, an admin of it, with its parts, and with its
  sub-groups when `with_subgroups: true` and `profile` is an admin in every
  one. `on_progress: fn done, total -> ... end` hears of every group that
  went.

  Returns `{:ok, %{group: group, deleted: count}}` or `{:error, reason}`:
  `:cannot_delete_root_group`, `:not_a_group_member`, `:not_permitted`,
  `:not_found`, `:group_has_children` (sub-groups without `with_subgroups`,
  or new ones kept coming) or `{:blocked, groups}`, the sub-groups where
  `profile` is no admin. Rights are asked again before each group goes, so
  one that changed on the way stops it there.
  """
  @spec delete(Profile.t(), Group.t(), keyword()) ::
          {:ok, %{group: Group.t(), deleted: non_neg_integer()}} | {:error, term()}
  def delete(%Profile{} = profile, %Group{} = group, opts \\ []) do
    with_subgroups? = Keyword.get(opts, :with_subgroups, false)
    on_progress = Keyword.get(opts, :on_progress, fn _done, _total -> :ok end)

    case Repo.get(Group, group.id) do
      nil ->
        {:error, :not_found}

      %Group{} = group ->
        cond do
          group.is_root -> {:error, :cannot_delete_root_group}
          not Social.member_of_group?(profile, group) -> {:error, :not_a_group_member}
          not Access.admin?(profile, group) -> {:error, :not_permitted}
          true -> delete_tree(as_admin(profile), group, with_subgroups?, on_progress, 1, 0)
        end
    end
  end

  @doc """
  Deletes `group` with everything below it as `operator`, a system
  administrator (`PotokIde.Operators.Measures.remove_group/5`, which asks
  that first), signed `via: :operator`. Root never goes:
  `{:error, :cannot_delete_root_group}`. Returns as `delete/3`.
  """
  @spec delete_by_operator(Profile.t(), Group.t()) ::
          {:ok, %{group: Group.t(), deleted: non_neg_integer()}} | {:error, term()}
  def delete_by_operator(%Profile{} = operator, %Group{} = group) do
    case Repo.get(Group, group.id) do
      nil ->
        {:error, :not_found}

      %Group{is_root: true} ->
        {:error, :cannot_delete_root_group}

      %Group{} = group ->
        authority = %{may?: fn _group -> true end, signature: [actor: operator, via: :operator]}
        delete_tree(authority, group, true, fn _done, _total -> :ok end, 1, 0)
    end
  end

  # Who deletes, and what they may: an admin deletes the groups they are an
  # admin of.
  defp as_admin(profile),
    do: %{may?: &admin?(profile, &1), signature: [actor: profile]}

  defp delete_tree(authority, top, with_subgroups?, on_progress, pass, done) do
    nodes = tree(top)
    subgroups = for %{kind: :subgroup, group: subgroup} <- nodes, do: subgroup
    blocking = Enum.reject(subgroups, authority.may?)

    cond do
      subgroups != [] and not with_subgroups? ->
        {:error, :group_has_children}

      blocking != [] ->
        {:error, {:blocked, blocking}}

      true ->
        ids = Enum.map(nodes, & &1.group.id)
        processes? = Repo.exists?(from(p in AppProcess, where: p.group_id in ^ids, select: 1))
        total = done + length(nodes)

        result =
          nodes
          |> Enum.sort_by(& &1.depth, :desc)
          |> Enum.reduce_while({:ok, done}, fn node, {:ok, done} ->
            case remove(authority, top, node) do
              :ok ->
                on_progress.(done + 1, total)
                {:cont, {:ok, done + 1}}

              {:error, reason} ->
                {:halt, {:error, reason, done}}
            end
          end)

        # A run that waited for one of theirs fails now, not in the hourly
        # sweep.
        if processes?, do: Engine.fail_orphaned_calls()

        case result do
          {:ok, done} ->
            {:ok, %{group: top, deleted: done}}

          {:error, :group_has_children, done} when pass < @passes ->
            delete_tree(authority, top, with_subgroups?, on_progress, pass + 1, done)

          {:error, reason, _done} ->
            {:error, reason}
        end
    end
  end

  # The top and the sub-groups ask for an admin again; a part goes with its
  # group. One somebody else took away meanwhile is done with.
  defp remove(authority, top, %{group: group, kind: kind}) do
    cond do
      kind in [:top, :subgroup] and not authority.may?.(group) ->
        if Repo.exists?(from(g in Group, where: g.id == ^group.id, select: 1)),
          do: {:error, {:blocked, [group]}},
          else: :ok

      true ->
        case Social.remove_group(group, authority.signature, redirect_id: top.parent_id) do
          {:ok, _deleted} -> :ok
          {:error, :not_found} -> :ok
          {:error, reason} -> {:error, reason}
        end
    end
  end

  # The tree as a list reads it: each group followed by those below it.
  defp depth_first([top | below]) do
    children = Enum.group_by(below, & &1.group.parent_id)
    descend(top, children)
  end

  defp descend(node, children),
    do: [node | Enum.flat_map(Map.get(children, node.group.id, []), &descend(&1, children))]

  defp admin?(profile, group),
    do: Social.member_of_group?(profile, group) and Access.admin?(profile, group)

  defp sees?(profile, group), do: group.is_public or Social.member_of_group?(profile, group)

  defp counts(ids, %Profile{id: profile_id}) do
    {messages, data} =
      Repo.one(
        from(v in Value,
          where: v.group_id in ^ids,
          select: {
            filter(count(v.id), v.is_data == false),
            filter(count(v.id), v.is_data == true)
          }
        )
      )

    {files, bytes} =
      Repo.one(
        from(a in ValueAttachment,
          where: a.group_id in ^ids,
          select: {count(a.id), type(coalesce(sum(a.byte_size), 0), :integer)}
        )
      )

    people =
      Repo.one(
        from(m in GroupMembership,
          join: p in Profile,
          on: p.id == m.profile_id,
          where: m.group_id in ^ids and p.kind == :person and m.profile_id != ^profile_id,
          select: count(m.profile_id, :distinct)
        )
      )

    %{messages: messages, data: data, files: files, bytes: bytes, people: people}
  end

  defp outside(ids) do
    %{
      shortcuts:
        Repo.aggregate(
          from(s in GroupShortcut, where: s.target_id in ^ids and s.parent_id not in ^ids),
          :count
        ),
      event_places:
        Repo.aggregate(
          from(e in Event, where: e.place_group_id in ^ids and e.group_id not in ^ids),
          :count
        ),
      public_processes:
        Repo.aggregate(
          from(p in AppProcess,
            where:
              p.group_id in ^ids and p.drawn == true and p.trigger == "process" and
                p.is_public == true
          ),
          :count
        )
    }
  end
end
