defmodule PotokIde.Social.SiteImport.Html do
  @moduledoc """
  The HTML of another site's article (WordPress: its block editor, a page
  builder such as Themify, or HTML pasted by hand) as blocks of the Sajt app
  (`SiteDoc`): paragraphs, headings, lists, quotes, tables, pictures,
  galleries, buttons, columns and separators. What has no block of its own
  becomes a paragraph of its words; styles, scripts, forms and decorations
  without words go.

  `convert/2` gives the blocks with the addresses the HTML has (made absolute
  against `:base`) and the addresses it used, pictures and links, so the
  importer can copy them; `rewrite/2` then puts the copies' addresses in.

  The text of a block is inline HTML as `SiteDoc` wants it: words with
  `<strong>`, `<em>`, `<a href="…">` and `<br>`, every mark closed and no
  `>` in the words.
  """

  @skipped ~w(style script form input button select textarea label svg nav template head meta
              link title object canvas map area)
  @sections ~w(main section article)
  @headings %{"h1" => 2, "h2" => 2, "h3" => 3, "h4" => 4, "h5" => 4, "h6" => 4}
  @inline ~w(a abbr b bdi bdo cite code data dfn em font i kbd mark q s samp small span strong
             sub sup time u var del ins wbr br)
  @marks %{"strong" => "strong", "b" => "strong", "em" => "em", "i" => "em"}
  @column_types ~w(paragraph heading list image buttons quote callout)
  @picture_file ~r/\.(jpe?g|png|gif|webp|avif)$/i

  @doc """
  The blocks of `html` and the addresses they use, `{blocks, refs}`: `refs`
  is a list of `{:image, url}` and `{:link, url}`, each once, in the order
  they stand. `opts[:base]` makes relative addresses absolute.
  """
  def convert(html, opts \\ []) when is_binary(html) do
    base = opts[:base]

    blocks =
      html
      |> LazyHTML.from_fragment()
      |> LazyHTML.to_tree()
      |> walk(base)
      |> Enum.reject(&empty?/1)
      |> trim_separators()

    {blocks, refs(blocks)}
  end

  @doc """
  The blocks with every picture's address and every link's address passed
  through `fun.(kind, url)` (`kind` is `:image` or `:link`). A picture whose
  address becomes nil goes; a link whose address becomes nil keeps its words.
  """
  def rewrite(blocks, fun) when is_list(blocks) and is_function(fun, 2) do
    blocks |> Enum.flat_map(&rewrite_block(&1, fun)) |> Enum.reject(&empty?/1)
  end

  @doc "The words of a piece of HTML (a title, an excerpt), its entities read."
  def text(html) when is_binary(html) do
    html
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> String.replace(~r/[\s\x{00A0}]+/u, " ")
    |> String.trim()
  end

  @doc """
  The address of a picture's own file, not of a smaller copy WordPress made
  (`-300x200` before the extension).
  """
  def full_size(url) when is_binary(url) do
    url
    |> String.split(["?", "#"], parts: 2)
    |> hd()
    |> String.replace(~r/-\d{2,5}x\d{2,5}(\.[A-Za-z0-9]+)$/, "\\1")
  end

  # ---------
  # Walking
  # ---------

  defp walk(nodes, base) do
    {blocks, run, _section?} =
      Enum.reduce(nodes, {[], [], false}, fn node, {blocks, run, section?} ->
        cond do
          inline?(node) and not holds_picture?(node) ->
            {blocks, [node | run], section?}

          true ->
            blocks = blocks ++ paragraph(Enum.reverse(run), base)
            this_section? = section?(node)
            separator = if this_section? and section?, do: [%{"type" => "separator"}], else: []
            {blocks ++ separator ++ block(node, base), [], this_section?}
        end
      end)

    blocks ++ paragraph(Enum.reverse(run), base)
  end

  defp section?({tag, _attrs, _children}), do: tag in @sections
  defp section?(_node), do: false

  defp inline?(text) when is_binary(text), do: true
  defp inline?({tag, _attrs, _children}), do: tag in @inline
  defp inline?(_node), do: false

  defp holds_picture?({"img", _attrs, _children}), do: true
  defp holds_picture?({_tag, _attrs, children}), do: Enum.any?(children, &holds_picture?/1)
  defp holds_picture?(_node), do: false

  defp block({:comment, _text}, _base), do: []
  defp block({tag, _attrs, _children}, _base) when tag in @skipped, do: []

  defp block({"p", _attrs, children}, base) do
    if holds_picture?({"p", [], children}) do
      {pictures, words} = Enum.split_with(children, &holds_picture?/1)
      paragraph(words, base) ++ Enum.flat_map(pictures, &pictures(&1, base))
    else
      paragraph(children, base)
    end
  end

  defp block({tag, _attrs, children}, _base) when is_map_key(@headings, tag) do
    case plain(children) do
      "" ->
        []

      text ->
        [%{"type" => "heading", "level" => Map.fetch!(@headings, tag), "text" => escape(text)}]
    end
  end

  defp block({tag, _attrs, children}, base) when tag in ["ul", "ol"] do
    case list_items(children, base) do
      [] -> []
      items -> [%{"type" => "list", "ordered" => tag == "ol", "items" => items}]
    end
  end

  defp block({"blockquote", _attrs, children}, base) do
    {cites, said} =
      Enum.split_with(children, &match?({tag, _, _} when tag in ["cite", "footer"], &1))

    text =
      said
      |> walk(base)
      |> Enum.flat_map(fn
        %{"type" => type, "text" => text} when type in ["paragraph", "heading"] -> [text]
        %{"type" => "list", "items" => items} -> items
        _other -> []
      end)
      |> Enum.join("<br>")

    cite = cites |> Enum.map_join(" ", &plain([&1])) |> String.replace(~r/^[—–-]\s*/u, "")
    [%{"type" => "quote", "text" => text, "cite" => cite}]
  end

  defp block({"table", _attrs, children}, base) do
    rows =
      for {"tr", _, cells} <- descendants(children, "tr") do
        for {tag, _, inner} <- cells, tag in ["td", "th"], do: inline(inner, base)
      end

    header? =
      match?([{"tr", _, [{"th", _, _} | _]} | _], descendants(children, "tr")) or
        descendants(children, "thead") != []

    case Enum.reject(rows, &(&1 == [])) do
      [] -> []
      rows -> [%{"type" => "table", "header" => header?, "rows" => square(rows)}]
    end
  end

  defp block({"hr", _attrs, _children}, _base), do: [%{"type" => "separator"}]

  defp block({tag, _attrs, children}, _base) when tag in ["pre", "code"] do
    text =
      children
      |> plain_lines()
      |> String.split("\n")
      |> Enum.map(&escape/1)
      |> Enum.join("<br>")

    [%{"type" => "paragraph", "text" => text}]
  end

  defp block({"iframe", attrs, _children}, base), do: link_paragraph(attr(attrs, "src"), base)
  defp block({"video", attrs, _children}, base), do: link_paragraph(attr(attrs, "src"), base)
  defp block({"img", _attrs, _children} = img, base), do: pictures(img, base)

  defp block({"figure", attrs, children} = figure, base) do
    classes = classes(attrs)

    cond do
      "wp-block-gallery" in classes ->
        gallery(figure, classes, base)

      "wp-block-embed" in classes ->
        url =
          case descendants(children, "iframe") do
            [{"iframe", iframe, _} | _] -> attr(iframe, "src")
            [] -> plain(children)
          end

        link_paragraph(url, base)

      holds_picture?(figure) ->
        caption =
          case descendants(children, "figcaption") do
            [{"figcaption", _, inner} | _] -> inline(inner, base)
            [] -> ""
          end

        case pictures(figure, base) do
          [image] -> [%{image | "caption" => caption}]
          images -> images
        end

      true ->
        walk(children, base)
    end
  end

  # A link or a mark around a picture (the walk sends only those here).
  defp block({tag, _attrs, _children} = node, base) when tag in @inline,
    do: pictures(node, base)

  defp block({_tag, attrs, children} = node, base) do
    classes = classes(attrs)

    cond do
      Enum.any?(
        classes,
        &(&1 in ["gallery", "module-gallery", "wp-block-gallery", "tiled-gallery"])
      ) ->
        gallery(node, classes, base)

      "wp-block-media-text" in classes ->
        media_text(children, base)

      Enum.any?(classes, &(&1 in ["wp-block-buttons", "module-buttons"])) ->
        buttons(children, base)

      true ->
        walk(children, base)
    end
  end

  defp block(_node, _base), do: []

  # ---------
  # Pictures
  # ---------

  # The pictures in a node: a link to the picture's own file counts as the
  # picture (galleries link the big one, also around a placeholder of lazy
  # loading), a placeholder (`data:`) alone does not.
  defp pictures(node, base) do
    node
    |> picture_sources(base)
    |> Enum.uniq_by(fn {src, _alt} -> full_size(src) end)
    |> Enum.map(fn {src, alt} ->
      %{"type" => "image", "src" => src, "alt" => alt, "caption" => "", "align" => "none"}
    end)
  end

  defp picture_sources({"a", attrs, children}, base) do
    href = absolute(attr(attrs, "href"), base)

    if (href && Regex.match?(@picture_file, full_size(href))) and
         holds_picture?({"a", [], children}) do
      case Enum.flat_map(children, &picture_sources(&1, base)) do
        [] -> [{href, ""}]
        [{_src, alt} | _rest] -> [{href, alt}]
      end
    else
      Enum.flat_map(children, &picture_sources(&1, base))
    end
  end

  defp picture_sources({"img", attrs, _children}, base) do
    src = largest_source(attrs) || attr(attrs, "src")

    case absolute(src, base) do
      nil -> []
      src -> [{src, alt(attr(attrs, "alt"))}]
    end
  end

  defp picture_sources({_tag, _attrs, children}, base),
    do: Enum.flat_map(children, &picture_sources(&1, base))

  defp picture_sources(_node, _base), do: []

  defp largest_source(attrs) do
    case attr(attrs, "srcset") do
      nil ->
        nil

      srcset ->
        srcset
        |> String.split(",")
        |> Enum.map(fn candidate ->
          case String.split(String.trim(candidate), ~r/\s+/) do
            [url, width] ->
              {url, width |> String.trim_trailing("w") |> Integer.parse() |> elem_or(0)}

            [url] ->
              {url, 0}

            _other ->
              {nil, -1}
          end
        end)
        |> Enum.max_by(&elem(&1, 1), fn -> {nil, -1} end)
        |> elem(0)
    end
  end

  defp elem_or({number, _rest}, _default), do: number
  defp elem_or(:error, default), do: default

  # A file's name is no description of the picture. Plain words: `SiteDoc`
  # escapes them.
  defp alt(nil), do: ""

  defp alt(text) do
    text = String.trim(text)
    if String.contains?(text, " "), do: text, else: ""
  end

  defp gallery(node, classes, base) do
    look = if Enum.any?(classes, &String.contains?(&1, "slider")), do: "slides", else: "cards"

    case pictures(node, base) do
      [] ->
        []

      [image] ->
        [image]

      images ->
        [
          %{
            "type" => "gallery",
            "look" => look,
            "images" => Enum.map(images, &Map.take(&1, ["src", "alt", "caption"]))
          }
        ]
    end
  end

  defp media_text(children, base) do
    {media, content} =
      Enum.split_with(children, fn
        {_tag, attrs, _children} -> "wp-block-media-text__media" in classes(attrs)
        _other -> false
      end)

    images = Enum.flat_map(media, &pictures(&1, base))
    blocks = walk(content, base) |> Enum.reject(&empty?/1)

    if images != [] and blocks != [] and Enum.all?(blocks, &(&1["type"] in @column_types)),
      do: [%{"type" => "columns", "columns" => [images, blocks]}],
      else: images ++ blocks
  end

  defp buttons(children, base) do
    items =
      for {"a", attrs, inner} <- descendants(children, "a"),
          url = web(absolute(attr(attrs, "href"), base)),
          url != nil,
          label = plain(inner),
          label != "",
          do: %{"label" => label, "url" => url}

    if items == [], do: [], else: [%{"type" => "buttons", "items" => items}]
  end

  defp link_paragraph(url, base) do
    case web(absolute(url, base)) do
      nil ->
        []

      url ->
        [%{"type" => "paragraph", "text" => ~s(<a href="#{attr_escape(url)}">#{escape(url)}</a>)}]
    end
  end

  # ---------
  # Words
  # ---------

  defp paragraph(nodes, base) do
    case inline(nodes, base) do
      "" -> []
      text -> [%{"type" => "paragraph", "text" => text}]
    end
  end

  defp list_items(children, base) do
    Enum.flat_map(children, fn
      {"li", _attrs, inner} ->
        {nested, own} = Enum.split_with(inner, &match?({tag, _, _} when tag in ["ul", "ol"], &1))

        own_text = inline(own, base) |> String.replace(~r/^[•·▪◦–—-]\s*/u, "")

        nested_items =
          Enum.flat_map(nested, fn {_tag, _attrs, items} -> list_items(items, base) end)

        if(own_text == "", do: [], else: [own_text]) ++ nested_items

      _other ->
        []
    end)
  end

  # Inline HTML of the nodes: words, the marks the app keeps and links.
  defp inline(nodes, base) do
    nodes
    |> Enum.map_join(&inline_node(&1, base))
    |> String.replace(~r/[\s\x{00A0}]+/u, " ")
    |> String.replace(~r/\s*<br>\s*/, "<br>")
    |> drop_empty_marks()
    |> String.replace(~r/^(<br>)+|(<br>)+$/, "")
    |> String.trim()
    |> then(&if(Regex.match?(~r/[\p{L}\p{N}]/u, strip_tags(&1)), do: &1, else: ""))
  end

  defp inline_node(text, _base) when is_binary(text), do: escape(text)
  defp inline_node({:comment, _text}, _base), do: ""
  defp inline_node({"br", _attrs, _children}, _base), do: "<br>"
  defp inline_node({tag, _attrs, _children}, _base) when tag in @skipped, do: ""
  defp inline_node({"img", _attrs, _children}, _base), do: ""

  defp inline_node({"a", attrs, children}, base) do
    words = Enum.map_join(children, &inline_node(&1, base))

    case web(absolute(attr(attrs, "href"), base)) do
      nil -> words
      url -> ~s(<a href="#{attr_escape(url)}">#{words}</a>)
    end
  end

  defp inline_node({tag, attrs, children}, base) do
    words = Enum.map_join(children, &inline_node(&1, base))

    mark =
      Map.get(@marks, tag) ||
        if(tag == "span" and Enum.any?(classes(attrs), &String.contains?(&1, ["strong", "bold"])),
          do: "strong"
        )

    cond do
      mark -> "<#{mark}>#{words}</#{mark}>"
      tag in @inline -> words
      true -> " " <> words <> " "
    end
  end

  defp inline_node(_node, _base), do: ""

  defp drop_empty_marks(html) do
    dropped = String.replace(html, ~r/<(strong|em)>(\s*)<\/\1>/, "\\2")
    if dropped == html, do: html, else: drop_empty_marks(dropped)
  end

  # Words without marks, for a heading, a label or a cite, not escaped.
  defp plain(nodes) do
    nodes
    |> Enum.map_join(&plain_node/1)
    |> String.replace(~r/[\s\x{00A0}]+/u, " ")
    |> String.trim()
  end

  defp plain_node(text) when is_binary(text), do: text
  defp plain_node({"br", _attrs, _children}), do: " "
  defp plain_node({tag, _attrs, _children}) when tag in @skipped, do: ""
  defp plain_node({_tag, _attrs, children}), do: Enum.map_join(children, &plain_node/1)
  defp plain_node(_node), do: ""

  defp plain_lines(nodes) do
    Enum.map_join(nodes, fn
      text when is_binary(text) -> text
      {"br", _attrs, _children} -> "\n"
      {_tag, _attrs, children} -> plain_lines(children)
      _other -> ""
    end)
  end

  # ---------
  # Rewriting addresses
  # ---------

  defp rewrite_block(%{"type" => "image", "src" => src} = block, fun) do
    case fun.(:image, src) do
      nil -> []
      src -> [%{block | "src" => src, "caption" => rewrite_links(block["caption"], fun)}]
    end
  end

  defp rewrite_block(%{"type" => "gallery", "images" => images} = block, fun) do
    images =
      for image <- images,
          src = fun.(:image, image["src"]),
          src != nil,
          do: %{image | "src" => src}

    [%{block | "images" => images}]
  end

  defp rewrite_block(%{"type" => "columns", "columns" => columns} = block, fun) do
    [%{block | "columns" => Enum.map(columns, &rewrite(&1, fun))}]
  end

  defp rewrite_block(%{"type" => "list", "items" => items} = block, fun),
    do: [%{block | "items" => Enum.map(items, &rewrite_links(&1, fun))}]

  defp rewrite_block(%{"type" => "table", "rows" => rows} = block, fun),
    do: [
      %{block | "rows" => Enum.map(rows, fn row -> Enum.map(row, &rewrite_links(&1, fun)) end)}
    ]

  defp rewrite_block(%{"type" => "buttons", "items" => items} = block, fun) do
    items =
      for item <- items, url = fun.(:link, item["url"]), url != nil, do: %{item | "url" => url}

    [%{block | "items" => items}]
  end

  defp rewrite_block(%{"text" => text} = block, fun),
    do: [%{block | "text" => rewrite_links(text, fun)}]

  defp rewrite_block(block, _fun), do: [block]

  defp rewrite_links(text, fun) do
    Regex.replace(~r/<a href="([^"]*)">(.*?)<\/a>/s, text, fn _all, href, words ->
      case fun.(:link, unescape(href)) do
        nil -> words
        url -> ~s(<a href="#{attr_escape(url)}">#{words}</a>)
      end
    end)
  end

  defp refs(blocks) do
    blocks
    |> Enum.flat_map(&block_refs/1)
    |> Enum.uniq()
  end

  defp block_refs(%{"type" => "image", "src" => src} = block),
    do: [{:image, src} | text_refs(block["caption"])]

  defp block_refs(%{"type" => "gallery", "images" => images}),
    do: Enum.map(images, &{:image, &1["src"]})

  defp block_refs(%{"type" => "columns", "columns" => columns}),
    do: Enum.flat_map(columns, &refs/1)

  defp block_refs(%{"type" => "list", "items" => items}), do: Enum.flat_map(items, &text_refs/1)

  defp block_refs(%{"type" => "table", "rows" => rows}),
    do: rows |> List.flatten() |> Enum.flat_map(&text_refs/1)

  defp block_refs(%{"type" => "buttons", "items" => items}),
    do: Enum.map(items, &{:link, &1["url"]})

  defp block_refs(%{"text" => text}), do: text_refs(text)
  defp block_refs(_block), do: []

  defp text_refs(nil), do: []

  defp text_refs(text) do
    for [_all, href] <- Regex.scan(~r/<a href="([^"]*)">/, text), do: {:link, unescape(href)}
  end

  # ---------
  # Small things
  # ---------

  defp empty?(%{"type" => type, "text" => text}) when type in ["paragraph", "heading", "callout"],
    do: String.trim(text) == ""

  defp empty?(%{"type" => "quote", "text" => text}), do: String.trim(text) == ""
  defp empty?(%{"type" => "list", "items" => items}), do: items == []
  defp empty?(%{"type" => "gallery", "images" => images}), do: images == []
  defp empty?(%{"type" => "buttons", "items" => items}), do: items == []
  defp empty?(%{"type" => "columns", "columns" => columns}), do: Enum.all?(columns, &(&1 == []))
  defp empty?(_block), do: false

  # No separator first, last, or next to another.
  defp trim_separators(blocks) do
    blocks
    |> Enum.reduce([], fn
      %{"type" => "separator"}, [] -> []
      %{"type" => "separator"}, [%{"type" => "separator"} | _] = kept -> kept
      block, kept -> [block | kept]
    end)
    |> Enum.drop_while(&(&1["type"] == "separator"))
    |> Enum.reverse()
  end

  defp square(rows) do
    width = rows |> Enum.map(&length/1) |> Enum.max()
    Enum.map(rows, &(&1 ++ List.duplicate("", width - length(&1))))
  end

  defp descendants(nodes, tag) do
    Enum.flat_map(nodes, fn
      {^tag, _attrs, _children} = node -> [node]
      {_other, _attrs, children} -> descendants(children, tag)
      _text -> []
    end)
  end

  defp classes(attrs), do: (attr(attrs, "class") || "") |> String.split()

  defp attr(attrs, name) do
    Enum.find_value(attrs, fn
      {^name, value} -> value
      _other -> nil
    end)
  end

  defp absolute(nil, _base), do: nil

  defp absolute(url, base) do
    url = String.trim(url)

    cond do
      url == "" or String.starts_with?(url, ["#", "data:", "javascript:"]) -> nil
      String.starts_with?(url, "//") -> "https:" <> url
      Regex.match?(~r/^[a-z][a-z0-9+.-]*:/i, url) -> url
      is_binary(base) -> URI.merge(base, url) |> URI.to_string()
      true -> nil
    end
  end

  defp web(nil), do: nil
  defp web(url), do: if(Regex.match?(~r/^(https?:\/\/|mailto:)/i, url), do: url)

  defp strip_tags(html), do: String.replace(html, ~r/<[^>]*>/, "")

  defp escape(text) do
    text
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
  end

  defp attr_escape(text), do: text |> escape() |> String.replace("\"", "&quot;")

  defp unescape(text) do
    text
    |> String.replace("&quot;", "\"")
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&amp;", "&")
  end
end
