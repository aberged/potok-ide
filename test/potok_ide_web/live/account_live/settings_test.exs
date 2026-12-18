defmodule PotokIdeWeb.AccountLive.SettingsTest do
  use PotokIdeWeb.ConnCase, async: false

  alias PotokIde.Accounts
  alias PotokIde.Accounts.PushSubscription
  alias PotokIde.Social
  import Phoenix.LiveViewTest
  import PotokIde.AccountsFixtures

  defp conn_with_current_profile(conn, attrs \\ %{}) do
    account = account_fixture()

    {:ok, _profile} =
      Social.create_profile_for_account(account, %{
        username: "sett#{System.unique_integer([:positive])}",
        profile_picture_url: nil,
        description: "",
        description_format: :markdown,
        sharing: :unique
      })

    account = Accounts.get_account!(account.id)

    updated_conn =
      case attrs do
        %{token_authenticated_at: token_authenticated_at} ->
          log_in_account(conn, account, token_authenticated_at: token_authenticated_at)

        _attrs ->
          log_in_account(conn, account)
      end

    {updated_conn, account}
  end

  describe "Settings page" do
    test "renders settings page", %{conn: conn} do
      {conn, _account} = conn_with_current_profile(conn)

      {:ok, lv, html} =
        conn
        |> live(~p"/accounts/settings")

      assert html =~ "Account Settings"
      assert html =~ "Manage your account email address and password settings"
      assert html =~ "Push Notifications"
      assert html =~ "Stored Push Subscriptions"
      assert has_element?(lv, "#email_form")
      assert has_element?(lv, "#password_form")
      assert has_element?(lv, "#push-notifications-panel[data-i18n]")
      assert has_element?(lv, "#push-subscriptions-panel")

      # The page header and cards of the other top-level pages.
      assert has_element?(lv, "#settings-header h1", "Account Settings")
      assert has_element?(lv, "#settings-email #email_form")
      assert has_element?(lv, "#settings-password #password_form")
      assert has_element?(lv, "#email_form input[name='account[email]'][readonly]")
      assert has_element?(lv, "#push-subscriptions-panel details")
      assert has_element?(lv, "#settings-preferences a[href='/locale/sr']")
      assert has_element?(lv, "#settings-preferences [data-phx-theme='system']")
      assert has_element?(lv, "#settings-account #settings-version", PotokIde.Version.vsn())
    end

    test "renders stored push subscriptions for the logged in account", %{conn: conn} do
      {conn, account} = conn_with_current_profile(conn)

      {:ok, native_subscription} =
        Accounts.upsert_push_subscription(account, %{
          subscription_type: :fcm,
          device_platform: :android,
          device_token: "native-token-#{System.unique_integer([:positive])}",
          user_agent: "Android"
        })

      {:ok, web_subscription} =
        Accounts.upsert_push_subscription(account, %{
          subscription_type: :web_push,
          device_platform: :web,
          endpoint: "https://example.test/push/#{System.unique_integer([:positive])}",
          auth: "auth-key",
          p256dh: "p256dh-key",
          user_agent: "Firefox"
        })

      {:ok, lv, _html} =
        conn
        |> live(~p"/accounts/settings")

      assert has_element?(lv, "#push-subscriptions-list")
      assert has_element?(lv, "#push-subscription-#{native_subscription.id}")
      assert has_element?(lv, "#push-subscription-#{web_subscription.id}")
      assert render(lv) =~ PushSubscription.identifier(native_subscription)
      assert render(lv) =~ PushSubscription.identifier(web_subscription)
    end

    test "redirects if account is not logged in", %{conn: conn} do
      assert {:error, redirect} = live(conn, ~p"/accounts/settings")

      assert {:redirect, %{to: path, flash: flash}} = redirect
      assert path == ~p"/accounts/log-in"
      assert %{"error" => "You must log in to access this page."} = flash
    end

    # With no profile at all it is no error: `/profiles` opens the modal that
    # makes the first one.
    test "redirects if account has no current profile", %{conn: conn} do
      {:error, redirect} =
        conn
        |> log_in_account(account_fixture())
        |> live(~p"/accounts/settings")

      assert {:redirect, %{to: path, flash: flash}} = redirect
      assert path == ~p"/profiles"
      refute flash["error"]
    end
  end

  # Accounts of the fixtures get emails of their own.
  defp empty_mailbox do
    receive do
      {:email, _email} -> empty_mailbox()
    after
      0 -> :ok
    end
  end

  describe "update email form" do
    setup %{conn: conn} do
      {conn, account} = conn_with_current_profile(conn)
      %{conn: conn, account: account}
    end

    test "updates the account email", %{conn: conn, account: account} do
      new_email = unique_account_email()

      {:ok, lv, _html} = live(conn, ~p"/accounts/settings")

      result =
        lv
        |> form("#email_form", %{
          "account" => %{"email" => new_email}
        })
        |> render_submit()

      assert result =~ "A link to confirm your email"
      assert Accounts.get_account_by_email(account.email)
    end

    test "the answer does not tell whether the address has an account", %{
      conn: conn,
      account: account
    } do
      taken = account_fixture()
      empty_mailbox()

      answers =
        for email <- [taken.email, String.upcase(taken.email), unique_account_email()] do
          {:ok, lv, _html} = live(conn, ~p"/accounts/settings")

          html = render_hook(lv, "update_email", %{"account" => %{"email" => email}})

          refute html =~ "has already been taken"
          assert_received {:email, %Swoosh.Email{to: [{"", ^email}], subject: subject}}
          {lv |> element("#flash-info p") |> render(), subject}
        end

      assert [answer, answer, answer] = answers
      assert Accounts.get_account!(account.id).email == account.email
    end

    test "the account's own address is no change", %{conn: conn, account: account} do
      {:ok, lv, _html} = live(conn, ~p"/accounts/settings")

      assert render_hook(lv, "update_email", %{"account" => %{"email" => account.email}}) =~
               "did not change"

      refute has_element?(lv, "#flash-info")
    end

    test "shows an error when the confirmation email cannot be sent", %{conn: conn} do
      original_mailer_config = Application.fetch_env!(:potok_ide, PotokIde.Mailer)

      on_exit(fn ->
        Application.put_env(:potok_ide, PotokIde.Mailer, original_mailer_config)
      end)

      Application.put_env(:potok_ide, PotokIde.Mailer,
        adapter: Swoosh.Adapters.Gmail,
        from_email: "potok@example.com",
        from_name: "Potok"
      )

      new_email = unique_account_email()

      {:ok, lv, _html} = live(conn, ~p"/accounts/settings")

      _result =
        lv
        |> form("#email_form", %{
          "account" => %{"email" => new_email}
        })
        |> render_submit()

      assert has_element?(lv, "#flash-error")

      assert has_element?(
               lv,
               "#flash-error p",
               "We couldn't send the confirmation email right now. Please try again later."
             )
    end

    test "refuses a new address past the account's limit", %{conn: conn, account: account} do
      {max, _window} = PotokIde.RateLimit.limit(:email_change)
      for _ <- 1..max, do: PotokIde.RateLimit.hit(:email_change, account.id)

      {:ok, lv, _html} = live(conn, ~p"/accounts/settings")

      lv
      |> form("#email_form", %{"account" => %{"email" => unique_account_email()}})
      |> render_submit()

      assert has_element?(lv, "#flash-error p", "Too many requests in a short time.")
      refute has_element?(lv, "#flash-info")
    end

    test "renders errors with invalid data (phx-change)", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/accounts/settings")

      result =
        lv
        |> element("#email_form")
        |> render_change(%{
          "action" => "update_email",
          "account" => %{"email" => "with spaces"}
        })

      assert result =~ "Account Settings"
      assert result =~ "must have the @ sign and no spaces"
    end

    test "renders errors with invalid data (phx-submit)", %{conn: conn, account: account} do
      {:ok, lv, _html} = live(conn, ~p"/accounts/settings")

      result =
        lv
        |> form("#email_form", %{
          "account" => %{"email" => account.email}
        })
        |> render_submit()

      assert result =~ "Account Settings"
      assert result =~ "did not change"
    end
  end

  describe "password form" do
    test "is rendered on the settings page", %{conn: conn} do
      {conn, _account} = conn_with_current_profile(conn)

      {:ok, lv, _html} = live(conn, ~p"/accounts/settings")

      assert has_element?(lv, "#password_form")
      assert has_element?(lv, "#password_form [data-password-toggle]", "")

      assert has_element?(
               lv,
               "#password_form [data-password-toggle] [data-password-show-icon]",
               ""
             )
    end
  end

  describe "confirm email" do
    setup %{conn: conn} do
      account = account_fixture()
      email = unique_account_email()

      token =
        extract_account_token(fn url ->
          Accounts.deliver_account_update_email_instructions(
            %{account | email: email},
            account.email,
            url
          )
        end)

      %{conn: log_in_account(conn, account), token: token, email: email, account: account}
    end

    test "updates the account email once", %{
      conn: conn,
      account: account,
      token: token,
      email: email
    } do
      {:error, redirect} = live(conn, ~p"/accounts/settings/confirm-email/#{token}")

      assert {:live_redirect, %{to: path, flash: flash}} = redirect
      assert path == ~p"/accounts/settings"
      assert %{"info" => message} = flash
      assert message == "Email changed successfully."
      refute Accounts.get_account_by_email(account.email)
      assert Accounts.get_account_by_email(email)

      # use confirm token again
      {:error, redirect} = live(conn, ~p"/accounts/settings/confirm-email/#{token}")
      assert {:live_redirect, %{to: path, flash: flash}} = redirect
      assert path == ~p"/accounts/settings"
      assert %{"error" => message} = flash
      assert message == "Email change link is invalid or it has expired."
    end

    test "whoever reads the mailbox learns that it has an account of its own", %{
      conn: conn,
      account: account,
      token: token,
      email: email
    } do
      other = account_fixture(%{email: email})

      {:error, redirect} = live(conn, ~p"/accounts/settings/confirm-email/#{token}")

      assert {:live_redirect, %{flash: %{"error" => message}}} = redirect
      assert message =~ "That address has an account of its own"
      assert Accounts.get_account!(account.id).email == account.email
      assert Accounts.get_account!(other.id).email == email

      # A link that was made up tells nothing of the kind.
      {:error, redirect} = live(conn, ~p"/accounts/settings/confirm-email/oops")
      assert {:live_redirect, %{flash: %{"error" => message}}} = redirect
      assert message == "Email change link is invalid or it has expired."
    end

    test "does not update email with invalid token", %{conn: conn, account: account} do
      {:error, redirect} = live(conn, ~p"/accounts/settings/confirm-email/oops")
      assert {:live_redirect, %{to: path, flash: flash}} = redirect
      assert path == ~p"/accounts/settings"
      assert %{"error" => message} = flash
      assert message == "Email change link is invalid or it has expired."
      assert Accounts.get_account_by_email(account.email)
    end

    test "redirects if account is not logged in", %{token: token} do
      conn = build_conn()
      {:error, redirect} = live(conn, ~p"/accounts/settings/confirm-email/#{token}")
      assert {:redirect, %{to: path, flash: flash}} = redirect
      assert path == ~p"/accounts/log-in"
      assert %{"error" => message} = flash
      assert message == "You must log in to access this page."
    end
  end
end
