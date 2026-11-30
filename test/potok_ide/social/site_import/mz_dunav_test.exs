defmodule PotokIde.Social.SiteImport.MzDunavTest do
  @moduledoc """
  The site of MZ Dunav imported from WordPress (`SiteImport.MzDunav`) into a
  group that is already there. Their site is a `Req.Test` stub with made-up
  words in the shapes theirs has: a Themify home page, block editor posts, a
  gallery, minutes as PDF and DOCX, a file name in Cyrillic.
  """
  use PotokIde.DataCase, async: true

  import Ecto.Query
  import PotokIde.EventsFixtures

  alias PotokIde.{ImageMagick, Repo, Social}

  alias PotokIde.Social.{
    AppData,
    Group,
    GroupAltDescription,
    SiteImport.MzDunav,
    SiteImport.WordPress,
    ValueAttachment
  }

  @moduletag :imagemagick
  @moduletag timeout: 120_000

  @up "https://mzdunav.rs/wp-content/uploads"

  setup_all do
    dir = Path.join(System.tmp_dir!(), "mz-dunav-test-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf(dir) end)

    jpeg = Path.join(dir, "a.jpg")
    png = Path.join(dir, "a.png")
    {:ok, _} = ImageMagick.run(["-size", "64x48", "xc:#037985", "jpeg:" <> jpeg])
    {:ok, _} = ImageMagick.run(["-size", "64x48", "xc:#52c2cd", "png:" <> png])

    %{jpeg: File.read!(jpeg), png: File.read!(png)}
  end

  setup %{jpeg: jpeg, png: png} do
    {account, profile} = account_with_profile!("zbor-dunav")
    root = Social.get_root_group!()

    {:ok, %{group: city}} =
      Social.create_group_from_preset(profile, root, "page", %{"name" => "Novi Sad"})

    {:ok, %{group: group}} =
      Social.create_group_from_preset(profile, city, "page", %{
        "name" => "Dunav",
        "is_public" => true
      })

    {:ok, group} =
      Social.update_group(profile, group, %{
        "description" => "Stari opis grupe.",
        "description_format" => :markdown
      })

    Req.Test.stub(WordPress, &answer(&1, jpeg, png))
    %{account: account, profile: profile, group: group}
  end

  # ---------
  # Their site
  # ---------

  defp answer(conn, jpeg, png) do
    path = URI.decode(conn.request_path)

    case path do
      "/wp-json/wp/v2/" <> name ->
        conn
        |> Plug.Conn.put_resp_header("x-wp-totalpages", "1")
        |> Req.Test.json(collection(name))

      "/wp-content/uploads/" <> file ->
        file(conn, file, jpeg, png)

      _other ->
        Plug.Conn.send_resp(conn, 404, "")
    end
  end

  defp file(conn, file, jpeg, png) do
    {type, body} =
      cond do
        file == "2025/05/lazni.pdf" -> {"application/pdf", "<html><script>x</script>"}
        String.ends_with?(file, ".jpg") -> {"image/jpeg", jpeg}
        String.ends_with?(file, ".png") -> {"image/png", png}
        String.ends_with?(file, ".pdf") -> {"application/pdf", "%PDF-1.4 zapisnik"}
        String.ends_with?(file, ".docx") -> {"application/octet-stream", "PK\x03\x04zapisnik"}
        true -> {nil, nil}
      end

    if body,
      do: conn |> Plug.Conn.put_resp_content_type(type, nil) |> Plug.Conn.send_resp(200, body),
      else: Plug.Conn.send_resp(conn, 404, "")
  end

  defp collection("categories") do
    [
      %{"id" => 1, "slug" => "novosti", "name" => "Novosti"},
      %{"id" => 4, "slug" => "secanja", "name" => "Sećanja"},
      %{"id" => 9, "slug" => "ostalo", "name" => "Ostalo"}
    ]
  end

  defp collection("media") do
    [
      media(22, "#{@up}/2025/04/mz-dunav-logo.jpg", "image/jpeg"),
      media(17, "#{@up}/2025/04/header.jpg", "image/jpeg"),
      media(100, "#{@up}/2025/05/akcija.jpg", "image/jpeg"),
      media(116, "#{@up}/2025/04/talas.png", "image/png"),
      media(201, "#{@up}/2025/05/plakat.pdf", "application/pdf"),
      media(271, "#{@up}/2026/02/Записник-I-збора.pdf", "application/pdf")
    ]
  end

  defp collection("posts") do
    [
      post(
        10,
        "akcija-u-parku",
        "2025-05-01T10:00:00",
        [1],
        100,
        "Akcija u parku &#8222;Lipa&#8220;",
        """
        <p class="wp-block-paragraph">Drage komšije, vidimo se u <strong>parku</strong>.</p>
        <p class="wp-block-paragraph"><a href="#{@up}/2025/05/plakat.pdf">Plakat</a>, <a href="#{@up}/2025/05/lazni.pdf">lažni plakat</a> i <a href="https://mzdunav.rs/druga-vest/">druga vest</a>.</p>
        """
      ),
      post(11, "druga-vest", "2025-06-01T08:30:00", [1], 0, "Druga vest", """
      <div class="module gallery module-gallery layout-grid"><dl class="gallery-item"><dt class="gallery-icon">
      <a href="#{@up}/2025/06/park-1.jpg" class="themify_lightbox"><img src="#{@up}/2025/06/park-1-300x200.jpg"></a>
      </dt></dl><dl class="gallery-item"><dt class="gallery-icon">
      <a href="#{@up}/2025/06/park-2.jpg" class="themify_lightbox"><img src="#{@up}/2025/06/park-2-300x200.jpg"></a>
      </dt></dl></div>
      <p class="wp-block-paragraph">Hvala svima.</p>
      """),
      post(12, "secanje-a", "2025-09-24T04:38:14", [4], 0, "Sećanje A (1940)", """
      <p class="wp-block-paragraph">Kraj je tada bio drugačiji.</p>
      """),
      post(13, "ostalo", "2025-09-25T04:38:14", [9], 0, "Nešto drugo", "<p>Ne ide.</p>")
    ]
  end

  defp collection("pages") do
    [
      %{
        "id" => 8,
        "slug" => "naslovna",
        "date_gmt" => "2025-04-20T12:00:00",
        "content" => %{"rendered" => home_page()}
      },
      %{"id" => 175, "slug" => "novosti", "content" => %{"rendered" => "<div>arhiva</div>"}}
    ]
  end

  defp media(id, url, type), do: %{"id" => id, "source_url" => url, "mime_type" => type}

  defp post(id, slug, date, categories, featured, title, html) do
    %{
      "id" => id,
      "slug" => slug,
      "link" => "https://mzdunav.rs/#{slug}/",
      "date_gmt" => date,
      "categories" => categories,
      "featured_media" => featured,
      "title" => %{"rendered" => title},
      "content" => %{"rendered" => html}
    }
  end

  defp home_page do
    """
    <!--themify_builder_content-->
    <div class="themify_builder_content">
    <div class="module_row themify_builder_row tb_has_section tb_section-home tf_w">
      <div class="module module-text"><div class="tb_text_wrap"><h1>Dobrodošli</h1></div></div>
      <div class="module module-text"><div class="tb_text_wrap"><p>Mi smo zbor iz kraja</p></div></div>
      <div class="module module-buttons"><a href="#kontakt">Kontakt</a></div>
    </div>
    <div class="module_row themify_builder_row tb_has_section tb_section-onama tf_w">
      <div class="module module-text"><div class="tb_text_wrap"><h2>O nama</h2></div></div>
      <div class="module module-image"><img src="#{@up}/2025/04/talas.png" alt=""></div>
      <div class="module module-text"><div class="tb_text_wrap"><p><strong>Drage komšije,</strong> dobro došli.</p><p>Zajedno smo jači.</p></div></div>
      <div class="module gallery module-gallery layout-slider">
        <a href="#{@up}/2025/05/mzdunav1.jpg" class="themify_lightbox"><img src="data:image/svg+xml,%3Csvg%3E"><noscript><img src="#{@up}/2025/05/mzdunav1.jpg"></noscript></a>
        <a href="#{@up}/2025/05/mzdunav2.jpg" class="themify_lightbox"><img src="data:image/svg+xml,%3Csvg%3E"></a>
      </div>
    </div>
    <div class="module_row themify_builder_row tb_has_section tb_section-aktivnosti tf_w">
      <div class="module_column"><h3>Naše aktivnosti</h3><img src="#{@up}/2025/04/talas.png"><p>Sadimo drveće.</p></div>
      <div class="module_column"><h3><strong>Poziv za saradnju</strong></h3><p>Pridružite nam se!</p></div>
    </div>
    <div class="module_row themify_builder_row tb_has_section tb_section-dokumenti tf_w">
      <h3>Dokumenti</h3>
      <div class="module module-plain-text"><div class="tb_text_wrap"><a href="#{@up}/2026/02/Zapisnik-II-zbor.docx" target="_blank">Zapisnik sa II zbora</a></div></div>
      <div class="module module-plain-text"><div class="tb_text_wrap"><a href="#{@up}/2026/02/Записник-I-збора.pdf" target="_blank">Zapisnik sa I zbora</a></div></div>
    </div>
    <div class="module_row themify_builder_row tb_has_section tb_section-kontakt tf_w">
      <h4>Radujemo se vašem javljanju!</h4>
      <p><strong>Imate pitanje?</strong></p><p><br>Pišite nam putem kontakt forme! Vaše ideje su nam dragocene.</p><p>Odgovorićemo brzo.</p>
      <form><input name="contact-name"><button>Pošaljite poruku</button></form>
    </div>
    </div>
    """
  end

  # ---------
  # Reading what was made
  # ---------

  defp children(%Group{id: id}),
    do: Repo.all(from(g in Group, where: g.parent_id == ^id, order_by: g.id))

  defp blocks(%Group{description: description}) do
    ["<!--potok-site " <> marker, _rest] = String.split(description, "-->\n", parts: 2)
    Jason.decode!(marker)["blocks"]
  end

  defp import!(ctx) do
    {:ok, report} = MzDunav.create(ctx.group.id, ctx.account.email)
    site = Repo.get!(Group, report.site)
    config = AppData.get_config(site, nil).data
    dot_site = Enum.find(children(site), &(&1.name == ".site"))
    section = fn name -> Enum.find(children(dot_site), &(&1.name == name)) end
    {report, site, config, section}
  end

  # ---------
  # Tests
  # ---------

  test "the group becomes a site open to guests, its old text kept for admins", ctx do
    {report, site, _config, _section} = import!(ctx)

    assert report.site == ctx.group.id
    assert site.preset == :site and site.uses_api
    assert site.description_for_guests
    assert site.name == "Dunav"
    assert [dot_site] = Enum.filter(children(site), &(&1.name == ".site"))
    names = Enum.map(children(dot_site), & &1.name)
    assert Enum.all?(~w(Novosti Sećanja Stranice), &(&1 in names))

    assert [parked] = Repo.all(from(d in GroupAltDescription, where: d.group_id == ^site.id))
    assert parked.description =~ "Stari opis grupe."
    assert parked.visible_role_keys == ["admin"]

    # The page's picture was its kind's, so the logo takes its place.
    assert "data:image/jpeg;base64," <> _ = Social.load_picture(site).group_picture_url
  end

  test "posts become articles of their sections, published when they were", ctx do
    {report, _site, _config, section} = import!(ctx)

    news = children(section.("Novosti"))
    assert Enum.map(news, & &1.name) == ["Akcija u parku „Lipa“", "Druga vest"]
    assert Enum.map(children(section.("Sećanja")), & &1.name) == ["Sećanje A (1940)"]
    assert report.articles == 3

    [first, second] = news
    assert first.published_at == ~U[2025-05-01 10:00:00Z]
    assert second.published_at == ~U[2025-06-01 08:30:00Z]
    assert first.is_public and first.description_for_guests

    # The post's picture is its card, and on top as its words have none.
    assert "data:image/jpeg;base64," <> _ = Social.load_picture(first).group_picture_url
    assert [%{"type" => "image", "src" => cover} | _] = blocks(first)
    assert cover =~ "/pictures/"

    assert [%{"type" => "gallery", "images" => images}, %{"text" => "Hvala svima."}] =
             blocks(second)

    assert length(images) == 2 and Enum.all?(images, &(&1["src"] =~ "/pictures/"))
  end

  test "links lead to the copies of files and to the other article", ctx do
    {_report, site, _config, section} = import!(ctx)
    [first, second] = children(section.("Novosti"))

    links = Enum.find(blocks(first), &(is_binary(&1["text"]) and &1["text"] =~ "Plakat"))["text"]
    [plakat] = Regex.run(~r/<a href="([^"]+)">Plakat/, links, capture: :all_but_first)
    assert plakat =~ "/pictures/"
    assert links =~ ~s(href="#{PotokIdeWeb.Endpoint.url()}/groups/#{site.id}?at=#{second.id}")

    # A file that is not what its name says stays where it was.
    assert links =~ ~s(href="#{@up}/2025/05/lazni.pdf")

    pdfs =
      Repo.all(
        from(a in ValueAttachment, where: a.content_type == "application/pdf", select: a.filename)
      )

    assert "plakat.pdf" in pdfs
    assert "Записник-I-збора.pdf" in pdfs
    refute "lazni.pdf" in pdfs
  end

  test "pages: who they are, their minutes, and how to write without a form", ctx do
    {_report, _site, _config, section} = import!(ctx)
    pages = Map.new(children(section.("Stranice")), &{&1.name, &1})
    assert Map.keys(pages) |> Enum.sort() == ["Dokumenti", "Kontakt", "O nama"]

    about = blocks(pages["O nama"])
    assert [%{"text" => "<strong>Drage komšije,</strong> dobro došli."} | _] = about
    assert Enum.any?(about, &(&1["type"] == "gallery" and length(&1["images"]) == 2))
    assert Enum.any?(about, &(&1["type"] == "heading" and &1["text"] == "Poziv za saradnju"))
    refute Enum.any?(about, &(&1["type"] == "image"))

    assert [
             %{"type" => "heading", "text" => "Zapisnici sa zborova"},
             %{"type" => "files", "items" => [docx, pdf]}
           ] = blocks(pages["Dokumenti"])

    assert %{
             "label" => "Zapisnik sa II zbora",
             "name" => "Zapisnik-II-zbor.docx",
             "kind" => "DOCX"
           } =
             docx

    assert %{"label" => "Zapisnik sa I zbora", "name" => "Записник-I-збора.pdf", "kind" => "PDF"} =
             pdf

    assert docx["url"] =~ "/pictures/" and pdf["url"] =~ "/pictures/"
    assert docx["size"] > 0 and pdf["size"] > 0
    assert pages["Dokumenti"].description =~ ~s(<ul data-potok-block="files"><li><a href=")

    contact = blocks(pages["Kontakt"])
    words = Enum.map_join(contact, " ", &(&1["text"] || ""))
    refute words =~ "forme"
    assert words =~ "Pišite nam na našoj Instagram stranici ili ovde, u aplikaciji Potok."
    assert words =~ "Vaše ideje su nam dragocene."

    assert %{
             "type" => "buttons",
             "items" => [%{"url" => "https://www.instagram.com/dunav.nszbor/"}]
           } =
             List.last(contact)
  end

  test "the config: public, their menu, home page and footer", ctx do
    {_report, _site, config, section} = import!(ctx)

    assert config["public"]
    assert config["site"]["title"] == "MZ Dunav"
    assert config["site"]["logo"] =~ "/pictures/"

    assert Enum.map(config["menus"]["main"], & &1["label"]) ==
             ["Naslovna", "O nama", "Novosti", "Sećanja", "Dokumenti", "Kontakt"]

    assert Enum.map(config["home"], & &1["type"]) ==
             ~w(hero text gallery text cta latest latest page cta)

    [hero, about, gallery | _] = config["home"]
    assert hero["title"] == "Dobrodošli" and hero["image"] =~ "/pictures/"
    assert about["text"] == "Drage komšije, dobro došli.\n\nZajedno smo jači."
    assert Enum.all?(gallery["images"], &(&1["src"] =~ "/pictures/"))

    ids = for s <- config["sections"], do: s["id"]
    assert section.("Novosti").id in ids and section.("Sećanja").id in ids

    assert [
             %{"type" => "about", "text" => "Mi smo zbor iz kraja"},
             %{"items" => sites},
             %{"items" => networks}
           ] =
             config["footer"]

    assert length(sites) == 3 and length(networks) == 8
  end

  test "a second time it says the site is there; others may not; nothing changes when their site is down",
       ctx do
    import!(ctx)
    assert MzDunav.create(ctx.group.id, ctx.account.email) == {:error, :exists}
    assert MzDunav.create(-1, ctx.account.email) == {:error, :not_found}

    {other, _profile} = account_with_profile!("drugi-zbor")
    assert MzDunav.create(ctx.group.id, other.email) == {:error, :not_permitted}

    {:ok, %{group: untouched}} =
      Social.create_group_from_preset(ctx.profile, Social.get_root_group!(), "page", %{
        "name" => "Detelinara"
      })

    Req.Test.stub(WordPress, &Plug.Conn.send_resp(&1, 500, ""))

    assert MzDunav.create(untouched.id, ctx.account.email) ==
             {:error, {:wordpress, "posts", 500}}

    assert Repo.get!(Group, untouched.id).preset == :page
  end

  test "upgrade_documents/1 turns the list of an earlier import into a block of documents", ctx do
    {_report, site, _config, section} = import!(ctx)
    page = Enum.find(children(section.("Stranice")), &(&1.name == "Dokumenti"))
    [heading, %{"items" => files}] = blocks(page)

    # The page as the first import wrote it: a list of links to the copies.
    links =
      Enum.map(files, fn file ->
        ~s(<a href="#{file["url"]}">#{String.replace(file["label"], "&", "&amp;")}</a>)
      end)

    {:ok, _page} =
      PotokIde.Social.SiteBuilder.rewrite(ctx.profile, page, "page", "", [
        heading,
        %{"type" => "list", "ordered" => false, "items" => links}
      ])

    assert {:ok, %{page: page_id, documents: 2, app: :up_to_date}} =
             MzDunav.upgrade_documents(site.id)

    upgraded = Repo.get!(Group, page_id)
    assert [%{"type" => "heading"}, %{"type" => "files", "items" => again}] = blocks(upgraded)

    assert Enum.map(again, &Map.take(&1, ~w(url label name size kind))) ==
             Enum.map(files, &Map.take(&1, ~w(url label name size kind)))

    assert MzDunav.upgrade_documents(site.id) == {:error, :no_list}
    assert MzDunav.upgrade_documents(-1) == {:error, :not_found}
    assert MzDunav.upgrade_documents(Social.get_root_group!().id) == {:error, :not_a_site}
  end

  test "remove/1 takes the sections away, and it can be imported again", ctx do
    {_report, site, _config, _section} = import!(ctx)

    # Three sections, three articles, three pages.
    assert {:ok, 9, 0} = MzDunav.remove(site.id)

    assert [dot_site] = children(site)
    assert dot_site.name == ".site"
    # Named in Serbian, though the test speaks English as an `rpc` does.
    assert Gettext.get_locale(PotokIdeWeb.Gettext) == "en"

    assert Enum.map(children(dot_site), & &1.name) |> Enum.sort() == [
             "Fajlovi",
             "Privatni fajlovi"
           ]

    assert Repo.get!(Group, site.id).preset == :site

    assert {:ok, %{articles: 3}} = MzDunav.create(site.id, ctx.account.email)
    assert MzDunav.remove(Social.get_root_group!().id) == {:error, :not_a_site}
  end
end
