defmodule PotokIde.Social.SiteBuilder do
  @moduledoc """
  What Potok does in the name of a site's editor when it makes a site of the
  Sajt app (preset `site`) itself: sections only editors add groups to,
  articles and pages written as the app's block editor writes them
  (`SiteDoc`), pictures and documents among the app's own public files, the
  app's config. So the app opens the site as if its editors had made it.

  Used by the example site (`SiteExample`) and by what is imported from
  another site (`SiteImport`).
  """

  import Ecto.Query

  alias PotokIde.{Accounts, History, Repo, Social, Storage}

  alias PotokIde.Social.{
    AppData,
    AppFiles,
    AreaImport,
    Group,
    Profile,
    ScheduledPublications,
    SiteContent,
    SiteDoc
  }

  alias PotokIdeWeb.PostTemplates.Picture

  @doc """
  The profile `username` of the account `email`, or the profile the account
  is using when `username` is nil: `{:ok, profile}`, or `{:error, reason}`:
  `:no_account`, `:no_profile`, `:username_taken` (another account's).
  """
  def profile(email, nil) do
    case Accounts.get_account_by_email(email) do
      nil -> {:error, :no_account}
      %{current_profile_id: nil} -> {:error, :no_profile}
      %{current_profile_id: id} -> {:ok, Repo.get!(Profile, id)}
    end
  end

  def profile(email, username), do: AreaImport.profile(email, username, false)

  @doc """
  Runs `fun` in the app's own language (`PotokIdeWeb.Locale.default_locale/0`,
  Serbian), as the site is made for readers there: what Potok names on the
  way comes out in it, as the app's file groups ("Fajlovi", "Privatni
  fajlovi") and their descriptions. An `rpc` on a release would otherwise
  run in Gettext's own default, English. The caller's language comes back
  afterwards.
  """
  def in_site_language(fun) when is_function(fun, 0),
    do: Gettext.with_locale(PotokIdeWeb.Gettext, PotokIdeWeb.Locale.default_locale(), fun)

  @doc """
  The sections `names` (`[key: name]`) in the `.site` of `site`
  (`SiteContent.ensure_group/2`), which only editors add groups to, public
  and open to guests: `{:ok, %{key => group}}`.
  """
  def sections(%Profile{} = profile, %Group{} = site, names) do
    with {:ok, dot_site} <- SiteContent.ensure_group(profile, site) do
      Enum.reduce_while(names, {:ok, %{}}, fn {key, name}, {:ok, sections} ->
        case Social.create_editors_only_group(profile, dot_site, %{
               "name" => name,
               "is_public" => true,
               "inherits_members" => true,
               "description_for_guests" => true
             }) do
          {:ok, section} -> {:cont, {:ok, Map.put(sections, key, section)}}
          {:error, reason} -> {:halt, {:error, {:section, name, reason}}}
        end
      end)
    else
      {:error, reason} -> {:error, {:site_group, reason}}
    end
  end

  @doc "Saves the app's config of `site` over `revision` (nil for the first)."
  def save_config(%Profile{} = profile, %Group{} = site, config, revision) do
    case AppData.save_config(profile, site, nil, config, revision) do
      {:ok, saved} -> {:ok, saved}
      {:error, reason} -> {:error, {:config, reason}}
    end
  end

  @doc """
  A picture as the app's `uploadImage` keeps it: a file of the app's public
  file group, with an address anyone who sees the site opens. `type` is the
  picture's MIME type. `{:ok, url}`.
  """
  def upload_image(%Profile{} = profile, %Group{} = site, path, type \\ "image/jpeg") do
    upload(profile, site, path, Path.basename(path), type, &AppFiles.prepare_image/4)
  end

  @doc """
  A document (a PDF, a text of Word or LibreOffice) among the app's public
  files, as `upload_image/4`; its address downloads it. `{:ok, url}`.
  """
  def upload_document(%Profile{} = profile, %Group{} = site, path, name, type) do
    upload(profile, site, path, name, type, &AppFiles.prepare_document/4)
  end

  defp upload(profile, site, path, name, type, prepare) do
    size = File.stat!(path).size

    with {:ok, upload} <- prepare.(profile, site, nil, %{name: name, size: size, type: type}),
         key = Storage.new_key(upload.file_group_id),
         :ok <- Storage.put_file(key, path),
         {:ok, attachment} <-
           History.signed([actor: profile], fn ->
             AppFiles.store(profile, upload, %{
               storage_key: key,
               filename: name,
               content_type: type,
               byte_size: size
             })
           end) do
      {:ok, Picture.address(attachment)}
    end
  end

  @doc """
  An article or a page under `item.parent`, as the app makes it: `item.kind`
  (`"article"` or `"page"`), `name`, `excerpt`, `blocks`, and `at`: when it was
  published (a `DateTime`), `:draft` for a draft its editors share, or
  `{:scheduled, at}` for a draft that opens by itself then. `item[:cover]`
  is the path of its card's picture, if it has one. `{:ok, group}`.
  """
  def write(%Profile{} = profile, item) do
    published? = match?(%DateTime{}, item.at)

    attrs =
      %{
        "name" => item.name,
        "description" => SiteDoc.encode(item.kind, item.excerpt, item.blocks),
        "description_format" => :html,
        "inherits_members" => true,
        "description_for_guests" => true,
        "is_public" => published?,
        "inherit_role_keys" => if(published?, do: [], else: ["admin"])
      }
      |> then(fn attrs ->
        case item[:cover] do
          nil -> attrs
          cover -> Map.put(attrs, "group_picture_url", data_url(cover))
        end
      end)

    with {:ok, group} <- Social.create_group(profile, item.parent, attrs) do
      case item.at do
        %DateTime{} = at -> backdate(profile, group, at)
        {:scheduled, %DateTime{} = at} -> schedule(profile, group, at)
        :draft -> {:ok, group}
      end
    end
  end

  @doc """
  Writes the blocks of an article or a page again, as its editor saving it
  would: the description only.
  """
  def rewrite(%Profile{} = profile, %Group{} = group, kind, excerpt, blocks) do
    Social.update_group(profile, group, %{
      "description" => SiteDoc.encode(kind, excerpt, blocks),
      "description_format" => :html
    })
  end

  # Written and published then, as an editor of the app would have done.
  defp backdate(profile, group, at) do
    History.signed([actor: profile], fn ->
      {1, _} =
        Repo.update_all(from(g in Group, where: g.id == ^group.id),
          set: [published_at: at, inserted_at: at, updated_at: at]
        )

      {:ok, %{group | published_at: at, inserted_at: at, updated_at: at}}
    end)
  end

  defp schedule(profile, group, at) do
    with {:ok, _scheduled} <-
           ScheduledPublications.schedule(profile, group, at, %{
             is_public: true,
             inherits_members: true
           }) do
      {:ok, group}
    end
  end

  @doc "The picture at `path` as a data URL, for a group's picture."
  def data_url(path) do
    type = if String.downcase(Path.extname(path)) == ".png", do: "image/png", else: "image/jpeg"
    "data:#{type};base64," <> Base.encode64(File.read!(path))
  end

  @doc """
  Takes away `group` with everything below it, the deepest groups first, each
  through `Social.delete_group/2` as `profile`. A group `profile` may not
  delete stays, and so do the groups above it. `{deleted, kept}`.
  """
  def delete_tree(%Profile{} = profile, %Group{} = group) do
    group
    |> subtree()
    |> Enum.reduce({0, 0}, fn group, {deleted, kept} ->
      case Social.delete_group(profile, group) do
        {:ok, _group} -> {deleted + 1, kept}
        {:error, _reason} -> {deleted, kept + 1}
      end
    end)
  end

  # The group and every group below it, the deepest first.
  defp subtree(%Group{} = group) do
    Stream.unfold([group.id], fn
      [] -> nil
      ids -> {ids, Repo.all(from(g in Group, where: g.parent_id in ^ids, select: g.id))}
    end)
    |> Enum.to_list()
    |> Enum.reverse()
    |> Enum.flat_map(fn ids ->
      Repo.all(from(g in Group, where: g.id in ^ids, order_by: g.id))
    end)
  end
end
