defmodule PotokIde.LinkPreviews do
  @moduledoc """
  Open Graph previews of links in chat values and group notices. The page of
  the first link is fetched (`PotokIde.LinkPreviews.HTTP`), and its title,
  description, image and site name are kept on the value or the notice
  (`Value.link_preview`, `GroupNotice.link_preview`). Images are shown
  straight from the linked site.

  Results are cached per URL, failures too, so a link posted again is not
  fetched again for a while.

  A link to Potok itself gets the card a guest would get, read from the
  database, so a private group stays as unnamed as it does outside Potok. A
  link to a form gets the form's own card (`PotokIdeWeb.FormLinks`): one any
  reader may see, or, where the caller asks for it with `closed_forms: true`
  (a chat, whose page knows its viewer), one only the form's members see
  (`visible/2`). With `message_links: true` (a chat too), a link to a chat
  message keeps only which message it names (`PotokIdeWeb.MessageLinks`),
  and the page shows the message to whoever may read it.
  """

  import Ecto.Query, only: [from: 2]

  alias PotokIde.LinkPreviews.HTTP
  alias PotokIde.Repo
  alias PotokIde.Social.Group
  alias PotokIde.UTF8
  alias PotokIdeWeb.{FormLinks, MessageLinks, PublicPreview}

  @cache_ttl :timer.hours(6)
  @max_title_length 200
  @max_description_length 300
  @max_site_name_length 80
  @max_url_length 2048
  @url_pattern ~r{https?://[^\s<>"'`]+}iu
  @trailing_punctuation ~r/[.,;:!?'"*_~]+\z/u

  @doc "True when previews are fetched off the caller (false in tests)."
  def async?, do: config(:async, true)

  @doc """
  Runs `fun`, which fetches a preview and keeps it, off the caller under
  `PotokIde.LinkPreviews.Fetchers`, or on the caller while `async?/0` is
  false. Previews are a nicety: when three are being fetched already, `fun`
  does not run, rather than adding another page download to memory.
  """
  def run(fun) when is_function(fun, 0) do
    if async?() do
      case Task.Supervisor.start_child(PotokIde.LinkPreviews.Fetchers, fun) do
        {:ok, _pid} -> :ok
        {:error, :max_children} -> :ok
      end
    else
      fun.()
      :ok
    end
  end

  @doc """
  The first http(s) link of a value's content, or nil. Links in code blocks
  and inline code do not count, trailing punctuation (and a closing bracket
  without its opening one) is not part of the link, and a link to Potok itself
  only counts where it gets a card (`fetch/2`, with the same `opts`).
  """
  def first_url(content, opts \\ [])

  def first_url(content, opts) when is_binary(content) do
    content
    |> String.replace(~r/```.*?(?:```|\z)/su, " ")
    |> String.replace(~r/`[^`\n]*`/u, " ")
    |> then(&Regex.scan(@url_pattern, &1))
    |> Enum.flat_map(fn [candidate] -> List.wrap(clean_url(candidate)) end)
    |> Enum.find(&(not own_url?(&1) or match?({:ok, _}, own_preview(&1, opts))))
  end

  def first_url(_content, _opts), do: nil

  @doc "True for a link to Potok itself."
  def own_url?(url) when is_binary(url) do
    case URI.new(url) do
      {:ok, %URI{host: host}} when is_binary(host) ->
        String.downcase(host) == PotokIdeWeb.Endpoint.host()

      _ ->
        false
    end
  end

  defp clean_url(candidate) do
    url =
      candidate
      |> String.replace("&amp;", "&")
      |> trim_url_end()

    case URI.new(url) do
      {:ok, %URI{host: host}}
      when is_binary(host) and host != "" and byte_size(url) <= @max_url_length ->
        url

      _ ->
        nil
    end
  end

  # "(see https://example.com/a_(b))." keeps the `)` that belongs to the link.
  defp trim_url_end(url) do
    trimmed = String.replace(url, @trailing_punctuation, "")

    trimmed =
      cond do
        unbalanced_end?(trimmed, "(", ")") -> String.slice(trimmed, 0..-2//1)
        unbalanced_end?(trimmed, "[", "]") -> String.slice(trimmed, 0..-2//1)
        true -> trimmed
      end

    if trimmed == url, do: url, else: trim_url_end(trimmed)
  end

  defp unbalanced_end?(url, open, close) do
    String.ends_with?(url, close) and
      length(String.split(url, close)) > length(String.split(url, open))
  end

  @doc """
  `{:ok, preview}` for a page with a title or a description, `:error`
  otherwise. Never raises: previews are best effort.

  With `closed_forms: true`, a link to a form may get a card only the form's
  members see (`visible/2`); without it, only one any reader may see. With
  `message_links: true`, a link to a chat message gets the message's ref
  (`PotokIdeWeb.MessageLinks.ref/1`).
  """
  def fetch(url, opts \\ []) when is_binary(url) do
    cond do
      own_url?(url) -> own_preview(url, opts)
      config(:cache_ttl, @cache_ttl) == 0 -> fetch_uncached(url)
      true -> fetch_cached(url)
    end
  end

  # A message's card, a form's, or the card a guest gets. A card for the
  # form's members, or for whoever reads the message, carries the guest's,
  # which the others see in its place. A message's comes first: a link to a
  # message in a form's chat names the form too.
  defp own_preview(url, opts) do
    with true <- Keyword.get(opts, :message_links, false),
         {:ok, ref} <- MessageLinks.ref(url) do
      {:ok, put_guest_card(ref, url)}
    else
      _ -> form_or_guest_preview(url, opts)
    end
  end

  defp form_or_guest_preview(url, opts) do
    case FormLinks.card(url) do
      {:ok, %{"open" => true} = card} ->
        {:ok, card}

      {:ok, card} ->
        if Keyword.get(opts, :closed_forms, false),
          do: {:ok, put_guest_card(card, url)},
          else: PublicPreview.link_preview(url)

      :error ->
        PublicPreview.link_preview(url)
    end
  end

  defp put_guest_card(card, url) do
    case PublicPreview.link_preview(url) do
      {:ok, guest} -> Map.put(card, "guest", guest)
      :error -> card
    end
  end

  @doc """
  What `viewer_member?` lets a viewer see of a kept preview: all of it, but
  for a form's card only its members see, which shows to members and leaves
  the others the card a guest gets, if there is one. nil for nothing.

  A message's card (`MessageLinks`) holds no text to show: the page draws
  the message itself for those who may read it, and here it is only the
  card a guest gets.
  """
  def visible(%{"url" => url} = preview, viewer_member?) when is_binary(url) do
    cond do
      MessageLinks.value_id(preview) -> visible(preview["guest"], false)
      is_nil(members_only_group_id(preview)) or viewer_member? == true -> preview
      true -> visible(preview["guest"], false)
    end
  end

  def visible(_preview, _viewer_member?), do: nil

  @doc "The form whose members alone see the card `preview`, or nil for a card anyone sees."
  def members_only_group_id(%{"kind" => "message"}), do: nil

  def members_only_group_id(%{"group_id" => group_id} = preview) when is_integer(group_id),
    do: if(preview["open"] == true, do: nil, else: group_id)

  def members_only_group_id(_preview), do: nil

  @doc """
  The values or notices whose kept card is of a Potok group that is gone,
  without it: the card would name a group nobody opens any more, and lead to
  a page that is not there. One query for all of them, and none when no card
  is of a Potok group.
  """
  def forget_gone_groups(items) when is_list(items) do
    case items |> Enum.flat_map(&group_ids(&1.link_preview)) |> Enum.uniq() do
      [] ->
        items

      ids ->
        alive =
          from(g in Group, where: g.id in ^ids, select: g.id) |> Repo.all() |> MapSet.new()

        Enum.map(items, fn item ->
          if Enum.all?(group_ids(item.link_preview), &MapSet.member?(alive, &1)),
            do: item,
            else: %{item | link_preview: nil}
        end)
    end
  end

  # The groups a card of a link to Potok names: the group of its address, the
  # one it opens on (`?at=`) and a form's.
  defp group_ids(%{"url" => url} = preview) when is_binary(url) do
    form = if is_integer(preview["group_id"]), do: [preview["group_id"]], else: []

    if own_url?(url) do
      %URI{path: path, query: query} = URI.parse(url)

      at =
        case URI.decode_query(query || "") do
          %{"at" => at} -> [at]
          _ -> []
        end

      address =
        case String.split(path || "", "/", trim: true) do
          ["groups", id | _] -> [id]
          _ -> []
        end

      form ++ Enum.flat_map(address ++ at, &parse_group_id/1)
    else
      form
    end
  end

  defp group_ids(_preview), do: []

  defp parse_group_id(text) do
    case Integer.parse(text) do
      {id, ""} when id > 0 -> [id]
      _ -> []
    end
  end

  defp fetch_cached(url) do
    PotokIde.Cache.fetch({:link_preview, url}, config(:cache_ttl, @cache_ttl), fn ->
      fetch_uncached(url)
    end)
  end

  defp fetch_uncached(url) do
    case HTTP.get_html(url) do
      {:ok, html, page_url} -> parse(html, page_url, url)
      :error -> :error
    end
  rescue
    _exception -> :error
  end

  @doc """
  The preview of the page at `page_url` that `url` led to. Open Graph tags
  come first, then Twitter cards, then plain `<title>` and description.
  Only https images are kept: an http one would be mixed content.
  """
  def parse(html, page_url, url \\ nil) when is_binary(html) and is_binary(page_url) do
    document = LazyHTML.from_document(html)

    title =
      document
      |> meta(["og:title", "twitter:title"])
      |> Kernel.||(title_tag(document))
      |> clean_text(@max_title_length)

    description =
      document
      |> meta(["og:description", "twitter:description", "description"])
      |> clean_text(@max_description_length)

    if title || description do
      image =
        meta(document, [
          "og:image:secure_url",
          "og:image",
          "og:image:url",
          "twitter:image",
          "twitter:image:src"
        ])

      site_name =
        document
        |> meta(["og:site_name", "application-name"])
        |> Kernel.||(page_host(page_url))
        |> clean_text(@max_site_name_length)

      {:ok,
       %{
         "url" => url || page_url,
         "title" => title,
         "description" => description,
         "site_name" => site_name,
         "image_url" => image_url(image, page_url)
       }}
    else
      :error
    end
  end

  # The first non-blank `content` among `<meta>` tags named (`property` or
  # `name`) after `names`, tried in order.
  defp meta(document, names) do
    Enum.find_value(names, fn name ->
      document
      |> LazyHTML.query(~s(meta[property="#{name}" i], meta[name="#{name}" i]))
      |> LazyHTML.attribute("content")
      |> Enum.find(&(is_binary(&1) and String.trim(&1) != ""))
    end)
  end

  defp title_tag(document) do
    case Enum.at(LazyHTML.query(document, "head > title"), 0) do
      nil -> nil
      title -> LazyHTML.text(title)
    end
  end

  defp clean_text(nil, _max_length), do: nil

  defp clean_text(text, max_length) do
    text
    |> UTF8.replace_invalid()
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
    |> case do
      "" ->
        nil

      text ->
        if String.length(text) <= max_length,
          do: text,
          else: String.trim_trailing(String.slice(text, 0, max_length - 1)) <> "…"
    end
  end

  defp image_url(nil, _page_url), do: nil

  defp image_url(src, page_url) do
    case URI.merge(page_url, String.trim(src)) do
      %URI{scheme: "https", host: host} = uri when is_binary(host) and host != "" ->
        image_url = URI.to_string(uri)
        if byte_size(image_url) <= @max_url_length, do: image_url

      _ ->
        nil
    end
  rescue
    ArgumentError -> nil
  end

  defp page_host(page_url) do
    case URI.parse(page_url) do
      %URI{host: "www." <> host} -> host
      %URI{host: host} -> host
    end
  end

  defp config(key, default) do
    :potok_ide
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(key, default)
  end
end
