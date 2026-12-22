defmodule PotokIdeWeb.ErrorHTMLTest do
  use PotokIdeWeb.ConnCase, async: true

  # Brings render_to_string/4 for testing the templates directly
  import Phoenix.Template, only: [render_to_string: 4]

  alias PotokIdeWeb.ErrorHTML

  defp page(conn, status, assigns \\ %{}) do
    ErrorHTML
    |> render_to_string(status, "html", Map.put(assigns, :conn, conn))
    |> LazyHTML.from_fragment()
  end

  defp count(document, selector), do: Enum.count(LazyHTML.query(document, selector))

  defp text(document, selector) do
    document |> LazyHTML.query(selector) |> LazyHTML.text() |> String.trim()
  end

  test "404.html is a page of Potok in the guest layout" do
    document = page(build_conn(), "404")

    assert count(document, "#error-page") == 1
    assert text(document, "#error-code") == "404"
    assert text(document, "#error-title") == "This page does not exist."
    assert count(document, "#guest-header") == 1
    assert count(document, "#guest-footer") == 1
    assert count(document, "#error-home-link[href='/']") == 1
    assert count(document, "#error-help-link[href='/pomoc']") == 1
  end

  test "404.html leads a signed-in visitor back to the groups" do
    document = page(build_conn(), "404", %{current_scope: %{account: %{}}})

    assert count(document, "#error-home-link[href='/groups']") == 1
    assert count(document, "#guest-back-link[href='/groups']") == 1
  end

  test "500.html asks for another try and has no help link" do
    document = page(build_conn(), "500")

    assert text(document, "#error-code") == "500"
    assert text(document, "#error-title") == "Something went wrong."
    assert count(document, "#error-help-link") == 0
    assert count(document, "#error-home-link[href='/']") == 1
  end

  test "every other status keeps the words Phoenix gives it" do
    assert render_to_string(ErrorHTML, "503", "html", %{}) == "Service Unavailable"
    assert render_to_string(ErrorHTML, "403", "html", %{}) == "Forbidden"
  end
end
