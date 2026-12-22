defmodule PotokIdeWeb.ErrorPageTest do
  use PotokIdeWeb.ConnCase

  import PotokIde.EventsFixtures, only: [account_with_profile!: 1]

  defp unique(name), do: "#{name}#{System.unique_integer([:positive])}"

  defp page404(conn, path) do
    conn |> get(path) |> html_response(404) |> LazyHTML.from_document()
  end

  defp count(document, selector), do: Enum.count(LazyHTML.query(document, selector))

  defp text(document, selector) do
    document |> LazyHTML.query(selector) |> LazyHTML.text() |> String.trim()
  end

  describe "a path that matches no route" do
    test "is a page of Potok, in the guest layout", %{conn: conn} do
      html = conn |> get("/nema-ga") |> html_response(404)
      document = LazyHTML.from_document(html)

      assert count(document, "#error-page") == 1
      assert text(document, "#error-code") == "404"
      assert text(document, "#error-title") == "This page does not exist."
      assert count(document, "#guest-header") == 1
      assert count(document, "#guest-footer") == 1
      assert count(document, "#error-home-link[href='/']") == 1
      assert count(document, "#error-help-link[href='/pomoc']") == 1
      refute html =~ "Not Found"
    end

    test "tells a search engine not to keep it", %{conn: conn} do
      document = page404(conn, "/nema-ga")

      assert count(document, ~s(meta[name="robots"][content="noindex"])) == 1
    end

    test "speaks Serbian to a visitor who never chose a language" do
      document =
        Phoenix.ConnTest.build_conn()
        |> get("/nema-ga")
        |> html_response(404)
        |> LazyHTML.from_document()

      assert count(document, ~s(html[lang="sr"])) == 1
      assert text(document, "#error-title") == "Ove stranice nema."
    end

    test "follows the language in the address and the one of the browser" do
      english =
        Phoenix.ConnTest.build_conn()
        |> get("/nema-ga?locale=en")
        |> html_response(404)
        |> LazyHTML.from_document()

      assert text(english, "#error-title") == "This page does not exist."

      cyrillic =
        Phoenix.ConnTest.build_conn()
        |> put_req_header("accept-language", "sr-Cyrl-RS,sr;q=0.9")
        |> get("/nema-ga")
        |> html_response(404)
        |> LazyHTML.from_document()

      assert count(cyrillic, ~s(html[lang="sr-Cyrl"])) == 1
      assert text(cyrillic, "#error-title") =~ ~r/\p{Cyrillic}/u
    end

    test "keeps answering JSON to a client that asks for JSON", %{conn: conn} do
      conn = conn |> put_req_header("accept", "application/json") |> get("/nema-ga")

      assert json_response(conn, 404) == %{"errors" => %{"detail" => "Not Found"}}
    end
  end

  describe "a route that sends 404" do
    test "an unknown tutorial of the help", %{conn: conn} do
      document = page404(conn, "/pomoc/nema-ga")

      assert count(document, "#error-page") == 1
      assert text(document, "#error-title") == "This page does not exist."
    end
  end

  describe "a group that no longer exists" do
    test "is a 404 page with a way back to the groups" do
      {account, _profile} = account_with_profile!(unique("brisan"))

      # A visitor who never chose a language: ConnCase starts its conns in English.
      conn = Phoenix.ConnTest.build_conn() |> log_in_account(account)

      # The endpoint draws the page and sends it, then raises the exception
      # again (`Phoenix.Endpoint.RenderErrors`); `assert_error_sent/2` takes it.
      {404, _headers, body} = assert_error_sent(404, fn -> get(conn, "/groups/999999999") end)
      document = LazyHTML.from_document(body)

      assert count(document, "#error-page") == 1
      assert text(document, "#error-code") == "404"
      assert text(document, "#error-title") == "Ove stranice nema."
      assert count(document, "#error-home-link[href='/groups']") == 1
      assert count(document, "#error-help-link[href='/pomoc']") == 1
    end
  end
end
