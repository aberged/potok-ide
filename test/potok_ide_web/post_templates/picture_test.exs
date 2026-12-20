defmodule PotokIdeWeb.PostTemplates.PictureTest do
  @moduledoc """
  A description stores `/pictures/i/<id>`; the page shows it signed for a
  month (`Picture.sign_html/1`), and an address kept from before the links
  expired is drawn signed too, while an app's or a site's own picture keeps the
  address it was given (`Picture.address/1`).
  """

  use ExUnit.Case, async: true

  alias PotokIde.Social.ValueAttachment
  alias PotokIdeWeb.PostTemplates.Picture

  @picture %ValueAttachment{id: 42}

  defp signed_urls(html) do
    ~r/(?:src|href)="([^"]+)"/
    |> Regex.scan(html, capture: :all_but_first)
    |> List.flatten()
  end

  defp token(url), do: url |> URI.parse() |> Map.fetch!(:path) |> Path.basename()

  test "a description stores an address without a signature" do
    assert Picture.path(@picture) == "/pictures/i/42"
  end

  test "an app's or a site's picture keeps the address it was given, and it has no age" do
    address = Picture.address(@picture)
    assert address =~ ~r{\Ahttps?://.+/pictures/[A-Za-z0-9_.-]+\z}
    assert {:ok, 42} = Picture.verify(token(address))
  end

  test "a description's picture is signed when it is drawn, and the link opens" do
    [url] = Picture.sign_html(~s(<img src="#{Picture.path(@picture)}" alt="">)) |> signed_urls()

    assert {:ok, 42} = Picture.verify(token(url))
  end

  test "an address kept from before the links expired is drawn signed again" do
    kept = token(Picture.address(@picture))
    html = ~s(<img src="https://potok.rs/pictures/#{kept}"> <a href="/pictures/#{kept}">file</a>)

    assert [url, relative] = signed_urls(Picture.sign_html(html))
    refute url =~ kept
    refute relative =~ kept
    assert {:ok, 42} = Picture.verify(token(url))
  end

  test "leaves an address that is no picture of Potok's as it is" do
    html =
      ~s(<img src="/pictures/not-a-token"> <img src="https://example.com/pictures/abc"> ) <>
        ~s(<img src="https://example.com/pictures/123">)

    assert Picture.sign_html(html) == html
  end

  test "signs an id on Potok's own address too" do
    own = PotokIdeWeb.Endpoint.url()
    [url] = Picture.sign_html(~s(<img src="#{own}/pictures/i/7">)) |> signed_urls()

    assert {:ok, 7} = Picture.verify(token(url))
  end

  test "signs a video's poster as well" do
    html = Picture.sign_html(~s(<video src="/pictures/i/7" poster="/pictures/i/8"></video>))

    [poster] = Regex.run(~r/poster="([^"]+)"/, html, capture: :all_but_first)
    assert {:ok, 8} = Picture.verify(token(poster))
  end

  test "refuses a token of another salt or none" do
    assert {:error, _reason} = Picture.verify("garbage")
    assert {:error, _reason} = Picture.verify(nil)
  end
end
