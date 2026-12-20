defmodule PotokIde.Social.AppFiles do
  @moduledoc """
  Files sent with an app's values (a form's file questions) and the app's own
  pictures. They live in two sub-groups of the app's group, made the first time
  the app needs one; a site keeps them in its `.site` (`SiteContent`), so the
  site's group holds nothing of the app's but that:

  - **private** ("Privatni fajlovi"): closed and inheriting no members. Only its
    members open its files: at first the editor who made it, then whoever is
    invited, as into any group.
  - **public** ("Fajlovi"): inherits the members of the app's group, so all of
    them open its files. An app's pictures go there, with a signed address
    anyone who sees the app can open (`PostTemplates.Picture`); a map's place
    takes its pictures and videos there too, before it exists.

  Their ids are in the app's config under `files`, written by Potok alone. Both
  take `post_values`, `attach_files` and the like from `everyone`, as they only
  keep files.

  A file is a data value of the collection `files` in one of them, with its
  attachment, written in the sender's name; the sender need not be a member, as
  the rules of the app's collection let them write. So it shows on that
  group's Files tab and in no chat. Its data says which app, slot and value it
  belongs to: `response` is nil until a saved value names the file, which then
  belongs to that value alone and goes with it. Files nobody claimed within a
  day are swept (`sweep/1`), as are those whose value is gone.

  The sender always opens their own file (`Social.get_attachment_for_download/2`).
  """

  import Ecto.Query, warn: false

  use Gettext, backend: PotokIdeWeb.Gettext

  alias PotokIde.Repo
  alias PotokIde.Social
  alias PotokIde.Social.{Access, AppData, Group, Profile, Value, ValueAttachment, ValueRules}
  alias PotokIde.Storage
  alias PotokIdeWeb.PostTemplates.Picture

  @files "files"
  @image_slot "_image"
  @max_image_bytes 10 * 1024 * 1024
  @max_document_bytes 20 * 1024 * 1024
  @max_app_bytes 1024 * 1024 * 1024
  @outsider_uploads_per_hour 20
  @unclaimed_for_seconds 24 * 60 * 60

  # A file group only keeps files.
  @taken ~w(post_values attach_files open_threads create_subgroups create_polls create_events)a

  @doc "The sub-groups of the app's config: `%{\"public\" => id, \"private\" => id}`, either may be missing."
  def groups(%Value{data: %{"files" => files}}) when is_map(files), do: files
  def groups(_config), do: %{}

  # The ids of those groups: where every file of the app is, so a query of
  # its files reads only theirs and not those of every app.
  defp group_ids(config), do: config |> groups() |> Map.values() |> Enum.filter(&is_integer/1)

  @doc """
  Makes the app's file groups that are missing, as an editor who may make
  sub-groups, and records them in the config, which must exist: under the
  app's group, or a site's under its `.site`. Returns `{:ok, files}`.
  """
  def ensure_groups(%Profile{} = profile, %Group{} = group, alt) do
    group = Repo.get!(Group, group.id)
    access = Access.for_profile(profile, group)
    config = AppData.get_config(group, alt)

    cond do
      not ValueRules.manage?(access) or not Access.can?(access, :create_subgroups) ->
        {:error, :not_permitted}

      is_nil(config) ->
        {:error, :no_config}

      true ->
        files = groups(config)

        missing =
          Enum.reject(["public", "private"], &match?({:ok, _}, file_group(files, group, &1)))

        if missing == [] do
          {:ok, files}
        else
          Social.create_groups_quietly(
            profile,
            home(group, alt),
            Enum.map(missing, &group_attrs(&1, group)),
            @taken,
            fn made ->
              current = AppData.get_config(group, alt) || Repo.rollback(:no_config)

              files =
                missing
                |> Enum.zip(made)
                |> Enum.reduce(groups(current), fn {target, made}, acc ->
                  Map.put(acc, target, made.id)
                end)

              AppData.put_files(current, files)
              files
            end
          )
        end
    end
  end

  # Where new file groups go: the `.site` of a site, for the site's own app,
  # else the app's group.
  defp home(%Group{preset: :site} = group, nil), do: Social.get_site_group(group) || group
  defp home(%Group{} = group, _alt), do: group

  defp group_attrs("public", %Group{} = parent) do
    %{
      "name" => gettext("Files"),
      "description" =>
        gettext("Files sent with %{name}. Every member of that group opens them.",
          name: parent.name
        ),
      "description_format" => :markdown,
      "is_public" => false,
      "inherits_members" => not parent.is_root
    }
  end

  defp group_attrs("private", %Group{} = parent) do
    %{
      "name" => gettext("Private files"),
      "description" =>
        gettext("Files sent with %{name}. Only members of this group open them.",
          name: parent.name
        ),
      "description_format" => :markdown,
      "is_public" => false,
      "inherits_members" => false
    }
  end

  @doc """
  The file group of `target` ("public" or "private") as it stands now: one
  that left the app's group is missing, and a private one that is no longer
  closed is exposed, so nothing more goes into it. It stands right under the
  app's group, or under a sub-group of it that is no app, as a site's stand
  in its `.site`.
  """
  def file_group(files, %Group{id: app_group_id}, target) do
    with id when is_integer(id) <- Map.get(files, target),
         %Group{uses_api: false} = file_group <- Repo.get(Group, id),
         true <- in_app?(file_group, app_group_id) do
      if target == "private" and not Group.closed?(file_group),
        do: {:error, :files_exposed},
        else: {:ok, file_group}
    else
      _gone -> {:error, :files_missing}
    end
  end

  defp in_app?(%Group{parent_id: id}, id), do: true
  defp in_app?(%Group{parent_id: nil}, _app_group_id), do: false

  defp in_app?(%Group{parent_id: parent_id}, app_group_id) do
    match?(
      %Group{parent_id: ^app_group_id, uses_api: false, parent_value_id: nil, is_direct: false},
      Repo.get(Group, parent_id)
    )
  end

  @doc """
  Whether `profile` may send a file of `size` bytes and `type` for `slot` of
  `collection`, and where it goes. Returns `{:ok, upload}` to keep until the
  file has arrived (`store/3`).
  """
  def prepare(%Profile{} = profile, %Group{} = group, alt, collection, slot, file) do
    now = DateTime.utc_now(:second)
    config = AppData.get_config(group, alt)
    group = Repo.get!(Group, group.id)
    access = Access.for_profile(profile, group)
    rule = AppData.rule(config, collection)
    spec = Map.get(rule.uploads, slot)

    with :ok <- writable(rule, group, access, profile, now),
         %{} <- spec || {:error, :invalid_files},
         :ok <- fits_spec(spec, file),
         :ok <- room_for(config, group, alt, file.size),
         :ok <- outsider_room(profile, group, access),
         {:ok, file_group} <- file_group(groups(config), group, spec["target"]) do
      {:ok,
       %{
         app_group_id: group.id,
         alt_id: AppData.alt_id(alt),
         file_group_id: file_group.id,
         collection: collection,
         slot: slot,
         name: file.name,
         size: file.size,
         type: file.type,
         max_bytes: spec["max_bytes"]
       }}
    end
  end

  @doc """
  As `prepare/6`, for a picture of the app itself: its editors, and with
  `for: :place` a member who may make sub-groups here (a map's places). It
  goes into the public group, which is made if missing.
  """
  def prepare_image(%Profile{} = profile, %Group{} = group, alt, file, opts \\ []) do
    config = AppData.get_config(group, alt)
    group = Repo.get!(Group, group.id)
    access = Access.for_profile(profile, group)

    with :ok <- can_send(access, opts),
         :ok <- image_fits(file),
         {:ok, config, file_group} <- public_group(profile, group, alt, config),
         :ok <- room_for(config, group, alt, file.size) do
      {:ok,
       %{
         app_group_id: group.id,
         alt_id: AppData.alt_id(alt),
         file_group_id: file_group.id,
         collection: nil,
         slot: @image_slot,
         name: file.name,
         size: file.size,
         type: file.type,
         max_bytes: @max_image_bytes
       }}
    end
  end

  @doc """
  As `prepare_image/5`, for a picture or a video of the app itself: a picture
  up to #{div(@max_image_bytes, 1024 * 1024)} MB, a video as big as any file
  may be (`Storage.max_file_size/0`). Kept like a picture, with the same
  signed address.
  """
  def prepare_media(%Profile{} = profile, %Group{} = group, alt, file, opts \\ []) do
    if file.type in ValueAttachment.video_types(),
      do: prepare_kept(profile, group, alt, file, Storage.max_file_size(), opts),
      else: prepare_image(profile, group, alt, file, opts)
  end

  @doc """
  As `prepare_image/5`, for a document of the app itself (a PDF, a text of
  Word or LibreOffice, a presentation: `ValueAttachment.document_types/0`) up
  to #{div(@max_document_bytes, 1024 * 1024)} MB. Kept like a picture, and its
  signed address downloads it (`PostTemplates.Picture`). The App API's
  `uploadDocument` sends one (a site's documents), and so does what Potok
  imports (`SiteImport`). Editors only.
  """
  def prepare_document(%Profile{} = profile, %Group{} = group, alt, file) do
    if file.type in ValueAttachment.document_types(),
      do: prepare_kept(profile, group, alt, file, @max_document_bytes, []),
      else: {:error, :invalid_files}
  end

  defp prepare_kept(profile, group, alt, file, max_bytes, opts) do
    config = AppData.get_config(group, alt)
    group = Repo.get!(Group, group.id)
    access = Access.for_profile(profile, group)

    with :ok <- can_send(access, opts),
         :ok <- size_fits(file, max_bytes),
         {:ok, config, file_group} <- public_group(profile, group, alt, config),
         :ok <- room_for(config, group, alt, file.size) do
      {:ok,
       %{
         app_group_id: group.id,
         alt_id: AppData.alt_id(alt),
         file_group_id: file_group.id,
         collection: nil,
         slot: @image_slot,
         name: file.name,
         size: file.size,
         type: file.type,
         max_bytes: max_bytes
       }}
    end
  end

  # An app's own picture is for its editors; with `for: :place` also for a
  # member who may make sub-groups here, as a map's places take pictures.
  defp can_send(access, opts) do
    allowed =
      ValueRules.manage?(access) or
        (Keyword.get(opts, :for) == :place and access.member? and
           Access.can?(access, :create_subgroups))

    if allowed, do: :ok, else: {:error, :not_permitted}
  end

  defp image_fits(file) do
    if file.type in ValueAttachment.image_types() and file.size > 0 and
         file.size <= @max_image_bytes,
       do: :ok,
       else: {:error, :invalid_files}
  end

  defp size_fits(file, max_bytes) do
    if file.size > 0 and file.size <= max_bytes, do: :ok, else: {:error, :invalid_files}
  end

  # The public group of the app, made the first time a picture or a video
  # arrives when there is none, as a place can be added before its map's
  # editors saved anything. Its id goes into the config, which is made when
  # the app has none yet.
  defp public_group(profile, group, alt, config) do
    files = groups(config)

    case file_group(files, group, "public") do
      {:ok, file_group} ->
        {:ok, config, file_group}

      {:error, _missing} ->
        with {:ok, file_group} <-
               Social.create_groups_quietly(
                 profile,
                 home(group, alt),
                 [group_attrs("public", group)],
                 @taken,
                 fn [made] -> made end
               ),
             {:ok, config} <-
               AppData.ensure_files(
                 profile,
                 group,
                 alt,
                 Map.put(files, "public", file_group.id)
               ) do
          {:ok, config, file_group}
        end
    end
  end

  defp writable(rule, group, access, profile, now) do
    case ValueRules.write_block(rule, group, access, profile, now) do
      nil -> :ok
      block -> {:error, block}
    end
  end

  defp fits_spec(spec, file) do
    if file.size > 0 and file.size <= spec["max_bytes"] and
         ValueRules.accepts_type?(spec["types"], file.type),
       do: :ok,
       else: {:error, :invalid_files}
  end

  # All the files of one app together, as a form takes a gigabyte by default.
  defp room_for(config, group, alt, size) do
    used =
      case group_ids(config) do
        [] ->
          0

        file_group_ids ->
          from(a in ValueAttachment,
            join: v in Value,
            on: v.id == a.value_id,
            where:
              v.group_id in ^file_group_ids and v.collection == @files and
                fragment("? @> ?", v.data, type(^app_tag(group, alt), :map)),
            select: type(coalesce(sum(a.byte_size), 0), :integer)
          )
          |> Repo.one()
      end

    if used + size <= @max_app_bytes, do: :ok, else: {:error, :too_large}
  end

  defp outsider_room(_profile, _group, %Access{member?: true}), do: :ok

  defp outsider_room(%Profile{id: profile_id}, %Group{} = group, _access) do
    since = DateTime.add(DateTime.utc_now(), -3600, :second)

    sent =
      from(v in Value,
        where:
          v.creator_id == ^profile_id and v.is_data and v.inserted_at >= ^since and
            v.collection == @files and
            fragment("? @> ?", v.data, type(^%{"app" => group.id}, :map)),
        select: count()
      )
      |> Repo.one()

    if sent < @outsider_uploads_per_hour, do: :ok, else: {:error, :rate_limited}
  end

  defp app_tag(%Group{id: group_id}, alt), do: %{"app" => group_id, "alt" => AppData.alt_id(alt)}

  @doc """
  Records a file that arrived for `upload` (`prepare/6`): a data value in the
  file group with its attachment. `attrs` are the attachment's
  (`storage_key`, `filename`, `content_type`, `byte_size`).
  """
  def store(%Profile{} = profile, upload, attrs) do
    Repo.transaction(fn ->
      value =
        Repo.insert!(%Value{
          group_id: upload.file_group_id,
          creator_id: profile.id,
          is_data: true,
          collection: @files,
          content: "data:",
          content_format: :markdown,
          data: %{
            "app" => upload.app_group_id,
            "alt" => upload.alt_id,
            "collection" => upload.collection,
            "slot" => upload.slot,
            "response" => nil,
            "kept" => upload.slot == @image_slot
          }
        })

      %ValueAttachment{
        value_id: value.id,
        group_id: upload.file_group_id,
        profile_id: profile.id,
        storage_key: attrs.storage_key
      }
      |> ValueAttachment.changeset(Map.take(attrs, [:filename, :content_type, :byte_size]))
      |> Repo.insert()
      |> case do
        {:ok, attachment} -> attachment
        {:error, _changeset} -> Repo.rollback(:invalid_files)
      end
    end)
  end

  @doc """
  A file of this app, for `profile` who may open it
  (`Social.get_attachment_for_download/2`); nil for any other. An app runs for
  every viewer and its editors write it, so it gets the files sent with it and
  never another file its viewer happens to open: not one of a chat, of another
  group or of another app of the same group.
  """
  def get_file(%Profile{} = profile, %Group{} = group, alt, attachment_id) do
    with %ValueAttachment{} = attachment <-
           Social.get_attachment_for_download(profile, attachment_id),
         true <- of_app?(attachment, group, alt) do
      attachment
    else
      _not_theirs -> nil
    end
  end

  defp of_app?(%ValueAttachment{value_id: value_id}, group, alt) do
    Repo.exists?(
      from(v in Value,
        where:
          v.id == ^value_id and v.is_data and v.collection == @files and
            fragment("? @> ?", v.data, type(^app_tag(group, alt), :map))
      )
    )
  end

  @doc """
  The files a value names under each slot of its rule: each must have been sent
  by `profile` for that slot of this app, and belong to no other value
  (`value_id` is the value being changed, nil for a new one). Returns the ids
  of their data values; anything else rolls the transaction back.
  """
  def check_refs(rule, config, group, alt, data, profile, value_id)

  def check_refs(%{uploads: uploads, under: under}, config, group, alt, data, profile, value_id)
      when map_size(uploads) > 0 and is_list(under) do
    answers = get_in(data, under)
    answers = if is_map(answers), do: answers, else: %{}

    named =
      Enum.flat_map(uploads, fn {slot, %{"max_files" => max_files}} ->
        case Map.get(answers, slot) do
          nil ->
            []

          refs when is_list(refs) and length(refs) <= max_files ->
            Enum.map(refs, &{slot, file_id(&1)})

          _invalid ->
            Repo.rollback(:invalid_files)
        end
      end)

    if Enum.any?(named, fn {_slot, id} -> is_nil(id) end), do: Repo.rollback(:invalid_files)

    ids = Enum.map(named, &elem(&1, 1))
    file_group_ids = group_ids(config)

    found =
      from(a in ValueAttachment,
        join: v in Value,
        on: v.id == a.value_id,
        where:
          a.id in ^ids and a.profile_id == ^profile.id and v.collection == @files and
            v.group_id in ^file_group_ids,
        select: {a.id, v.id, v.data}
      )
      |> Repo.all()
      |> Map.new(fn {attachment_id, file_value_id, data} ->
        {attachment_id, {file_value_id, data}}
      end)

    Enum.map(named, fn {slot, id} ->
      case Map.get(found, id) do
        {file_value_id, %{"app" => app, "alt" => alt_ref, "slot" => ^slot} = file}
        when app == group.id ->
          if alt_ref == AppData.alt_id(alt) and file["response"] in [nil, value_id],
            do: file_value_id,
            else: Repo.rollback(:invalid_files)

        _not_theirs ->
          Repo.rollback(:invalid_files)
      end
    end)
    |> Enum.uniq()
  end

  def check_refs(_rule, _config, _group, _alt, _data, _profile, _value_id), do: []

  defp file_id(%{"file" => id}) when is_integer(id), do: id
  defp file_id(_ref), do: nil

  @doc "Gives the file values to `value`."
  def claim([], _value), do: :ok

  def claim(file_value_ids, %Value{id: value_id}) do
    from(v in Value,
      where: v.id in ^file_value_ids,
      update: [
        set: [
          data: fragment("jsonb_set(?, '{response}', to_jsonb(?::bigint))", v.data, ^value_id)
        ]
      ]
    )
    |> Repo.update_all([])

    :ok
  end

  @doc """
  As `claim/2` after a change: files the value no longer names are deleted.
  Only the file groups of `config` are read, where its files are: it runs on
  every change of a value, inside the transaction that holds its row.
  Returns the storage keys to delete once the transaction is through.
  """
  def reclaim(config, file_value_ids, %Value{id: value_id} = value) do
    claim(file_value_ids, value)

    case group_ids(config) do
      [] ->
        []

      file_group_ids ->
        from(v in Value,
          where:
            v.group_id in ^file_group_ids and v.collection == @files and
              v.id not in ^file_value_ids and
              fragment("? @> ?", v.data, type(^%{"response" => value_id}, :map))
        )
        |> delete_files()
    end
  end

  @doc """
  Deletes the files that belong to the values `ids` of the app whose config
  this is. Returns the storage keys to delete once the transaction is through.
  """
  def delete_for_values(_config, []), do: []

  def delete_for_values(config, ids) when is_list(ids) do
    case group_ids(config) do
      [] ->
        []

      file_group_ids ->
        from(v in Value,
          where:
            v.group_id in ^file_group_ids and v.collection == @files and
              fragment(
                "(? ->> 'response')::bigint = ANY(?)",
                v.data,
                type(^ids, {:array, :integer})
              )
        )
        |> delete_files()
    end
  end

  @doc """
  Deletes files sent more than a day before `now` that no value claimed, files
  whose value is gone, and kept files (an app's own pictures, videos and
  documents) that no saved description, article or config of the app names any
  more. Returns how many files were deleted.
  """
  def sweep(%DateTime{} = now \\ DateTime.utc_now()) do
    since = DateTime.add(now, -@unclaimed_for_seconds, :second)

    unclaimed_keys =
      from(v in Value,
        where:
          v.collection == @files and
            ((v.inserted_at < ^since and
                fragment(
                  "? ->> 'response' IS NULL AND COALESCE(? ->> 'kept', 'false') <> 'true'",
                  v.data,
                  v.data
                )) or
               fragment(
                 "? ->> 'response' IS NOT NULL AND NOT EXISTS (SELECT 1 FROM \"values\" r WHERE r.id = (? ->> 'response')::bigint)",
                 v.data,
                 v.data
               ))
      )
      |> delete_files()

    kept_keys = sweep_kept(since)

    keys = unclaimed_keys ++ kept_keys
    Storage.delete_later(keys)
    length(keys)
  end

  # A kept file survives while a saved description or app data of its app
  # names it: by its id (`/pictures/i/<id>`, what descriptions store) or by
  # its ageless token (`/pictures/<token>`, what an app's own code holds).
  # Anything else has been abandoned (a place never saved, a picture taken
  # out of a description, a deleted article) and goes after a day.
  defp sweep_kept(since) do
    kept =
      from(v in Value,
        where:
          v.collection == @files and v.inserted_at < ^since and
            fragment("? ->> 'kept' = 'true'", v.data),
        select: %{id: v.id, app: fragment("(? ->> 'app')::bigint", v.data)}
      )
      |> Repo.all()
      |> Enum.group_by(& &1.app)

    kept_keys =
      for {app_id, values} <- kept,
          is_integer(app_id),
          ids = app_reference_ids(app_id),
          value <- values,
          attachment =
            Repo.one(
              from a in ValueAttachment,
                where: a.value_id == ^value.id,
                select: %{id: a.id}
            ),
          is_map(attachment),
          not MapSet.member?(ids, attachment.id),
          do: value.id

    delete_files(from v in Value, where: v.id in ^kept_keys)
  end

  @picture_code ~r{/pictures/(?:i/)?([A-Za-z0-9_.-]+)}

  defp app_reference_ids(app_id) do
    (group_descriptions(app_id) ++ app_data_texts(app_id))
    |> Enum.reduce(MapSet.new(), &add_picture_ids/2)
  end

  # A description stores the file's id (`/pictures/i/<id>`, what descriptions
  # store now), while an app's own code keeps a signed address
  # (`/pictures/<token>`, which has no age). Both stand for the attachment.
  defp add_picture_ids(text, ids) when is_binary(text) do
    @picture_code
    |> Regex.scan(text, capture: :all_but_first)
    |> Enum.reduce(ids, fn [code], acc ->
      case Integer.parse(code) do
        {id, ""} when id > 0 -> MapSet.put(acc, id)
        _token -> put_verified_id(acc, code)
      end
    end)
  end

  defp add_picture_ids(_text, ids), do: ids

  defp put_verified_id(ids, code) do
    case Picture.verify(code) do
      {:ok, id} when is_integer(id) -> MapSet.put(ids, id)
      _not_a_picture -> ids
    end
  end

  # The descriptions of the app's group and every group below it, alternative
  # descriptions included: a map keeps its places and a feed its posts there.
  @subtree_descriptions_sql """
  WITH RECURSIVE tree AS (
    SELECT id, description FROM groups WHERE id = $1
    UNION ALL
    SELECT g.id, g.description FROM groups g JOIN tree t ON g.parent_id = t.id
  )
  SELECT description FROM tree WHERE description IS NOT NULL
  UNION ALL
  SELECT d.description FROM group_alt_descriptions d JOIN tree t ON d.group_id = t.id
  WHERE d.description IS NOT NULL
  """

  defp group_descriptions(app_id) do
    %{rows: rows} = Repo.query!(@subtree_descriptions_sql, [app_id])
    Enum.map(rows, fn [text] -> text end)
  end

  # The app's data values (configs, including a site's blocks and a form's
  # pictures), never the files themselves.
  defp app_data_texts(app_id) do
    from(v in Value,
      where:
        v.group_id == ^app_id and v.is_data == true and
          fragment("? IS DISTINCT FROM ?", v.collection, @files),
      select: fragment("?::text", v.data)
    )
    |> Repo.all()
  end

  # The rows go now and the keys come back, as the bytes may only go once the
  # transaction that deleted the rows is through.
  defp delete_files(query) do
    ids = query |> select([v], v.id) |> Repo.all()

    if ids == [] do
      []
    else
      keys =
        from(a in ValueAttachment, where: a.value_id in ^ids, select: a.storage_key)
        |> Repo.all()

      Repo.delete_all(from(v in Value, where: v.id in ^ids))
      keys
    end
  end
end
