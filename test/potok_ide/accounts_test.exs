defmodule PotokIde.AccountsTest do
  use PotokIde.DataCase

  alias PotokIde.Accounts
  alias PotokIde.Social

  import PotokIde.AccountsFixtures
  alias PotokIde.Accounts.{Account, AccountToken}

  describe "get_account_by_email/1" do
    test "does not return the account if the email does not exist" do
      refute Accounts.get_account_by_email("unknown@example.com")
    end

    test "returns the account if the email exists" do
      %{id: id} = account = account_fixture()
      assert %Account{id: ^id} = Accounts.get_account_by_email(account.email)
    end

    test "finds the account whatever the case and spaces of the typed email" do
      %{id: id} = account = account_fixture()

      assert %Account{id: ^id} = Accounts.get_account_by_email(String.upcase(account.email))
      assert %Account{id: ^id} = Accounts.get_account_by_email("  #{account.email} ")

      assert %Account{id: ^id} =
               Accounts.get_account_by_email(" #{String.upcase(account.email)} ")
    end
  end

  describe "get_account_by_email_and_password/2" do
    test "does not return the account if the email does not exist" do
      refute Accounts.get_account_by_email_and_password("unknown@example.com", "hello world!")
    end

    test "does not return the account if the password is not valid" do
      account = account_fixture() |> set_password()
      refute Accounts.get_account_by_email_and_password(account.email, "invalid")
    end

    test "returns the account if the email and password are valid" do
      %{id: id} = account = account_fixture() |> set_password()

      assert %Account{id: ^id} =
               Accounts.get_account_by_email_and_password(account.email, valid_account_password())
    end

    test "finds the account when the email is typed in capitals and with spaces" do
      %{id: id} = account = account_fixture() |> set_password()

      assert %Account{id: ^id} =
               Accounts.get_account_by_email_and_password(
                 " #{String.upcase(account.email)} ",
                 valid_account_password()
               )
    end
  end

  describe "magic link and invitation tokens" do
    test "a sign-in link works for minutes, also on an account that was invited" do
      account = unconfirmed_account_fixture()
      {token, hashed} = generate_account_magic_link_token(account)
      offset_account_token(hashed, -30, :minute)

      refute Accounts.get_account_by_magic_link_token(token)
    end

    test "an invitation stops working once the account is confirmed" do
      account = account_fixture()
      {token, _hashed} = generate_account_magic_link_token(account, "invite")

      refute Accounts.get_account_by_magic_link_token(token)
    end
  end

  describe "upsert_push_subscription/2" do
    test "moves a device under the account that signed in, and says so without naming it" do
      account = account_fixture()
      {:ok, other} = Accounts.register_account(%{email: unique_account_email()})

      attrs = %{
        subscription_type: :web_push,
        device_platform: :web,
        endpoint:
          "https://updates.push.services.mozilla.com/wpush/v2/#{System.unique_integer([:positive])}",
        auth: Base.url_encode64(:crypto.strong_rand_bytes(16), padding: false),
        p256dh:
          Base.url_encode64(elem(:crypto.generate_key(:ecdh, :prime256v1), 0), padding: false)
      }

      {:ok, _subscription} = Accounts.upsert_push_subscription(other, attrs)

      previous_level = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: previous_level) end)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert {:ok, _subscription} = Accounts.upsert_push_subscription(account, attrs)
        end)

      assert log =~ "push subscription moved to another account"
      assert log =~ "web_push/web"
      refute log =~ attrs.endpoint

      assert [%{account_id: account_id}] = PotokIde.Accounts.list_push_subscriptions(account)
      assert account_id == account.id
      assert PotokIde.Accounts.list_push_subscriptions(other) == []
    end
  end

  describe "get_account!/1" do
    test "raises if id is invalid" do
      assert_raise Ecto.NoResultsError, fn ->
        Accounts.get_account!(-1)
      end
    end

    test "returns the account with the given id" do
      %{id: id} = account = account_fixture()
      assert %Account{id: ^id} = Accounts.get_account!(account.id)
    end
  end

  describe "register_account/1" do
    test "requires email to be set" do
      {:error, changeset} = Accounts.register_account(%{})

      assert %{email: ["can't be blank"]} = errors_on(changeset)
    end

    test "validates email when given" do
      {:error, changeset} = Accounts.register_account(%{email: "not valid"})

      assert %{email: ["must have the @ sign and no spaces"]} = errors_on(changeset)
    end

    test "validates maximum values for email for security" do
      too_long = String.duplicate("db", 100)
      {:error, changeset} = Accounts.register_account(%{email: too_long})
      assert "should be at most 160 character(s)" in errors_on(changeset).email
    end

    test "validates email uniqueness" do
      %{email: email} = account_fixture()
      {:error, changeset} = Accounts.register_account(%{email: email})
      assert "has already been taken" in errors_on(changeset).email

      # Now try with the uppercased email too, to check that email case is ignored.
      {:error, changeset} = Accounts.register_account(%{email: String.upcase(email)})
      assert "has already been taken" in errors_on(changeset).email
    end

    test "registers accounts without password" do
      email = unique_account_email()
      {:ok, account} = Accounts.register_account(valid_account_attributes(email: email))
      assert account.email == email
      assert is_nil(account.hashed_password)
      assert is_nil(account.confirmed_at)
      assert is_nil(account.password)
      assert is_nil(account.invited_by_id)
    end

    test "stores inviter profile when provided" do
      inviter_account = account_fixture()

      {:ok, inviter_profile} =
        Social.create_profile_for_account(inviter_account, %{
          username: "acct-reg-inv",
          description_format: :markdown,
          sharing: :unique
        })

      email = unique_account_email()

      {:ok, account} =
        Accounts.register_account(valid_account_attributes(email: email), inviter_profile)

      assert account.email == email
      assert account.invited_by_id == inviter_profile.id
    end

    test "does not accept invited_by_id from attrs" do
      inviter_account = account_fixture()

      {:ok, inviter_profile} =
        Social.create_profile_for_account(inviter_account, %{
          username: "acct-reg-spf",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, account} =
        Accounts.register_account(
          valid_account_attributes(%{
            invited_by_id: inviter_profile.id
          })
        )

      assert is_nil(account.invited_by_id)
    end
  end

  describe "sudo_mode?/2" do
    test "validates the authenticated_at time" do
      now = DateTime.utc_now()

      assert Accounts.sudo_mode?(%Account{authenticated_at: DateTime.utc_now()})
      assert Accounts.sudo_mode?(%Account{authenticated_at: DateTime.add(now, -19, :minute)})
      refute Accounts.sudo_mode?(%Account{authenticated_at: DateTime.add(now, -21, :minute)})

      # minute override
      refute Accounts.sudo_mode?(
               %Account{authenticated_at: DateTime.add(now, -11, :minute)},
               -10
             )

      # not authenticated
      refute Accounts.sudo_mode?(%Account{})
    end
  end

  describe "default profile helpers" do
    test "sets the default profile when linked to the account" do
      account = account_fixture()

      {:ok, first_profile} =
        Social.create_profile_for_account(account, %{
          username: "default-first",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, second_profile} =
        Social.create_profile_for_account(account, %{
          username: "default-sec",
          description_format: :markdown,
          sharing: :unique
        })

      assert {:ok, updated_account} = Accounts.set_default_profile(account, second_profile)
      assert updated_account.default_profile_id == second_profile.id
      refute updated_account.default_profile_id == first_profile.id
    end

    test "rejects setting a default profile that is not linked to the account" do
      account = account_fixture()
      other_account = account_fixture()

      {:ok, other_profile} =
        Social.create_profile_for_account(other_account, %{
          username: "unlinked-def",
          description_format: :markdown,
          sharing: :unique
        })

      assert {:error, :profile_not_linked_to_account} =
               Accounts.set_default_profile(account, other_profile)
    end

    test "clears the default profile" do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "clear-def",
          description_format: :markdown,
          sharing: :unique
        })

      assert {:ok, account} = Accounts.set_default_profile(account, profile)
      assert {:ok, updated_account} = Accounts.clear_default_profile(account)
      assert is_nil(updated_account.default_profile_id)
    end
  end

  describe "change_account_email/3" do
    test "returns a account changeset" do
      assert %Ecto.Changeset{} = changeset = Accounts.change_account_email(%Account{})
      assert changeset.required == [:email]
    end
  end

  describe "deliver_account_update_email_instructions/3" do
    setup do
      %{account: account_fixture()}
    end

    test "sends token through notification", %{account: account} do
      token =
        extract_account_token(fn url ->
          Accounts.deliver_account_update_email_instructions(account, "current@example.com", url)
        end)

      {:ok, token} = Base.url_decode64(token, padding: false)
      assert account_token = Repo.get_by(AccountToken, token: :crypto.hash(:sha256, token))
      assert account_token.account_id == account.id
      assert account_token.sent_to == account.email
      assert account_token.context == "change:current@example.com"
    end

    test "names both addresses and how long the link works", %{account: account} do
      {:ok, email} =
        Accounts.deliver_account_update_email_instructions(
          account,
          "current@example.com",
          &"https://example.com/accounts/settings/confirm-email/#{&1}"
        )

      assert email.subject == "Confirm your new email address for Potok"

      for body <- [email.html_body, email.text_body] do
        assert body =~ "current@example.com"
        assert body =~ account.email
        assert body =~ "https://example.com/accounts/settings/confirm-email/"
        assert body =~ "7 days"
      end
    end
  end

  describe "update_account_email/2" do
    setup do
      account = unconfirmed_account_fixture()
      email = unique_account_email()

      token =
        extract_account_token(fn url ->
          Accounts.deliver_account_update_email_instructions(
            %{account | email: email},
            account.email,
            url
          )
        end)

      %{account: account, token: token, email: email}
    end

    test "updates the email with a valid token", %{account: account, token: token, email: email} do
      assert {:ok, %{email: ^email}} = Accounts.update_account_email(account, token)
      changed_account = Repo.get!(Account, account.id)
      assert changed_account.email != account.email
      assert changed_account.email == email
      refute Repo.get_by(AccountToken, account_id: account.id)
    end

    test "does not update email with invalid token", %{account: account} do
      assert Accounts.update_account_email(account, "oops") ==
               {:error, :transaction_aborted}

      assert Repo.get!(Account, account.id).email == account.email
      assert Repo.get_by(AccountToken, account_id: account.id)
    end

    test "does not update email if account email changed", %{account: account, token: token} do
      assert Accounts.update_account_email(%{account | email: "current@example.com"}, token) ==
               {:error, :transaction_aborted}

      assert Repo.get!(Account, account.id).email == account.email
      assert Repo.get_by(AccountToken, account_id: account.id)
    end

    test "does not update email if token expired", %{account: account, token: token} do
      {1, nil} = Repo.update_all(AccountToken, set: [inserted_at: ~N[2020-01-01 00:00:00]])

      assert Accounts.update_account_email(account, token) ==
               {:error, :transaction_aborted}

      assert Repo.get!(Account, account.id).email == account.email
      assert Repo.get_by(AccountToken, account_id: account.id)
    end
  end

  describe "change_account_password/3" do
    test "returns a account changeset" do
      assert %Ecto.Changeset{} = changeset = Accounts.change_account_password(%Account{})
      assert changeset.required == [:password]
    end

    test "allows fields to be set" do
      changeset =
        Accounts.change_account_password(
          %Account{},
          %{
            "password" => "new valid password"
          },
          hash_password: false
        )

      assert changeset.valid?
      assert get_change(changeset, :password) == "new valid password"
      assert is_nil(get_change(changeset, :hashed_password))
    end
  end

  describe "update_account_password/2" do
    setup do
      %{account: account_fixture()}
    end

    test "validates password", %{account: account} do
      {:error, changeset} =
        Accounts.update_account_password(account, %{
          password: "not valid",
          password_confirmation: "another"
        })

      assert %{
               password: ["should be at least 12 character(s)"],
               password_confirmation: ["does not match password"]
             } = errors_on(changeset)
    end

    test "validates maximum values for password for security", %{account: account} do
      too_long = String.duplicate("db", 100)

      {:error, changeset} =
        Accounts.update_account_password(account, %{password: too_long})

      assert "should be at most 72 character(s)" in errors_on(changeset).password
    end

    test "updates the password", %{account: account} do
      {:ok, {account, expired_tokens}} =
        Accounts.update_account_password(account, %{
          password: "new valid password"
        })

      assert expired_tokens == []
      assert is_nil(account.password)
      assert Accounts.get_account_by_email_and_password(account.email, "new valid password")
    end

    test "deletes all tokens for the given account", %{account: account} do
      _ = Accounts.generate_account_session_token(account)

      {:ok, {_, _}} =
        Accounts.update_account_password(account, %{
          password: "new valid password"
        })

      refute Repo.get_by(AccountToken, account_id: account.id)
    end
  end

  describe "generate_account_session_token/1" do
    setup do
      %{account: account_fixture()}
    end

    test "generates a token", %{account: account} do
      token = Accounts.generate_account_session_token(account)
      assert account_token = Repo.get_by(AccountToken, token: token)
      assert account_token.context == "session"
      assert account_token.authenticated_at != nil

      # Creating the same token for another account should fail
      assert_raise Ecto.ConstraintError, fn ->
        Repo.insert!(%AccountToken{
          token: account_token.token,
          account_id: account_fixture().id,
          context: "session"
        })
      end
    end

    test "duplicates the authenticated_at of given account in new token", %{account: account} do
      account = %{account | authenticated_at: DateTime.add(DateTime.utc_now(:second), -3600)}
      token = Accounts.generate_account_session_token(account)
      assert account_token = Repo.get_by(AccountToken, token: token)
      assert account_token.authenticated_at == account.authenticated_at
      assert DateTime.compare(account_token.inserted_at, account.authenticated_at) == :gt
    end
  end

  describe "get_account_by_session_token/1" do
    setup do
      account = account_fixture()
      token = Accounts.generate_account_session_token(account)
      %{account: account, token: token}
    end

    test "returns account by token", %{account: account, token: token} do
      assert {session_account, token_inserted_at} = Accounts.get_account_by_session_token(token)
      assert session_account.id == account.id
      assert session_account.authenticated_at != nil
      assert token_inserted_at != nil
    end

    test "does not return account for invalid token" do
      refute Accounts.get_account_by_session_token("oops")
    end

    test "does not return account for expired token", %{token: token} do
      dt = ~N[2020-01-01 00:00:00]
      {1, nil} = Repo.update_all(AccountToken, set: [inserted_at: dt, authenticated_at: dt])
      refute Accounts.get_account_by_session_token(token)
    end
  end

  describe "get_account_by_magic_link_token/1" do
    setup do
      account = account_fixture()
      {encoded_token, _hashed_token} = generate_account_magic_link_token(account)
      %{account: account, token: encoded_token}
    end

    test "returns account by token", %{account: account, token: token} do
      assert session_account = Accounts.get_account_by_magic_link_token(token)
      assert session_account.id == account.id
    end

    test "does not return account for invalid token" do
      refute Accounts.get_account_by_magic_link_token("oops")
    end

    test "does not return account for expired token", %{token: token} do
      {1, nil} = Repo.update_all(AccountToken, set: [inserted_at: ~N[2020-01-01 00:00:00]])
      refute Accounts.get_account_by_magic_link_token(token)
    end

    test "expires a confirmed account's token after 15 minutes", %{token: token} do
      minutes_ago = &DateTime.add(DateTime.utc_now(:second), -&1, :minute)

      {1, nil} = Repo.update_all(AccountToken, set: [inserted_at: minutes_ago.(10)])
      assert Accounts.get_account_by_magic_link_token(token)

      {1, nil} = Repo.update_all(AccountToken, set: [inserted_at: minutes_ago.(16)])
      refute Accounts.get_account_by_magic_link_token(token)
    end

    test "keeps an invitation's token for 7 days, while the account is unconfirmed" do
      account = unconfirmed_account_fixture()
      {token, hashed_token} = generate_account_magic_link_token(account, "invite")

      offset_account_token(hashed_token, -6, :day)
      assert Accounts.get_account_by_magic_link_token(token).id == account.id

      offset_account_token(hashed_token, -8, :day)
      refute Accounts.get_account_by_magic_link_token(token)
    end
  end

  describe "login_account_by_magic_link/1" do
    test "confirms account and expires tokens" do
      account = unconfirmed_account_fixture()
      refute account.confirmed_at
      {encoded_token, hashed_token} = generate_account_magic_link_token(account)

      assert {:ok, {account, [%{token: ^hashed_token}]}} =
               Accounts.login_account_by_magic_link(encoded_token)

      assert account.confirmed_at
    end

    test "returns account and (deleted) token for confirmed account" do
      account = account_fixture()
      assert account.confirmed_at
      {encoded_token, _hashed_token} = generate_account_magic_link_token(account)
      assert {:ok, {^account, []}} = Accounts.login_account_by_magic_link(encoded_token)
      # one time use only
      assert {:error, :not_found} = Accounts.login_account_by_magic_link(encoded_token)
    end

    test "raises when unconfirmed account has password set" do
      account = unconfirmed_account_fixture()

      account
      |> Ecto.Changeset.change(hashed_password: "hashed")
      |> Repo.update!()

      {encoded_token, _hashed_token} = generate_account_magic_link_token(account)

      assert_raise RuntimeError, ~r/magic link log in is not allowed/, fn ->
        Accounts.login_account_by_magic_link(encoded_token)
      end
    end
  end

  describe "delete_account_session_token/1" do
    test "deletes the token" do
      account = account_fixture()
      token = Accounts.generate_account_session_token(account)
      assert Accounts.delete_account_session_token(token) == :ok
      refute Accounts.get_account_by_session_token(token)
    end
  end

  describe "deliver_login_instructions/2" do
    setup do
      %{account: unconfirmed_account_fixture()}
    end

    test "sends token through notification", %{account: account} do
      token =
        extract_account_token(fn url ->
          Accounts.deliver_login_instructions(account, url)
        end)

      {:ok, token} = Base.url_decode64(token, padding: false)
      assert account_token = Repo.get_by(AccountToken, token: :crypto.hash(:sha256, token))
      assert account_token.account_id == account.id
      assert account_token.sent_to == account.email
      assert account_token.context == "login"
    end

    test "uses the configured sender", %{account: account} do
      {:ok, email} =
        Accounts.deliver_login_instructions(account, fn token ->
          "https://example.com/accounts/log-in/#{token}"
        end)

      assert email.from == {"Potok", "no-reply@example.com"}
      assert email.text_body =~ "https://example.com/accounts/log-in/"
      assert email.text_body =~ "?app=1"
      refute email.text_body =~ "potok://login/"
    end

    test "accepts URI structs returned by the magic link builder", %{account: account} do
      {:ok, email} =
        Accounts.deliver_login_instructions(account, fn token ->
          URI.parse("https://example.com/accounts/log-in/#{token}")
        end)

      assert email.text_body =~ "https://example.com/accounts/log-in/"
      assert email.text_body =~ "?app=1"
    end

    test "marks an email in Cyrillic with its language tag" do
      email =
        Gettext.with_locale(PotokIdeWeb.Gettext, "sr_Cyrl", fn ->
          PotokIdeWeb.AccountEmails.sign_in(%{to: "ana@example.com", url: "https://example.com"})
        end)

      assert email.subject == "Твој линк за пријаву на Поток"
      assert email.html =~ ~s(<html lang="sr-Cyrl")
    end

    test "invites an unconfirmed account in an HTML and a text body", %{account: account} do
      {:ok, email} =
        Accounts.deliver_login_instructions(account, &"https://example.com/accounts/log-in/#{&1}")

      assert email.subject == "Your invitation to Potok"
      assert email.html_body =~ ~s(href="https://example.com/accounts/log-in/)
      assert email.html_body =~ "/images/email/mark.png"
      assert email.html_body =~ ~s(/accounts/log-in")
      refute email.html_body =~ "/accounts/log-in/magic-link"
      assert email.text_body =~ "7 days"
      assert email.text_body =~ account.email
    end

    test "names the inviting profile and the group", %{account: account} do
      inviter = profile_fixture("acct-mail-inv")

      {:ok, email} =
        Accounts.deliver_login_instructions(account, &"https://example.com/#{&1}",
          invited_by: inviter,
          group: %Social.Group{name: "Zbor Stari grad"}
        )

      assert email.subject == "@acct-mail-inv invites you to “Zbor Stari grad” on Potok"
      assert email.text_body =~ "The invitation to “Zbor Stari grad” is waiting"
    end

    test "names the profile that registered the account" do
      inviter = profile_fixture("acct-mail-reg")
      {:ok, account} = Accounts.register_account(valid_account_attributes(), inviter)

      {:ok, email} = Accounts.deliver_login_instructions(account, &"https://example.com/#{&1}")

      assert email.subject == "@acct-mail-reg invites you to Potok"
    end

    test "sends a confirmed account its sign-in link" do
      account = account_fixture()

      {:ok, email} = Accounts.deliver_login_instructions(account, &"https://example.com/#{&1}")

      assert email.subject == "Your Potok sign-in link"
      assert email.html_body =~ ~s(href="https://example.com/)
      assert email.text_body =~ "15 minutes"
    end
  end

  defp profile_fixture(username) do
    {:ok, profile} =
      Social.create_profile_for_account(account_fixture(), %{
        username: username,
        description_format: :markdown,
        sharing: :unique
      })

    profile
  end

  describe "inspect/2 for the Account module" do
    test "does not include password" do
      refute inspect(%Account{password: "123456"}) =~ "password: \"123456\""
    end
  end
end
