defmodule PotokIde.Social.SiteImport.MzDunav do
  @moduledoc """
  The site of the Zbor građana of Mesna zajednica Dunav in Novi Sad,
  https://mzdunav.rs/ (WordPress), as a site of the Sajt app in the group of
  MZ Dunav that is already in Potok (`SiteImport`).

  It is laid out as theirs is: a home page with a welcome, who they are,
  their pictures, what they do, their news and memories, their minutes and an
  invitation to write; the sections Novosti and Sećanja, one article per
  post, and three pages: O nama, Dokumenti, Kontakt. The words, pictures and
  minutes are read from their site when it runs and copied into Potok; this
  module holds only the layout and the links of their footer, which the API
  does not give. Sajt has no contact form, so the sentence that sent readers
  to theirs points to Instagram and Potok instead.

  A profile that may edit the group runs it, and is the author of what it
  makes. On a release:

      bin/potok_ide rpc 'PotokIde.Social.SiteImport.MzDunav.start(<group id>, "email", "username")'

  and `remove/1` with the group's id takes the sections it made away again.
  """

  import Ecto.Query

  require Logger

  alias PotokIde.{Repo, Social}

  alias PotokIde.Social.{
    AppData,
    AppFiles,
    Group,
    Profile,
    SiteBuilder,
    SiteDoc,
    SiteImport,
    ValueAttachment
  }

  alias PotokIde.Social.SiteImport.{Html, WordPress}
  alias PotokIdeWeb.PostTemplates.Picture

  @base "https://mzdunav.rs/"
  @title "MZ Dunav"
  @instagram {"Naša insta stranica", "https://www.instagram.com/dunav.nszbor/"}

  @zbor_sites [
    {"NS Zborovi", "https://nszbor.org/"},
    {"Zbor Žitni trg", "https://zborzitnitrg.rs/"},
    {"Kovilj", "https://linktr.ee/mzkovilj"}
  ]

  @zbor_networks [
    {"Zbor građana Novog Naselja", "https://www.instagram.com/nnzbor/"},
    {"Zbor građana Futog", "https://www.instagram.com/zbor_gradjana_futog/"},
    {"MZ Detelinara zbor", "https://www.instagram.com/nszbor.detelinara/"},
    {"MZ Kovilj zbor", "https://www.instagram.com/mz_kovilj_zbor/"},
    {"Zbor MZ narodni heroji", "https://www.instagram.com/zbor_mz_narodni_heroji/"},
    {"Zbor MZ Petrovaradin", "https://www.instagram.com/nszbor.petrovaradin/"},
    {"Zbor MZ Sremska Kamenica", "https://www.instagram.com/zborsremskakamenica/"}
  ]

  # Their category's slug → the section its posts go to.
  @categories %{"novosti" => :news, "secanja" => :memories}

  # What stands instead of the sentence that sent readers to their contact
  # form, in their voice.
  @write_to_us "Pišite nam na našoj Instagram stranici ili ovde, u aplikaciji Potok."

  @doc """
  Makes the group `group_id` the site of MZ Dunav as the profile `username`
  of the account `email` (the account's current profile when nil):
  `{:ok, %{site:, url:, articles:, pages:, files:}}` or `{:error, reason}`:
  `:no_account`, `:no_profile`, `:username_taken`, `:not_found`,
  `:not_permitted` (the profile may not edit the group), `:exists` (it is a
  site with sections already), or what failed on the way. Nothing in the
  group changes until their site has answered and its files have come. It
  runs in Serbian (`SiteBuilder.in_site_language/1`).
  """
  def create(group_id, email, username \\ nil, opts \\ []) do
    SiteBuilder.in_site_language(fn -> make(group_id, email, username, opts) end)
  end

  defp make(group_id, email, username, opts) do
    base = opts[:base] || @base

    with {:ok, profile} <- SiteBuilder.profile(email, username),
         {:ok, group} <- SiteImport.target(profile, group_id),
         {:ok, wp} <- WordPress.fetch(base) do
      dir = Path.join(System.tmp_dir!(), "site-import-#{System.unique_integer([:positive])}")
      File.mkdir_p!(dir)

      try do
        build(profile, group, wp, base, dir)
      after
        File.rm_rf(dir)
      end
    end
  end

  @doc """
  `create/4` in a task of the app's own, logging how it went: what an `rpc`
  on a release starts, so that a dropped connection does not stop it.
  """
  def start(group_id, email, username \\ nil) do
    Task.Supervisor.start_child(PotokIde.TaskSupervisor, fn ->
      case create(group_id, email, username) do
        {:ok, report} -> Logger.info("MZ Dunav site done: #{inspect(report)}")
        {:error, reason} -> Logger.error("MZ Dunav site failed: #{inspect(reason)}")
      end
    end)
  end

  @doc """
  Takes away the sections of the site in `group_id` with everything below
  them, as the profile that made each, and leaves the site's settings empty.
  The group stays a site; its kind goes back on Uredi grupu, where its old
  text waits as an alternative description. `{:ok, deleted, kept}`, or
  `{:error, :not_found}` / `{:error, :not_a_site}`.
  """
  def remove(group_id) when is_integer(group_id) do
    case Repo.get(Group, group_id) do
      nil ->
        {:error, :not_found}

      %Group{preset: :site} = site ->
        case AppData.get_config(site, nil) do
          nil ->
            {:ok, 0, 0}

          config ->
            ids = for %{"id" => id} <- config.data["sections"] || [], do: id
            sections = Enum.flat_map(ids, &List.wrap(Repo.get(Group, &1)))

            {deleted, kept} =
              Enum.reduce(sections, {0, 0}, fn section, {deleted, kept} ->
                {d, k} = SiteBuilder.delete_tree(Repo.get!(Profile, section.creator_id), section)
                {deleted + d, kept + k}
              end)

            owner = Repo.get!(Profile, config.creator_id)

            {:ok, _config} =
              SiteBuilder.save_config(owner, site, %{"v" => 1}, config.lock_version)

            {:ok, deleted, kept}
        end

      %Group{} ->
        {:error, :not_a_site}
    end
  end

  @doc """
  Turns the list of minutes on the page Dokumenti of the site `site_id`
  (what an import wrote before the block of documents: links to the copies
  in Potok) into a block of documents, with each file's name, size and kind,
  as the page's author; then brings the site's app to Potok's newest build,
  which knows that block. On a release:

      bin/potok_ide rpc 'IO.inspect(PotokIde.Social.SiteImport.MzDunav.upgrade_documents(<id>))'

  `{:ok, %{page: id, documents: count, app: :refreshed | :up_to_date}}`, or
  `{:error, reason}`: `:not_found`, `:not_a_site`, `:no_page`, `:no_list`
  (the page holds no such list, as after an earlier upgrade).
  """
  def upgrade_documents(site_id) when is_integer(site_id) do
    with %Group{preset: :site} = site <- Repo.get(Group, site_id) || {:error, :not_found},
         {:ok, page} <- documents_page(site),
         {:ok, marker} <- marker(page),
         {:ok, blocks, count} <- documents_from_list(marker["blocks"] || []),
         author = Repo.get!(Profile, page.creator_id),
         {:ok, page} <-
           SiteBuilder.rewrite(author, page, "page", marker["excerpt"] || "", blocks),
         {:ok, app} <- refresh(author, site) do
      {:ok, %{page: page.id, documents: count, app: app}}
    else
      %Group{} -> {:error, :not_a_site}
      {:error, reason} -> {:error, reason}
    end
  end

  defp documents_page(site) do
    ids =
      case AppData.get_config(site, nil) do
        %{data: %{"sections" => sections}} ->
          for %{"kind" => "pages", "id" => id} <- sections, do: id

        _none ->
          []
      end

    case Repo.one(
           from(g in Group,
             where: g.parent_id in ^ids and g.name == "Dokumenti",
             order_by: g.id,
             limit: 1
           )
         ) do
      nil -> {:error, :no_page}
      page -> {:ok, page}
    end
  end

  defp marker(%Group{description: description}) do
    with [_all, json] <- Regex.run(~r/^<!--potok-site (\{.*?\})-->/s, description || ""),
         {:ok, marker} <- Jason.decode(json) do
      {:ok, marker}
    else
      _other -> {:error, :no_list}
    end
  end

  # A list whose every item links to a document kept in Potok becomes a block
  # of documents; the other blocks stay as they are.
  defp documents_from_list(blocks) do
    {blocks, count} =
      Enum.map_reduce(blocks, 0, fn
        %{"type" => "list", "items" => [_ | _] = items} = block, count ->
          files = Enum.map(items, &file_from_link/1)

          if Enum.all?(files),
            do: {%{"type" => "files", "items" => files}, count + length(files)},
            else: {block, count}

        block, count ->
          {block, count}
      end)

    if count > 0, do: {:ok, blocks, count}, else: {:error, :no_list}
  end

  defp file_from_link(item) do
    with [_all, href, label] <- Regex.run(~r/^\s*<a href="([^"]*)">(.*?)<\/a>\s*$/s, item),
         href = Html.text(href),
         "/pictures/" <> token <- URI.parse(href).path || "",
         {:ok, id} <- Picture.verify(token),
         %ValueAttachment{} = file <- Repo.get(ValueAttachment, id) do
      file_item(href, Html.text(label), file.filename, file.byte_size)
    else
      _other -> nil
    end
  end

  defp refresh(editor, site) do
    case Social.refresh_app(editor, site) do
      {:ok, _refreshed} -> {:ok, :refreshed}
      {:error, :up_to_date} -> {:ok, :up_to_date}
      {:error, reason} -> {:error, {:refresh, reason}}
    end
  end

  # ---------
  # Making it
  # ---------

  defp build(profile, group, wp, base, dir) do
    home = home(wp.pages, base)
    read = SiteImport.read_posts(wp.posts, wp.media, base)
    logo = media_url(wp.media, "mz-dunav-logo")
    hero = media_url(wp.media, "header")

    refs =
      Enum.flat_map(read, & &1.refs) ++
        home.refs ++ for(url <- [logo, hero], url != nil, do: {:image, url})

    downloaded = refs |> SiteImport.files(wp.media) |> SiteImport.download(dir)
    logo_path = logo && get_in(downloaded, [Html.full_size(logo), :path])
    section_of = section_of(wp.categories)

    with {:ok, site} <- SiteImport.take_over(profile, group, logo_path),
         {:ok, sections} <-
           SiteBuilder.sections(profile, site,
             pages: "Stranice",
             news: "Novosti",
             memories: "Sećanja"
           ),
         {:ok, first} <-
           SiteBuilder.save_config(
             profile,
             site,
             config(sections, %{}, home, %{}, nil),
             revision(site)
           ),
         {:ok, _files} <- AppFiles.ensure_groups(profile, site, nil),
         {:ok, copies} <- SiteImport.upload(profile, site, downloaded),
         {:ok, articles} <-
           SiteImport.write_posts(
             profile,
             site,
             read,
             &Map.get(sections, section_of.(&1)),
             copies,
             downloaded
           ),
         {:ok, pages} <- write_pages(profile, sections.pages, home, copies, downloaded),
         urls = %{
           logo: logo && copies[Html.full_size(logo)],
           hero: hero && copies[Html.full_size(hero)]
         },
         {:ok, _config} <-
           SiteBuilder.save_config(
             profile,
             site,
             config(sections, pages, home, copies, urls),
             first.lock_version
           ) do
      {:ok,
       %{
         site: site.id,
         url: PotokIdeWeb.Endpoint.url() <> "/groups/#{site.id}",
         articles: map_size(articles),
         pages: map_size(pages),
         files: map_size(copies)
       }}
    end
  end

  # The config's revision when the group has one (a site already, without
  # sections), nil for the first.
  defp revision(site) do
    case AppData.get_config(site, nil) do
      %{lock_version: version} -> version
      nil -> nil
    end
  end

  defp section_of(categories) do
    slugs = Map.new(categories, &{&1["id"], &1["slug"]})

    fn post ->
      (post["categories"] || [])
      |> Enum.map(&Map.get(@categories, slugs[&1]))
      |> Enum.find(& &1)
    end
  end

  defp media_url(media, name) do
    Enum.find_value(media, fn item ->
      url = item["source_url"] || ""
      file = url |> URI.parse() |> Map.get(:path, "") |> to_string() |> Path.basename()

      if String.starts_with?(item["mime_type"] || "", "image/") and
           Path.rootname(file) == name,
         do: url
    end)
  end

  # ---------
  # Their home page
  # ---------

  # The parts of their home page (a page of the Themify builder, its rows
  # named by the menu's anchors): the welcome, who they are with their
  # pictures, what they do, the minutes, the invitation to write. A row that
  # is not there any more is left out, and the log says so.
  defp home(pages, base) do
    page = Enum.find(pages, &(&1["slug"] == "naslovna"))
    rows = if page, do: rows(get_in(page, ["content", "rendered"]) || "", base), else: %{}

    for name <- ~w(home onama aktivnosti dokumenti kontakt), not Map.has_key?(rows, name) do
      Logger.warning("MZ Dunav site: their home page has no part #{name}")
    end

    hero = parts(rows["home"]) |> List.first()
    about = parts(rows["onama"]) |> List.first()
    gallery = galleries(rows["onama"])
    documents = documents(rows["dokumenti"])

    %{
      hero: hero,
      about: about,
      gallery: gallery,
      activities: parts(rows["aktivnosti"]),
      documents: documents,
      contact: parts(rows["kontakt"]) |> List.first() |> no_form(),
      at: published_at(page),
      refs:
        Enum.map(gallery, &{:image, &1}) ++
          Enum.map(documents, fn {_label, url} -> {:link, url} end)
    }
  end

  defp rows(html, base) do
    html
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(~s([class*="tb_section-"]))
    |> Enum.reduce(%{}, fn row, rows ->
      class = row |> LazyHTML.attribute("class") |> List.first("")

      case Regex.run(~r/\btb_section-([a-z0-9_-]+)/, class) do
        [_all, name] ->
          {blocks, _refs} = Html.convert(LazyHTML.to_html(row), base: base)
          Map.put_new(rows, name, blocks)

        nil ->
          rows
      end
    end)
  end

  # A row's blocks under each heading, `%{title:, blocks:}`, without the
  # decorations (single pictures) and galleries.
  defp parts(nil), do: []

  defp parts(blocks) do
    blocks
    |> Enum.reject(&(&1["type"] in ["image", "gallery", "separator"]))
    |> Enum.chunk_while(
      nil,
      fn
        %{"type" => "heading", "text" => title}, nil ->
          {:cont, %{title: title, blocks: []}}

        %{"type" => "heading", "text" => title}, part ->
          {:cont, finish(part), %{title: title, blocks: []}}

        block, nil ->
          {:cont, %{title: "", blocks: [block]}}

        block, part ->
          {:cont, %{part | blocks: [block | part.blocks]}}
      end,
      fn
        nil -> {:cont, nil}
        part -> {:cont, finish(part), nil}
      end
    )
  end

  # A heading's text is inline HTML; the home page's blocks show plain words.
  defp finish(part), do: %{part | title: Html.text(part.title), blocks: Enum.reverse(part.blocks)}

  defp galleries(nil), do: []

  defp galleries(blocks) do
    for %{"type" => "gallery", "images" => images} <- blocks, image <- images, do: image["src"]
  end

  defp documents(nil), do: []

  defp documents(blocks) do
    for %{"type" => "paragraph", "text" => text} <- blocks,
        [_all, href, label] <- Regex.scan(~r/<a href="([^"]*)">(.*?)<\/a>/s, text),
        do: {Html.text(label), Html.text(href)}
  end

  # Their invitation sent readers to a contact form, which a site in Potok
  # has not.
  defp no_form(nil), do: nil

  defp no_form(part) do
    blocks =
      Enum.map(part.blocks, fn
        %{"type" => "paragraph", "text" => text} = block ->
          %{
            block
            | "text" => Regex.replace(~r/[^.!?<>]*\bform[^.!?]*[.!?]/iu, text, @write_to_us)
          }

        block ->
          block
      end)

    %{part | blocks: blocks}
  end

  defp published_at(nil), do: DateTime.utc_now(:second)

  defp published_at(page) do
    with gmt when is_binary(gmt) <- page["date_gmt"],
         {:ok, naive} <- NaiveDateTime.from_iso8601(gmt) do
      naive |> DateTime.from_naive!("Etc/UTC") |> DateTime.truncate(:second)
    else
      _other -> DateTime.utc_now(:second)
    end
  end

  # ---------
  # Pages
  # ---------

  defp write_pages(profile, section, home, copies, downloaded) do
    resolve = SiteImport.resolver(copies, %{}, nil)

    pages =
      [
        about: {"O nama", about_blocks(home)},
        documents: {"Dokumenti", documents_blocks(home, copies, downloaded)},
        contact: {"Kontakt", contact_blocks(home)}
      ]
      |> Enum.reject(fn {_key, {_name, blocks}} -> blocks == [] end)

    pages
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, %{}}, fn {{key, {name, blocks}}, index}, {:ok, written} ->
      case SiteBuilder.write(profile, %{
             parent: section,
             kind: "page",
             name: name,
             excerpt: "",
             blocks: Html.rewrite(blocks, resolve),
             at: DateTime.add(home.at, index, :second)
           }) do
        {:ok, group} -> {:cont, {:ok, Map.put(written, key, group)}}
        {:error, reason} -> {:halt, {:error, {:page, name, reason}}}
      end
    end)
  end

  defp about_blocks(home) do
    about = if home.about, do: home.about.blocks, else: []

    gallery =
      case home.gallery do
        [] ->
          []

        images ->
          [
            %{
              "type" => "gallery",
              "look" => "slides",
              "images" => Enum.map(images, &%{"src" => &1, "alt" => "", "caption" => ""})
            }
          ]
      end

    activities =
      Enum.flat_map(home.activities, fn part ->
        [%{"type" => "heading", "level" => 2, "text" => escape(part.title)} | part.blocks]
      end)

    if about == [] and activities == [], do: [], else: about ++ gallery ++ activities
  end

  defp documents_blocks(%{documents: []}, _copies, _downloaded), do: []

  # Their minutes as a block of documents, each by its copy in Potok; one that
  # did not come keeps their address, as a link of the block.
  defp documents_blocks(%{documents: documents}, copies, downloaded) do
    items =
      Enum.map(documents, fn {label, url} ->
        file = Html.full_size(url)

        case {copies[file], downloaded[file]} do
          {address, %{path: path, name: name}} when is_binary(address) ->
            file_item(address, label, name, File.stat!(path).size)

          _not_copied ->
            name = url |> URI.parse() |> Map.get(:path, "") |> to_string() |> Path.basename()
            file_item(url, label, URI.decode(name), 0)
        end
      end)

    [heading_of_documents(), %{"type" => "files", "items" => items}]
  end

  # A heading of its own, as the page also stands on the home page, where the
  # page's name is not shown.
  defp heading_of_documents,
    do: %{"type" => "heading", "level" => 2, "text" => "Zapisnici sa zborova"}

  defp file_item(url, label, name, size),
    do: %{
      "url" => url,
      "label" => label,
      "name" => name,
      "size" => size,
      "kind" => SiteDoc.file_kind(name)
    }

  defp contact_blocks(%{contact: nil}), do: []

  defp contact_blocks(%{contact: contact}) do
    {label, url} = @instagram
    contact.blocks ++ [%{"type" => "buttons", "items" => [%{"label" => label, "url" => url}]}]
  end

  # ---------
  # The config: look, menus, home page
  # ---------

  defp config(sections, pages, home, copies, urls) do
    urls = urls || %{}
    section = &%{"type" => "section", "id" => sections[&1].id}
    item = &(pages[&1] && %{"type" => "item", "id" => pages[&1].id})
    # Who they are stands in the hero and the footer; their header shows only
    # the logo and the menu, which then fits on one line.
    tagline = if home.hero, do: plain(home.hero.blocks), else: ""

    %{
      "v" => 1,
      "public" => true,
      "rules" => %{},
      "site" => %{
        "title" => @title,
        "tagline" => "",
        "logo" => urls[:logo] || "",
        "footerText" => ""
      },
      "theme" => %{
        "id" => "portal",
        "accent" => "#037985",
        "accentDark" => "#52c2cd",
        "background" => nil,
        "text" => nil,
        "backgroundDark" => nil,
        "textDark" => nil,
        "headingFont" => "montserrat",
        "bodyFont" => "noto-sans",
        "baseSize" => 17,
        "width" => "normal",
        "radius" => "large",
        "headerLayout" => "left",
        "menuPlace" => "inline",
        "sticky" => true,
        "sidebar" => "none",
        "footerColumns" => 3
      },
      "sections" => [
        %{"id" => sections.pages.id, "kind" => "pages", "style" => "list", "perPage" => 20},
        %{"id" => sections.news.id, "kind" => "articles", "style" => "cards", "perPage" => 12},
        %{"id" => sections.memories.id, "kind" => "articles", "style" => "list", "perPage" => 12}
      ],
      "menus" => %{
        "main" =>
          menu([
            {"m1", "Naslovna", %{"type" => "home"}},
            {"m2", "O nama", item.(:about)},
            {"m3", "Novosti", section.(:news)},
            {"m4", "Sećanja", section.(:memories)},
            {"m5", "Dokumenti", item.(:documents)},
            {"m6", "Kontakt", item.(:contact)}
          ]),
        "footer" =>
          menu([
            {"f1", "O nama", item.(:about)},
            {"f2", "Dokumenti", item.(:documents)},
            {"f3", "Kontakt", item.(:contact)}
          ])
      },
      "home" =>
        if(map_size(pages) > 0, do: home_blocks(home, section, item, copies, urls), else: []),
      "sidebar" => [],
      "footer" => footer(tagline),
      "editorRoles" => [],
      "hiddenComments" => [],
      "commentsOnPages" => false
    }
  end

  defp menu(items) do
    for {id, label, target} <- items,
        target != nil,
        do: %{"id" => id, "label" => label, "target" => target, "children" => []}
  end

  defp home_blocks(home, section, item, copies, urls) do
    contact = item.(:contact)
    {instagram_label, instagram} = @instagram

    [
      home.hero &&
        %{
          "id" => "h1",
          "type" => "hero",
          "title" => home.hero.title,
          "text" => plain(home.hero.blocks),
          "image" => urls[:hero] || "",
          "buttons" =>
            [%{"label" => "Novosti", "target" => section.(:news)}] ++
              if(contact, do: [%{"label" => "Kontakt", "target" => contact}], else: [])
        },
      home.about &&
        %{
          "id" => "h2",
          "type" => "text",
          "title" => home.about.title,
          "text" => plain(home.about.blocks)
        },
      home.gallery != [] &&
        %{
          "id" => "h3",
          "type" => "gallery",
          "title" => "",
          "images" =>
            Enum.map(
              home.gallery,
              &%{"src" => Map.get(copies, Html.full_size(&1), &1), "caption" => ""}
            )
        },
      Enum.at(home.activities, 0) &&
        %{
          "id" => "h4",
          "type" => "text",
          "title" => Enum.at(home.activities, 0).title,
          "text" => plain(Enum.at(home.activities, 0).blocks)
        },
      Enum.at(home.activities, 1) &&
        %{
          "id" => "h5",
          "type" => "cta",
          "title" => Enum.at(home.activities, 1).title,
          "text" => plain(Enum.at(home.activities, 1).blocks),
          "button" => %{"label" => "Kontakt", "target" => contact || %{"type" => "home"}}
        },
      %{
        "id" => "h6",
        "type" => "latest",
        "title" => "Novosti",
        "section" => section.(:news)["id"],
        "count" => 3,
        "style" => "cards"
      },
      %{
        "id" => "h7",
        "type" => "latest",
        "title" => "Sećanja",
        "section" => section.(:memories)["id"],
        "count" => 3,
        "style" => "list"
      },
      item.(:documents) && %{"id" => "h8", "type" => "page", "item" => item.(:documents)["id"]},
      home.contact &&
        %{
          "id" => "h9",
          "type" => "cta",
          "title" => home.contact.title,
          "text" => home.contact.blocks |> Enum.take(1) |> plain(),
          "button" => %{
            "label" => instagram_label,
            "target" => %{"type" => "url", "url" => instagram}
          }
        }
    ]
    |> Enum.filter(&is_map/1)
  end

  defp footer(tagline) do
    {instagram_label, instagram} = @instagram
    url = fn {label, url} -> %{"label" => label, "target" => %{"type" => "url", "url" => url}} end

    [
      %{"id" => "w1", "type" => "about", "title" => @title, "text" => tagline},
      %{
        "id" => "w2",
        "type" => "links",
        "title" => "Sajtovi zborova",
        "items" => Enum.map(@zbor_sites, url)
      },
      %{
        "id" => "w3",
        "type" => "links",
        "title" => "Društvene mreže NS zborova",
        "items" => Enum.map([{instagram_label, instagram} | @zbor_networks], url)
      }
    ]
  end

  # The words of blocks as plain text, paragraphs apart, for the home page's
  # blocks (they show text, not HTML).
  defp plain(blocks) do
    blocks
    |> Enum.flat_map(fn
      %{"type" => type, "text" => text} when type in ["paragraph", "quote", "callout"] ->
        [text |> String.replace("<br>", "\n") |> Html.text()]

      %{"type" => "list", "items" => items} ->
        Enum.map(items, &Html.text/1)

      _other ->
        []
    end)
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("\n\n")
  end

  defp escape(text) do
    text
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
  end
end
