defmodule PotokIde.Social.SiteContent do
  @moduledoc """
  Where a site of the Sajt app (preset `site`) keeps what it shows: a
  sub-group `.site` of the site's group (`GroupPresets.site_group_name/0`),
  its sections in it and its articles and pages under those, and the two
  groups that keep the app's files (`AppFiles`). So the site's own
  sub-groups stay the group's, as a feed keeps its posts in `.feed`.

  The app names `.site` in its calls (`under: ".site"`, `root: ".site"`) and
  never keeps its id; its config names the sections by id, which a move
  keeps. The kind brings `.site` (`Social.create_group_from_preset/6`,
  `Social.change_group_preset/4`); `ensure_group/2` makes it for whoever
  builds a site on the server, and `nest/1` moves the sections and the file
  groups of a site made before `.site` into it.
  """

  import Ecto.Query

  require Logger

  alias PotokIde.Repo
  alias PotokIde.Social
  alias PotokIde.Social.{Access, AppData, AppFiles, Group, GroupMemberRole, GroupRole, Profile}

  @doc """
  The `.site` of `site`, made in `profile`'s name when it has none:
  `{:ok, group}` or `{:error, reason}` as `Social.create_group/3`.
  """
  def ensure_group(%Profile{} = profile, %Group{} = site) do
    case Social.get_site_group(site) do
      %Group{} = group -> {:ok, group}
      nil -> Social.create_site_group(profile, site)
    end
  end

  @doc """
  Brings a site made before `.site` to it: makes its `.site` if it has none,
  moves into it every section its config names that is still a direct
  sub-group of the site (`Social.move_into_sibling/3`) and the groups that
  keep its files (`Social.move_app_file_group/4`), and brings the Sajt app to
  its newest build (`Social.refresh_app/3`), which looks for its sections
  there. The config stays as it is: it names them by id.

  It acts as the site's first admin: its creator while they are one, else
  the admin who has been one longest, so history names who stands behind it.
  Once done, it does nothing more.

  Returns `{:ok, %{site, site_group, created, moved, files, kept, app}}`:
  `moved` sections and `files` file groups, `kept` the groups it could not
  move with why, `app` `:refreshed`, `:current` (already the newest),
  `:unknown` (not a build Potok knows) or `{:error, reason}`. Or
  `{:error, :not_a_site | :no_admin | reason}`.
  """
  def nest(%Group{preset: :site, uses_api: true} = site) do
    with %Profile{} = admin <- acting_admin(site),
         created? = is_nil(Social.get_site_group(site)),
         {:ok, %Group{} = dot_site} <- ensure_group(admin, site) do
      {moved, kept} =
        move_all(
          still_under(site, &section_ids/1),
          &Social.move_into_sibling(admin, &1, dot_site)
        )

      {files, kept_files} =
        move_all(
          still_under(site, &file_group_ids/1),
          &Social.move_app_file_group(admin, site, &1, dot_site)
        )

      {:ok,
       %{
         site: site.id,
         site_group: dot_site.id,
         created: created?,
         moved: moved,
         files: files,
         kept: kept ++ kept_files,
         app: refresh(admin, site)
       }}
    else
      nil -> {:error, :no_admin}
      {:error, reason} -> {:error, reason}
    end
  end

  def nest(%Group{}), do: {:error, :not_a_site}

  def nest(site_id) when is_integer(site_id) do
    case Repo.get(Group, site_id) do
      %Group{} = site -> nest(site)
      nil -> {:error, :not_found}
    end
  end

  @doc """
  `nest/1` for every site, oldest first, one line in the log for each:
  `[{site_id, result}]`. What a release runs once after `.site` came.
  """
  def nest_all do
    from(g in Group, where: g.preset == :site and g.uses_api, order_by: [asc: g.id], select: g.id)
    |> Repo.all()
    |> Enum.map(fn id ->
      result = nest(id)

      case result do
        {:ok, report} -> Logger.info("Site nested: #{inspect(report)}")
        {:error, reason} -> Logger.error("Site #{id} not nested: #{inspect(reason)}")
      end

      {id, result}
    end)
  end

  # The groups the site's config names that still stand right under it.
  defp still_under(%Group{} = site, ids_of) do
    site |> AppData.get_config(nil) |> ids_of.() |> direct_children(site)
  end

  # `{moved, kept}`: how many `move` moved, and the others with why.
  defp move_all(groups, move) do
    {moved, kept} =
      Enum.reduce(groups, {0, []}, fn group, {moved, kept} ->
        case move.(group) do
          {:ok, _moved} -> {moved + 1, kept}
          {:error, reason} -> {moved, [{group.id, reason} | kept]}
        end
      end)

    {moved, Enum.reverse(kept)}
  end

  # The ids of the sections a config names, in its order.
  defp section_ids(%{data: %{"sections" => sections}}) when is_list(sections),
    do: for(%{"id" => id} when is_integer(id) <- sections, uniq: true, do: id)

  defp section_ids(_config), do: []

  # The ids of the groups that keep the app's files, the public one first.
  defp file_group_ids(config) do
    files = AppFiles.groups(config)
    for target <- ["public", "private"], id = files[target], is_integer(id), uniq: true, do: id
  end

  # Those of `ids` that still stand right under the site, in that order.
  defp direct_children([], _site), do: []

  defp direct_children(ids, %Group{id: site_id}) do
    found =
      from(g in Group, where: g.parent_id == ^site_id and g.id in ^ids)
      |> Repo.all()
      |> Map.new(&{&1.id, &1})

    for id <- ids, Map.has_key?(found, id), do: found[id]
  end

  # The creator while still an admin who may make groups there, else the
  # longest-standing direct admin who may.
  defp acting_admin(%Group{} = site) do
    admins =
      from(r in GroupMemberRole,
        where:
          r.group_id == ^site.id and r.role_key == ^GroupRole.admin_key() and not r.inherited,
        order_by: [asc: r.inserted_at, asc: r.profile_id],
        select: r.profile_id
      )
      |> Repo.all()

    [site.creator_id | admins]
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.find_value(fn id ->
      with %Profile{} = profile <- Repo.get(Profile, id),
           true <- id in admins,
           true <- Access.can?(profile, site, :edit_group),
           true <- Access.can?(profile, site, :create_subgroups) do
        profile
      else
        _not_this_one -> nil
      end
    end)
  end

  defp refresh(%Profile{} = admin, %Group{} = site) do
    case Social.refresh_app(admin, Repo.get!(Group, site.id), nil) do
      {:ok, _refreshed} -> :refreshed
      {:error, :up_to_date} -> :current
      {:error, :not_ours} -> :unknown
      {:error, reason} -> {:error, reason}
    end
  end
end
