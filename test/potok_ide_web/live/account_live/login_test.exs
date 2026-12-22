defmodule PotokIdeWeb.AccountLive.LoginTest do
  use PotokIdeWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import PotokIde.AccountsFixtures

  describe "login page" do
    test "renders login page", %{conn: conn} do
      {:ok, lv, html} = live(conn, ~p"/accounts/log-in")

      assert html =~ "Log in"
      assert html =~ "Log in with email"
      assert has_element?(lv, "#login-magic-card #login_form_magic_email")
      assert has_element?(lv, "#login-magic-card a[href='/accounts/log-in/password']")
    end

    test "keeps the old address of the page", %{conn: conn} do
      {:ok, lv, html} = live(conn, ~p"/accounts/log-in/magic-link")

      assert html =~ "Log in with email"
      assert has_element?(lv, "#login-magic-card #login_form_magic")
    end

    test "uses the landing page's look, with the way back to it", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/accounts/log-in")

      assert has_element?(lv, "#guest-header #guest-about-link[href='/']")
      assert has_element?(lv, "#guest-footer")
      assert has_element?(lv, "#login-magic-card #login_form_magic")
      assert has_element?(lv, "#login-magic-card-invitation-note a[href='/#landing-join']")
      assert has_element?(lv, "#login-magic-card-terms-note a[href='/terms']")
      assert has_element?(lv, "#login-magic-card-terms-note a[href='/privacy-policy']")
    end

    test "renders PWA metadata in the shared root layout", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/accounts/log-in")

      assert html =~ ~s(rel="manifest")
      assert html =~ "/manifest.webmanifest"
      assert html =~ "/images/pwa/icon-180.png"
      assert html =~ ~s(name="theme-color")
      assert html =~ ~s|media="(prefers-color-scheme: dark)"|
      assert html =~ ~s(id="app-update-toast")
      assert html =~ ~s(id="lp-action-sheet")
    end

    test "renders login page in Cyrillic when locale is stored in session", %{conn: conn} do
      {:ok, _lv, html} =
        conn
        |> init_test_session(%{locale: "sr_Cyrl"})
        |> live(~p"/accounts/log-in")

      assert html =~ "Пријави се"
      assert html =~ "Пријави се имејлом"
    end
  end

  describe "account login - magic link" do
    # Sending is `AccountSessionControllerTest`'s: the form is a plain POST, so
    # the rate limit can see the IP.
    test "the form posts to the controller that sends the link", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/accounts/log-in")

      assert has_element?(
               lv,
               ~s(#login_form_magic[action="/accounts/log-in/magic-link"][method="post"])
             )

      refute has_element?(lv, "#login_form_magic[phx-submit]")
    end

    test "shows the check-your-email screen with the typed address", %{conn: conn} do
      {:ok, lv, html} = sent_page(conn, "someone@example.com")

      assert html =~ "Check your email"
      assert html =~ "someone@example.com"
      assert html =~ "If there is a Potok account for"
      assert html =~ "Open your email and follow the link to log in."
      assert has_element?(lv, "#login-magic-sent")
      refute has_element?(lv, "#login_form_magic")
    end

    test "offers the same link again, to the same address", %{conn: conn} do
      {:ok, lv, _html} = sent_page(conn, "someone@example.com")

      assert has_element?(
               lv,
               ~s(#login_form_magic_resend[action="/accounts/log-in/magic-link"][method="post"] input[name="account[email]"][value="someone@example.com"])
             )
    end

    test "goes back to the form with the address filled in", %{conn: conn} do
      {:ok, lv, _html} = sent_page(conn, "someone@example.com")

      lv |> element("#login-magic-another-address") |> render_click()

      assert has_element?(lv, ~s(#login_form_magic_email[value="someone@example.com"]))
      refute has_element?(lv, "#login-magic-sent")
    end

    test "shows the check-your-email screen in Cyrillic", %{conn: conn} do
      conn =
        conn
        |> init_test_session(%{locale: "sr_Cyrl"})
        |> post(~p"/accounts/log-in/magic-link", %{
          "account" => %{"email" => "someone@example.com"}
        })

      {:ok, _lv, html} = live(recycle(conn), ~p"/accounts/log-in")

      assert html =~ "Провери свој имејл"
      assert html =~ "Отвори свој имејл и прати линк"
    end
  end

  describe "authenticated account" do
    setup %{conn: conn} do
      account = account_fixture()
      %{account: account, conn: log_in_account(conn, account)}
    end

    test "redirects to home with flash message", %{conn: conn} do
      assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/accounts/log-in")
    end
  end

  # Asks for a link the way the form does (a plain POST), then opens the page
  # the controller redirects to, flash and all.
  defp sent_page(conn, email) do
    conn =
      post(conn, ~p"/accounts/log-in/magic-link", %{
        "account" => %{"email" => email}
      })

    assert redirected_to(conn) == ~p"/accounts/log-in"
    live(recycle(conn), ~p"/accounts/log-in")
  end
end
