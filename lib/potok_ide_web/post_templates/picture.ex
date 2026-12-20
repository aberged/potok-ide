defmodule PotokIdeWeb.PostTemplates.Picture do
  @moduledoc """
  The addresses of a chat file used as a picture or a video in a description,
  and of a document an app keeps.

  Two kinds of address:

    * `path/1` is what a description stores: `/pictures/i/<id>`, with no
      signature. It is no route of its own; it is signed when the description
      is shown (`sign_html/1`), and that address (`link/1`) works for
      #{div(30 * 24 * 60 * 60, 86_400)} days (`verify/1`). A description is
      rendered for whoever reads it, so each rendering gives a fresh address:
      a copy someone kept dies days after it was last shown, even if they left
      the group.
    * `address/1` is a signed address that keeps working: the picture of an app
      or of a site, whose code is not rendered again by Potok (`AppFiles`,
      `SiteBuilder`). Those tokens are read back with no age.

  Descriptions written before the links expired hold `address/1`'s form: that
  address still opens (an app's or a site's picture cannot be told from it),
  and the first rendering of the description replaces it with a fresh link.

  The signature comes from `secret_key_base`, so changing that key breaks every
  address stored in a description.
  """

  use PotokIdeWeb, :verified_routes

  alias PotokIdeWeb.Endpoint

  # The addresses of apps' and sites' own pictures: no age.
  @salt "description picture"
  # The links a description is shown with: fresh at every rendering.
  @link_salt "description picture link"
  @max_age 30 * 24 * 60 * 60

  # `src`/`href` of a picture or a document, or `poster` of a video, in any of
  # the forms above: `/pictures/i/<id>` (what a description stores now) or
  # `/pictures/<token>`, absolute (as `address/1` writes) or relative (as
  # imported sites hold). A `Phoenix.Token` is base64url with a `.` between
  # payload and signature.
  @address_regex ~r{(src|href|poster)="((?:https?://[^/"]+)?)/pictures/(?:i/)?([A-Za-z0-9_.-]+)"}

  @doc "How long a link a description is shown with works, in seconds."
  def max_age, do: @max_age

  @doc "The address a description stores: no signature, signed when it is shown."
  def path(%PotokIde.Social.ValueAttachment{id: id}), do: "/pictures/i/#{id}"

  @doc "A signed address that keeps working: an app's or a site's own picture."
  def address(%PotokIde.Social.ValueAttachment{id: id}), do: url(~p"/pictures/#{sign(@salt, id)}")

  @doc "A fresh signed address of a description's picture, for a rendering now."
  def link(id) when is_integer(id), do: url(~p"/pictures/#{sign(@link_salt, id)}")

  @doc """
  The id of the file a link stands for, while the link is fresh — or an app's
  or a site's picture by its own address, which has no age.
  """
  def verify(token) when is_binary(token) do
    case Phoenix.Token.verify(Endpoint, @link_salt, token, max_age: @max_age) do
      {:ok, id} ->
        {:ok, id}

      {:error, _expired_or_another} ->
        Phoenix.Token.verify(Endpoint, @salt, token, max_age: :infinity)
    end
  end

  def verify(_token), do: {:error, :invalid}

  @doc """
  `html` with the addresses of its pictures made fresh: what a description
  stores (`/pictures/i/<id>`), and the addresses kept from before the links
  expired. A token that is neither is left as it is.
  """
  def sign_html(html) when is_binary(html) do
    if String.contains?(html, "/pictures/") do
      Regex.replace(@address_regex, html, fn whole, attribute, origin, code ->
        case picture_id(code, origin) do
          {:ok, id} -> ~s(#{attribute}="#{link(id)}")
          :error -> whole
        end
      end)
    else
      html
    end
  end

  def sign_html(html), do: html

  # An id (`/pictures/i/<id>`, only on Potok's own address or none at all) or a
  # token an earlier rendering, an app or a site wrote — a token proves whose it
  # is, so another host's address that holds one is Potok's too.
  defp picture_id(code, origin) do
    case Integer.parse(code) do
      {id, ""} when id > 0 -> if own_origin?(origin), do: {:ok, id}, else: :error
      _token -> read_token(code)
    end
  end

  defp own_origin?(""), do: true
  defp own_origin?(origin), do: URI.parse(origin).host == own_host()

  defp own_host, do: URI.parse(Endpoint.url()).host

  defp read_token(code) do
    with :error <-
           fresh_or_app_id(Phoenix.Token.verify(Endpoint, @link_salt, code, max_age: :infinity)),
         :error <-
           fresh_or_app_id(Phoenix.Token.verify(Endpoint, @salt, code, max_age: :infinity)) do
      :error
    else
      {:ok, id} -> {:ok, id}
    end
  end

  defp fresh_or_app_id({:ok, id}) when is_integer(id), do: {:ok, id}
  defp fresh_or_app_id(_invalid), do: :error

  defp sign(salt, id), do: Phoenix.Token.sign(Endpoint, salt, id)
end
