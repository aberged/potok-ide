defmodule PotokIde.Social.SiteImport.HtmlTest do
  use ExUnit.Case, async: true

  alias PotokIde.Social.SiteDoc
  alias PotokIde.Social.SiteImport.Html

  @base "https://primer.test/"

  defp blocks(html), do: html |> Html.convert(base: @base) |> elem(0)

  test "paragraphs keep the marks the app keeps, and nothing else" do
    assert blocks(
             ~s(<p class="wp-block-paragraph">Dragi <b>komšije</b>, <i>dođite</i> <span class="x">u</span> <u>park</u>!</p>)
           ) ==
             [
               %{
                 "type" => "paragraph",
                 "text" => "Dragi <strong>komšije</strong>, <em>dođite</em> u park!"
               }
             ]

    assert blocks("<p><br><strong>Kada?</strong><br> Utorak&nbsp;&nbsp;u 18h <br></p>") ==
             [%{"type" => "paragraph", "text" => "<strong>Kada?</strong><br>Utorak u 18h"}]

    assert blocks("<p>1 &lt; 2 &amp; 3 &gt; 2</p>") ==
             [%{"type" => "paragraph", "text" => "1 &lt; 2 &amp; 3 &gt; 2"}]
  end

  test "words a page builder wraps in boxes become paragraphs, empty boxes go" do
    html = """
    <div class="module"><div class="tb_text_wrap"><h1>Dobrodošli</h1></div></div>
    <div class="lead">Glavna misao.</div>
    <div class="circle-icon">⚠</div>
    <p class="wp-block-paragraph"></p>
    <style>p { color: red }</style><script>alert(1)</script>
    <form><input name="x"><button>Pošalji</button></form>
    """

    assert blocks(html) == [
             %{"type" => "heading", "level" => 2, "text" => "Dobrodošli"},
             %{"type" => "paragraph", "text" => "Glavna misao."}
           ]
  end

  test "headings go to the app's three levels, without marks" do
    html = "<h2>A</h2><h3><strong>B</strong></h3><h5>C &amp; D</h5>"

    assert blocks(html) == [
             %{"type" => "heading", "level" => 2, "text" => "A"},
             %{"type" => "heading", "level" => 3, "text" => "B"},
             %{"type" => "heading", "level" => 4, "text" => "C &amp; D"}
           ]
  end

  test "lists drop the bullets typed by hand, nested items follow" do
    html = "<ul><li>• prvo</li><li>drugo<ul><li>unutra</li></ul></li></ul><ol><li>jedan</li></ol>"

    assert blocks(html) == [
             %{"type" => "list", "ordered" => false, "items" => ["prvo", "drugo", "unutra"]},
             %{"type" => "list", "ordered" => true, "items" => ["jedan"]}
           ]
  end

  test "quotes, tables and separators" do
    html = """
    <blockquote><p>Zajedno smo jači.</p><cite>— Zbor</cite></blockquote>
    <hr>
    <table><thead><tr><th>Dan</th><th>Sat</th></tr></thead><tbody><tr><td>Utorak</td></tr></tbody></table>
    """

    assert blocks(html) == [
             %{"type" => "quote", "text" => "Zajedno smo jači.", "cite" => "Zbor"},
             %{"type" => "separator"},
             %{"type" => "table", "header" => true, "rows" => [["Dan", "Sat"], ["Utorak", ""]]}
           ]
  end

  test "sections pasted one after another are parted by separators" do
    html = "<main><p>Prva</p></main><main><p>Druga</p></main><hr><hr>"

    assert blocks(html) == [
             %{"type" => "paragraph", "text" => "Prva"},
             %{"type" => "separator"},
             %{"type" => "paragraph", "text" => "Druga"}
           ]
  end

  test "a picture takes its biggest file, its caption, and no file name as its description" do
    html = """
    <figure class="wp-block-image"><img src="/wp-content/uploads/a-300x200.jpg"
      srcset="/wp-content/uploads/a-300x200.jpg 300w, /wp-content/uploads/a-1024x683.jpg 1024w"
      alt="IMG_2041"><figcaption>Akcija <em>čišćenja</em></figcaption></figure>
    <p><img src="https://primer.test/b.png" alt="Komšije na keju"></p>
    """

    assert blocks(html) == [
             %{
               "type" => "image",
               "src" => "https://primer.test/wp-content/uploads/a-1024x683.jpg",
               "alt" => "",
               "caption" => "Akcija <em>čišćenja</em>",
               "align" => "none"
             },
             %{
               "type" => "image",
               "src" => "https://primer.test/b.png",
               "alt" => "Komšije na keju",
               "caption" => "",
               "align" => "none"
             }
           ]

    assert Html.full_size("https://primer.test/u/a-1024x683.jpg?ver=2") ==
             "https://primer.test/u/a.jpg"
  end

  test "a gallery links its big pictures and skips the placeholders of lazy loading" do
    html = """
    <div class="module gallery module-gallery layout-slider">
      <a href="https://primer.test/u/1.jpg" class="themify_lightbox"><img src="data:image/svg+xml,%3Csvg%3E"><noscript><img src="https://primer.test/u/1-300x200.jpg"></noscript></a>
      <a href="https://primer.test/u/2.jpg"><img src="https://primer.test/u/2-300x200.jpg"></a>
    </div>
    """

    assert [%{"type" => "gallery", "look" => "slides", "images" => images}] = blocks(html)

    assert Enum.map(images, & &1["src"]) == [
             "https://primer.test/u/1.jpg",
             "https://primer.test/u/2.jpg"
           ]
  end

  test "a picture beside words becomes two columns" do
    html = """
    <div class="wp-block-media-text"><figure class="wp-block-media-text__media"><img src="https://primer.test/m.jpg"></figure>
    <div class="wp-block-media-text__content"><p>Radionica u 18h.</p></div></div>
    """

    assert [
             %{
               "type" => "columns",
               "columns" => [[%{"type" => "image"}], [%{"text" => "Radionica u 18h."}]]
             }
           ] =
             blocks(html)
  end

  test "links: absolute, anchors only as words, buttons, embeds" do
    html = """
    <p>Pročitaj <a href="/plan.pdf">plan</a> i <a href="#kontakt">piši nam</a>.</p>
    <div class="wp-block-buttons"><a href="https://primer.test/novosti/">Sve novosti</a><a href="#kontakt">Kontakt</a></div>
    <figure class="wp-block-embed"><div class="wp-block-embed__wrapper">https://www.youtube.com/watch?v=x</div></figure>
    """

    assert blocks(html) == [
             %{
               "type" => "paragraph",
               "text" => ~s(Pročitaj <a href="https://primer.test/plan.pdf">plan</a> i piši nam.)
             },
             %{
               "type" => "buttons",
               "items" => [%{"label" => "Sve novosti", "url" => "https://primer.test/novosti/"}]
             },
             %{
               "type" => "paragraph",
               "text" =>
                 ~s(<a href="https://www.youtube.com/watch?v=x">https://www.youtube.com/watch?v=x</a>)
             }
           ]
  end

  test "it names the addresses it used and puts the copies' addresses in" do
    html = """
    <p><a href="https://primer.test/a.pdf">zapisnik</a> i <a href="https://drugi.test/">drugi</a></p>
    <figure><img src="https://primer.test/x.jpg"></figure>
    <figure><img src="https://primer.test/gone.jpg"></figure>
    """

    {blocks, refs} = Html.convert(html, base: @base)

    assert refs == [
             {:link, "https://primer.test/a.pdf"},
             {:link, "https://drugi.test/"},
             {:image, "https://primer.test/x.jpg"},
             {:image, "https://primer.test/gone.jpg"}
           ]

    copies = %{
      {:link, "https://primer.test/a.pdf"} => "https://potok.test/pictures/A",
      {:image, "https://primer.test/x.jpg"} => "https://potok.test/pictures/X"
    }

    rewritten =
      Html.rewrite(blocks, fn
        :image, url -> copies[{:image, url}]
        :link, url -> Map.get(copies, {:link, url}, url)
      end)

    assert [
             %{"text" => text},
             %{"type" => "image", "src" => "https://potok.test/pictures/X"}
           ] = rewritten

    assert text ==
             ~s(<a href="https://potok.test/pictures/A">zapisnik</a> i <a href="https://drugi.test/">drugi</a>)
  end

  test "what it makes is what the app's editor opens again" do
    html = File.read!(Path.join(__DIR__, "../../../support/fixtures/site_import/clanak.html"))
    {blocks, _refs} = Html.convert(html, base: @base)

    doc = SiteDoc.encode("article", "", blocks)
    assert doc =~ "<!--potok-site "
    assert length(blocks) > 5
    refute doc =~ "<style"
    refute doc =~ "<script"
  end

  test "text/1 reads entities of a title" do
    assert Html.text("&#8222;Zaštita ljudskih prava&#8220; &amp; više") ==
             "„Zaštita ljudskih prava“ & više"
  end
end
