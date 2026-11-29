defmodule PotokIde.Social.SiteImport do
  @moduledoc """
  Another site, read through the WordPress REST API (`SiteImport.WordPress`),
  made into a site of the Sajt app in a group that is already there: the
  group becomes a site, its posts articles of sections, their pictures and
  documents files of the app (`SiteBuilder`). The words come from the other
  site when the import runs; nothing of them is kept in Potok's code.

  This module has what any such import does. A layout of its own says which
  sections, pages, menus and home page the site gets (`SiteImport.MzDunav`).
  """

  require Logger

  alias PotokIde.{ImageMagick, Repo, Social}
  alias PotokIde.Social.{Access, AppData, Group, Profile, SiteBuilder}
  alias PotokIde.Social.SiteImport.{Html, WordPress}

  # The name of the alternative description a group's old text goes to.
  @park_name "Stranica"

  @picture_types %{
    "image/jpeg" => "jpeg",
    "image/png" => "png",
    "image/webp" => "webp",
    "image/gif" => "gif"
  }
  @picture_extensions %{
    ".jpg" => "image/jpeg",
    ".jpeg" => "image/jpeg",
    ".png" => "image/png",
    ".webp" => "image/webp",
    ".gif" => "image/gif"
  }
  @document_extensions %{
    ".pdf" => "application/pdf",
    ".doc" => "application/msword",
    ".docx" => "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    ".odt" => "application/vnd.oasis.opendocument.text",
    ".rtf" => "application/rtf",
    ".ppt" => "application/vnd.ms-powerpoint",
    ".pptx" => "application/vnd.openxmlformats-officedocument.presentationml.presentation",
    ".odp" => "application/vnd.oasis.opendocument.presentation"
  }

  @doc """
  The group `group_id` if `profile` may make a site of it and it is not one
  with sections already: `{:ok, group}`, or `{:error, :not_found}`,
  `{:error, :not_permitted}`, `{:error, :exists}`.
  """
  def target(%Profile{} = profile, group_id) when is_integer(group_id) do
    case Repo.get(Group, group_id) do
      nil ->
        {:error, :not_found}

      %Group{} = group ->
        cond do
          not Access.can?(profile, group, :edit_group) -> {:error, :not_permitted}
          group.preset == :site and has_sections?(group) -> {:error, :exists}
          true -> {:ok, group}
        end
    end
  end

  defp has_sections?(group) do
    case AppData.get_config(group, nil) do
      %{data: %{"sections" => [_ | _]}} -> true
      _other -> false
    end
  end

  @doc """
  Makes `group` a site as its editor would on Uredi grupu (its old text, if
  it had one, goes to an alternative description only admins see), and lets
  guests read it as the site it came from let everyone; whether the group is
  public stays as it was. The picture at `picture` becomes the group's
  picture when the group had none of its own (its kind's, or none). A group
  that is a site already stays one. `{:ok, site}`.
  """
  def take_over(%Profile{} = profile, %Group{} = group, picture \\ nil) do
    with {:ok, site, picture?} <- make_site(profile, group),
         {:ok, site} <- Social.update_group(profile, site, %{"description_for_guests" => true}) do
      case picture && picture? && cover_url(picture) do
        url when is_binary(url) ->
          Social.update_group(profile, site, %{"group_picture_url" => url})

        _none ->
          {:ok, site}
      end
    end
  end

  defp make_site(_profile, %Group{preset: :site, uses_api: true} = group), do: {:ok, group, false}

  defp make_site(profile, group) do
    with {:ok, plan} <- Social.preview_group_preset_change(profile, group, "site", @park_name),
         {:ok, %{group: site}} <- Social.change_group_preset(profile, group, "site", @park_name) do
      {:ok, site, plan.picture == :replace}
    else
      {:error, reason} -> {:error, {:kind, reason}}
    end
  end

  # ---------
  # Files
  # ---------

  @doc """
  Which of `refs` (`{:image, url}` and `{:link, url}`) are files to copy:
  `{:image, url}` for pictures, `{:document, url}` for links to documents
  (by the media of the site, or the file's extension), each once, by the
  address of the file itself (`Html.full_size/1`).
  """
  def files(refs, media) do
    documents =
      for item <- media,
          item["mime_type"] in Map.values(@document_extensions),
          into: MapSet.new(),
          do: item["source_url"]

    refs
    |> Enum.flat_map(fn
      {:image, url} ->
        [{:image, Html.full_size(url)}]

      {:link, url} ->
        file = Html.full_size(url)

        cond do
          file in documents or Map.has_key?(@document_extensions, extension(file)) ->
            [{:document, file}]

          Map.has_key?(@picture_extensions, extension(file)) ->
            [{:image, file}]

          true ->
            []
        end
    end)
    |> Enum.uniq()
  end

  @doc """
  Downloads `files` into `dir` and readies them: a picture turned upright,
  without what the camera wrote into it (place, device) and no bigger than
  2400 px; a document as it is, if it is what its name says. Returns
  `%{url => %{path:, type:, name:}}` for those that came. What did not come
  is logged and left out: its article keeps the other site's address.
  """
  def download(files, dir) do
    files
    |> Enum.with_index()
    |> Enum.reduce(%{}, fn {{kind, url}, index}, ready ->
      case download_one(kind, url, Path.join(dir, "f#{index}")) do
        {:ok, file} ->
          Map.put(ready, url, file)

        {:error, reason} ->
          Logger.warning("Site import: #{url} not copied: #{inspect(reason)}")
          ready
      end
    end)
  end

  defp download_one(:image, url, base) do
    with {:ok, type} <- WordPress.download(url, base),
         type = picture_type(type, url),
         format when is_binary(format) <- Map.get(@picture_types, type, {:error, :not_a_picture}) do
      ready(format, base, type, url)
    end
  end

  defp download_one(:document, url, base) do
    type = Map.get(@document_extensions, extension(url))

    with {:ok, _served} <- WordPress.download(url, base),
         :ok <- looks_like(type, base) do
      {:ok, %{path: base, type: type, name: file_name(url)}}
    end
  end

  defp picture_type(type, url) do
    if Map.has_key?(@picture_types, type),
      do: type,
      else: Map.get(@picture_extensions, extension(url), type)
  end

  # A moving GIF stays as it came; the rest are drawn again, which also
  # leaves out what the camera wrote. The format is named, so ImageMagick
  # never guesses another from the bytes.
  defp ready("gif", base, type, url) do
    File.rename!(base, base <> ".gif")
    {:ok, %{path: base <> ".gif", type: type, name: file_name(url)}}
  end

  defp ready(format, base, type, url) do
    out = base <> "." <> format

    case ImageMagick.run([
           "#{format}:#{base}[0]",
           "-auto-orient",
           "-strip",
           "-resize",
           "2400x2400>",
           "-quality",
           "85",
           "#{format}:#{out}"
         ]) do
      {:ok, _output} -> {:ok, %{path: out, type: type, name: file_name(url)}}
      {:error, reason} -> {:error, {:picture, reason}}
    end
  end

  # The first bytes of a document say what it is; a name can lie.
  defp looks_like(type, path) do
    head = File.open!(path, [:read, :binary], &IO.binread(&1, 8))

    ok? =
      case type do
        "application/pdf" -> match?("%PDF" <> _, head)
        "application/rtf" -> match?("{\\rtf" <> _, head)
        "application/msword" -> match?(<<0xD0, 0xCF, 0x11, 0xE0, _::binary>>, head)
        "application/vnd.ms-powerpoint" -> match?(<<0xD0, 0xCF, 0x11, 0xE0, _::binary>>, head)
        nil -> false
        _zip_based -> match?("PK" <> _, head)
      end

    if ok?, do: :ok, else: {:error, :not_what_its_name_says}
  end

  defp extension(url),
    do:
      url
      |> URI.parse()
      |> Map.get(:path, "")
      |> to_string()
      |> Path.extname()
      |> String.downcase()

  defp file_name(url) do
    url |> URI.parse() |> Map.get(:path, "") |> to_string() |> Path.basename() |> URI.decode()
  end

  @doc """
  Puts the downloaded files among the app's public files of `site`:
  `{:ok, %{url => address}}`.
  """
  def upload(%Profile{} = profile, %Group{} = site, downloaded) do
    Enum.reduce_while(downloaded, {:ok, %{}}, fn {url, file}, {:ok, copies} ->
      uploaded =
        if String.starts_with?(file.type, "image/"),
          do: SiteBuilder.upload_image(profile, site, file.path, file.type),
          else: SiteBuilder.upload_document(profile, site, file.path, file.name, file.type)

      case uploaded do
        {:ok, address} -> {:cont, {:ok, Map.put(copies, url, address)}}
        {:error, reason} -> {:halt, {:error, {:upload, url, reason}}}
      end
    end)
  end

  @doc """
  A copy of the picture at `path` (one `download/2` readied) fit for a
  group's picture, which is kept as a data URL of at most a megabyte: at most
  1200 px, on white where it was clear. Its path, or nil.
  """
  def cover_file(path) do
    out = path <> ".cover.jpg"

    case ImageMagick.run([
           path <> "[0]",
           "-auto-orient",
           "-strip",
           "-resize",
           "1200x1200>",
           "-background",
           "white",
           "-flatten",
           "-quality",
           "80",
           "jpeg:" <> out
         ]) do
      {:ok, _output} -> out
      {:error, _reason} -> nil
    end
  end

  @doc "`cover_file/1` as a data URL, or nil."
  def cover_url(path) do
    case cover_file(path) do
      nil -> nil
      out -> SiteBuilder.data_url(out)
    end
  end

  # ---------
  # Posts
  # ---------

  @doc """
  The posts with their blocks and the addresses they use, oldest first:
  `%{post:, blocks:, refs:, featured:}`; `featured` is the address of the
  post's picture, if it has one (WordPress shows it above the post).
  """
  def read_posts(posts, media, base) do
    sources = Map.new(media, &{&1["id"], &1["source_url"]})

    posts
    |> Enum.sort_by(&{&1["date_gmt"], &1["id"]})
    |> Enum.map(fn post ->
      {blocks, refs} = Html.convert(get_in(post, ["content", "rendered"]) || "", base: base)
      featured = sources[post["featured_media"]]
      refs = if featured, do: [{:image, featured} | refs], else: refs
      %{post: post, blocks: blocks, refs: refs, featured: featured}
    end)
  end

  @doc """
  Writes the posts (`read_posts/3`) as articles: each in the section
  `section_of.(post)` gives (nil leaves it out), published when it was, with
  its picture as the article's card and on top when its words have no
  picture. Links to other posts lead to their articles in `site`, links to
  files to the copies (`copies`, from `upload/3`; `downloaded` has their
  files for the cards). `{:ok, %{post_id => group}}`.
  """
  def write_posts(profile, site, read, section_of, copies, downloaded) do
    read = Enum.filter(read, &section_of.(&1.post))

    with {:ok, written} <-
           Enum.reduce_while(read, {:ok, %{}}, fn item, {:ok, written} ->
             case write_post(profile, item, section_of.(item.post), copies, downloaded) do
               {:ok, group} -> {:cont, {:ok, Map.put(written, item.post["id"], group)}}
               {:error, reason} -> {:halt, {:error, {:post, item.post["slug"], reason}}}
             end
           end) do
      link_posts(profile, site, read, written, copies)
    end
  end

  defp write_post(profile, item, section, copies, downloaded) do
    blocks = item.blocks

    blocks =
      if item.featured && not Enum.any?(blocks, &picture?/1),
        do: [picture_block(item.featured) | blocks],
        else: blocks

    cover =
      with url when is_binary(url) <- item.featured,
           %{path: path} <- downloaded[Html.full_size(url)],
           do: cover_file(path),
           else: (_none -> nil)

    SiteBuilder.write(profile, %{
      parent: section,
      kind: "article",
      name: Html.text(get_in(item.post, ["title", "rendered"]) || "") |> String.slice(0, 120),
      excerpt: "",
      blocks: Html.rewrite(blocks, resolver(copies, %{}, nil)),
      at: published_at(item.post),
      cover: cover
    })
  end

  # Once every article is there, the posts that link to another post are
  # written again with the link to its article.
  defp link_posts(profile, site, read, written, copies) do
    articles = Map.new(read, &{post_key(&1.post["link"]), written[&1.post["id"]]})
    resolve = resolver(copies, articles, site)

    read
    |> Enum.filter(fn item ->
      Enum.any?(item.refs, fn
        {:link, url} -> Map.has_key?(articles, post_key(url))
        _picture -> false
      end)
    end)
    |> Enum.reduce_while({:ok, written}, fn item, {:ok, written} ->
      group = written[item.post["id"]]
      blocks = item.blocks

      blocks =
        if item.featured && not Enum.any?(blocks, &picture?/1),
          do: [picture_block(item.featured) | blocks],
          else: blocks

      case SiteBuilder.rewrite(profile, group, "article", "", Html.rewrite(blocks, resolve)) do
        {:ok, group} -> {:cont, {:ok, Map.put(written, item.post["id"], group)}}
        {:error, reason} -> {:halt, {:error, {:link, item.post["slug"], reason}}}
      end
    end)
  end

  @doc """
  How an address of the other site is written in Potok: a copied file by
  its copy, a post by its article in `site` (`articles` by `post_key/1`),
  anything else as it was.
  """
  def resolver(copies, articles, site) do
    fn
      :image, url ->
        Map.get(copies, Html.full_size(url), url)

      :link, url ->
        cond do
          address = copies[Html.full_size(url)] -> address
          group = site && articles[post_key(url)] -> article_url(site, group)
          true -> url
        end
    end
  end

  @doc "The address of an article as the app puts it in the address bar."
  def article_url(%Group{id: site_id}, %Group{id: id}),
    do: PotokIdeWeb.Endpoint.url() <> "/groups/#{site_id}?at=#{id}"

  @doc "A post's address without its scheme, query and closing slash, to compare links."
  def post_key(nil), do: nil

  def post_key(url) do
    uri = URI.parse(url)
    "#{uri.host}#{String.trim_trailing(uri.path || "", "/")}" |> String.downcase()
  end

  defp picture?(%{"type" => type}) when type in ["image", "gallery", "cover"], do: true

  defp picture?(%{"type" => "columns", "columns" => columns}),
    do: Enum.any?(List.flatten(columns), &picture?/1)

  defp picture?(_block), do: false

  defp picture_block(url),
    do: %{"type" => "image", "src" => url, "alt" => "", "caption" => "", "align" => "wide"}

  defp published_at(post) do
    with gmt when is_binary(gmt) <- post["date_gmt"],
         {:ok, naive} <- NaiveDateTime.from_iso8601(gmt) do
      naive |> DateTime.from_naive!("Etc/UTC") |> DateTime.truncate(:second)
    else
      _other -> DateTime.utc_now(:second)
    end
  end
end
