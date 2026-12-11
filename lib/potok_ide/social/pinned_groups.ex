defmodule PotokIde.Social.PinnedGroups do
  @moduledoc """
  The groups a profile pins at the top of its column beside a group's page
  (`PotokIdeWeb.GroupLive.Show.GroupSidebar`) and in the strip above the
  root's list of groups (`PotokIdeWeb.GroupLive.Show.PinnedStrip`), up to 20
  of them, in the order it put them in: a new pin goes last, and a drag
  arranges them (`reorder/2`). Only that profile sees them.

  Any group it may see can be pinned but the root and a direct conversation,
  which have places of their own. A pinned group it can no longer see (it
  left a private group) stays pinned but is not listed, and comes back if it
  may see the group again; deleting the group deletes the pin.
  """

  import Ecto.Query

  alias PotokIde.Repo
  alias PotokIde.Social.{Group, PinnedGroup, Profile}

  @max 20

  def max, do: @max

  @doc "Whether the profile may pin `group` at all (not which it can see)."
  def pinnable?(%Group{is_root: true}), do: false
  def pinnable?(%Group{is_direct: true}), do: false
  def pinnable?(%Group{}), do: true

  @doc """
  Pins `group`, which the caller made sure the profile sees. Pinning a group
  twice is fine. `{:error, :too_many}` past #{@max}.
  """
  def pin(%Profile{id: profile_id}, %Group{id: group_id} = group) do
    cond do
      not pinnable?(group) ->
        {:error, :not_pinnable}

      pinned?(%Profile{id: profile_id}, group_id) ->
        :ok

      count(profile_id) >= @max ->
        {:error, :too_many}

      true ->
        %PinnedGroup{
          profile_id: profile_id,
          group_id: group_id,
          position: next_position(profile_id)
        }
        |> Repo.insert(on_conflict: :nothing, conflict_target: [:profile_id, :group_id])
        |> case do
          {:ok, _pin} -> :ok
          {:error, _changeset} = error -> error
        end
    end
  end

  @doc """
  Puts the profile's pins in the order of `group_ids`, the groups it arranged
  as it sees them; a pin it does not name (a group it can no longer see) keeps
  its order after them. Ids it does not hold are left out, so a page that is
  out of date changes nothing it should not. Writes nothing when the order is
  the one it has already.
  """
  def reorder(%Profile{id: profile_id}, group_ids) when is_list(group_ids) do
    pins = pins_ordered(profile_id)
    positions = Map.new(pins)
    named = group_ids |> Enum.filter(&is_integer/1) |> Enum.uniq()

    order =
      Enum.filter(named, &Map.has_key?(positions, &1)) ++
        Enum.reject(Enum.map(pins, &elem(&1, 0)), &(&1 in named))

    places = Enum.with_index(order)

    if Enum.all?(places, fn {group_id, place} -> Map.fetch!(positions, group_id) == place end) do
      :ok
    else
      Repo.transaction(fn ->
        for {group_id, place} <- places do
          from(p in PinnedGroup, where: p.profile_id == ^profile_id and p.group_id == ^group_id)
          |> Repo.update_all(set: [position: place])
        end
      end)

      :ok
    end
  end

  def reorder(_profile, _group_ids), do: :ok

  @doc "Takes the pin off, if there is one."
  def unpin(%Profile{id: profile_id}, group_id) when is_integer(group_id) do
    from(p in PinnedGroup, where: p.profile_id == ^profile_id and p.group_id == ^group_id)
    |> Repo.delete_all()

    :ok
  end

  def pinned?(%Profile{id: profile_id}, group_id) when is_integer(group_id) do
    Repo.exists?(
      from(p in PinnedGroup, where: p.profile_id == ^profile_id and p.group_id == ^group_id)
    )
  end

  def pinned?(_profile, _group_id), do: false

  @doc "The ids of the groups the profile pinned, seen or not."
  def ids(%Profile{id: profile_id}) do
    from(p in PinnedGroup, where: p.profile_id == ^profile_id, select: p.group_id)
    |> Repo.all()
  end

  @doc """
  The pinned groups the profile sees, in the order it put them in (`position`,
  the newest pin last), each as `%{group: %Group{}, path: [name]}`: the names
  of the groups above it it sees, from the top, the root left out. One
  statement for the pins and their paths, one for the groups.
  """
  def list(%Profile{id: profile_id}) do
    sql = """
    WITH RECURSIVE pins AS (
      SELECT p.id AS pin_id, p.position, g.id AS group_id, g.parent_id
      FROM pinned_groups p
      JOIN groups g ON g.id = p.group_id
      WHERE p.profile_id = $1 AND #{visible_sql("g")}
    ),
    up AS (
      SELECT pins.pin_id, pins.parent_id AS id, 1 AS depth FROM pins
      UNION ALL
      SELECT up.pin_id, g.parent_id, up.depth + 1
      FROM up
      JOIN groups g ON g.id = up.id
      WHERE g.parent_id IS NOT NULL AND up.depth < 30
    )
    SELECT pins.group_id, ARRAY(
      SELECT g.name
      FROM up
      JOIN groups g ON g.id = up.id
      WHERE up.pin_id = pins.pin_id AND NOT g.is_root AND #{visible_sql("g")}
      ORDER BY up.depth DESC
    )
    FROM pins
    ORDER BY pins.position, pins.pin_id
    """

    %{rows: rows} = Repo.query!(sql, [profile_id], cache_statement: "pinned_groups_list")
    ids = Enum.map(rows, &hd/1)
    groups = from(g in Group, where: g.id in ^ids) |> Repo.all() |> Map.new(&{&1.id, &1})

    for [id, path] <- rows, %Group{} = group <- [groups[id]], do: %{group: group, path: path}
  end

  defp count(profile_id),
    do: Repo.aggregate(from(p in PinnedGroup, where: p.profile_id == ^profile_id), :count)

  # A new pin goes after the ones the profile has, seen or not.
  defp next_position(profile_id) do
    Repo.one(
      from(p in PinnedGroup,
        where: p.profile_id == ^profile_id,
        select: coalesce(max(p.position), -1) + 1
      )
    )
  end

  # Every pin the profile holds, in its order, seen or not.
  defp pins_ordered(profile_id) do
    from(p in PinnedGroup,
      where: p.profile_id == ^profile_id,
      select: {p.group_id, p.position}
    )
    |> Repo.all()
    |> Enum.sort_by(fn {group_id, position} -> {position, group_id} end)
  end

  # What `Social.get_visible_group/2` lets the profile ($1) see: a public
  # group or one it is a member of.
  defp visible_sql(alias) do
    "(#{alias}.is_public OR EXISTS (" <>
      "SELECT 1 FROM group_memberships gm WHERE gm.group_id = #{alias}.id AND gm.profile_id = $1))"
  end
end
