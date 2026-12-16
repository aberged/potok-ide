defmodule PotokIde.Social.SiteImport.WordPress do
  @moduledoc """
  Another site's content through the WordPress REST API (`/wp-json/wp/v2`),
  which a WordPress site answers without signing in: its published posts,
  pages, categories and media, and the files themselves.

  Tests plug in `Req.Test` through the `:req_options` config.
  """

  @defaults [user_agent: "Potok/1.0 (+https://potok.rs)", req_options: []]
  @per_page 100
  @max_pages 20
  @max_file_bytes 25 * 1024 * 1024
  # A site's redirect is followed by Potok itself, so each hop is checked
  # (`LinkPreviews.HTTP.public_url?/1`): an address a site answers with must
  # not lead to Potok's own network.
  @max_redirects 2

  @doc """
  Everything the site shows: `{:ok, %{posts:, pages:, categories:, media:}}`,
  each a list of the API's objects (string keys), or `{:error, reason}`.
  """
  def fetch(base) when is_binary(base) do
    [posts: "posts", pages: "pages", categories: "categories", media: "media"]
    |> Enum.reduce_while({:ok, %{}}, fn {key, name}, {:ok, site} ->
      case collection(base, name) do
        {:ok, items} -> {:cont, {:ok, Map.put(site, key, items)}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp collection(base, name, page \\ 1, items \\ []) do
    url = String.trim_trailing(base, "/") <> "/wp-json/wp/v2/" <> name

    case get_public(url, params: [per_page: @per_page, page: page], redirects: 0) do
      {:ok, %Req.Response{status: 200, body: more} = response} when is_list(more) ->
        items = items ++ more
        pages = response |> Req.Response.get_header("x-wp-totalpages") |> count()

        if page < pages and page < @max_pages and more != [],
          do: collection(base, name, page + 1, items),
          else: {:ok, items}

      {:ok, %Req.Response{status: status}} ->
        {:error, {:wordpress, name, status}}

      {:error, reason} ->
        {:error, {:wordpress, name, reason}}
    end
  end

  defp count([value | _]) do
    case Integer.parse(value) do
      {number, ""} -> number
      _other -> 1
    end
  end

  defp count(_none), do: 1

  @doc """
  Downloads the file at `url` into `path`: `{:ok, content_type}`, the type
  the server named without its parameters, or `{:error, reason}`. A file
  over #{div(@max_file_bytes, 1024 * 1024)} MB is refused.
  """
  def download(url, path) when is_binary(url) and is_binary(path) do
    case get_public(encode(url), decode_body: false) do
      {:ok, %Req.Response{status: 200, body: body} = response} when is_binary(body) ->
        if byte_size(body) > @max_file_bytes do
          {:error, :too_large}
        else
          File.write!(path, body)

          type =
            response
            |> Req.Response.get_header("content-type")
            |> List.first("")
            |> String.split(";")
            |> hd()
            |> String.trim()
            |> String.downcase()

          {:ok, type}
        end

      {:ok, %Req.Response{status: status}} ->
        {:error, {:status, status}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Names of files may be written in Cyrillic or with quotes: the address
  # goes out with them encoded, and what was encoded stays as it was.
  defp encode(url), do: URI.encode(url, &(&1 > 32 and &1 < 127 and &1 != ?"))

  # Only a public address is asked (`LinkPreviews.HTTP.public_url?/1`), and a
  # redirect is followed here, hop by hop, so each one is checked again.
  defp get_public(url, opts) do
    redirects = Keyword.get(opts, :redirects, @max_redirects)
    follow(url, Keyword.delete(opts, :redirects), redirects)
  end

  defp follow(url, opts, redirects) do
    with true <- PotokIde.LinkPreviews.HTTP.public_url?(url) || {:error, :invalid_endpoint} do
      case get(url, Keyword.put(opts, :redirect, false)) do
        {:ok, %Req.Response{status: status} = response}
        when status in [301, 302, 303, 307, 308] ->
          case Req.Response.get_header(response, "location") do
            [location | _] when redirects > 0 ->
              url |> URI.merge(location) |> URI.to_string() |> follow(opts, redirects - 1)

            _ ->
              {:error, {:status, status}}
          end

        other ->
          other
      end
    end
  end

  defp get(url, opts) do
    config = config()

    [
      url: url,
      headers: [{"user-agent", config[:user_agent]}],
      retry: :transient,
      max_retries: 2,
      connect_options: [timeout: 10_000],
      receive_timeout: 60_000
    ]
    |> Keyword.merge(opts)
    |> Keyword.merge(config[:req_options])
    |> Req.get()
  end

  defp config do
    Keyword.merge(@defaults, Application.get_env(:potok_ide, __MODULE__, []))
  end
end
