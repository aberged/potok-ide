defmodule PotokIdeWeb.AccountSessionController do
  use PotokIdeWeb, :controller

  alias PotokIde.Accounts
  alias PotokIde.RateLimit
  alias PotokIdeWeb.AccountAuth
  alias PotokIdeWeb.OperatorRules
  alias PotokIdeWeb.RateLimited

  def create(conn, %{"_action" => "confirmed"} = params) do
    create(conn, params, gettext("Account confirmed successfully."))
  end

  # The link of an invitation, once its page has made the first profile and
  # taken it into the invited group (`AccountLive.Confirmation`). A group id
  # someone changed only leads to a group that sends them back.
  def create(conn, %{"_action" => "welcome"} = params) do
    create(conn, params, gettext("Your profile is ready."), return_to: welcome_path(params))
  end

  def create(conn, params) do
    create(conn, params, gettext("Welcome back!"))
  end

  defp create(conn, params, info, opts \\ [])

  # magic link login
  defp create(conn, %{"account" => %{"token" => token} = account_params}, info, opts) do
    case Accounts.login_account_by_magic_link(token) do
      {:ok, {account, tokens_to_disconnect}} ->
        AccountAuth.disconnect_sessions(tokens_to_disconnect)

        conn
        |> put_flash(:info, info)
        |> AccountAuth.log_in_account(account, account_params, opts)

      {:error, {:suspended, account}} ->
        conn
        |> put_flash(:error, OperatorRules.suspended_message(account))
        |> redirect(to: ~p"/accounts/log-in")

      _ ->
        conn
        |> put_flash(:error, gettext("The link is invalid or it has expired."))
        |> redirect(to: ~p"/accounts/log-in")
    end
  end

  # email + password login: counted per IP and, when it fails, per address,
  # both before the password is hashed.
  defp create(conn, %{"account" => account_params}, info, _opts) do
    %{"email" => email, "password" => _password} = account_params
    address = RateLimit.email_key(email)

    with :ok <- RateLimit.hit(:password_ip, RateLimit.ip_key(conn.remote_ip)),
         :ok <- RateLimit.check(:password_email, address) do
      password_log_in(conn, account_params, info, fn ->
        RateLimit.hit(:password_email, address)
      end)
    else
      {:error, :rate_limited, retry_after} ->
        conn
        |> put_flash(:error, RateLimited.message(retry_after))
        |> put_flash(:email, String.slice(email, 0, 160))
        |> redirect(to: ~p"/accounts/log-in")
    end
  end

  @doc """
  Sends an email with a sign-in link when the address has an account. It
  answers the same either way, and counts the typed address whether it has an
  account or not, so a refusal does not tell either.
  """
  def magic_link(conn, %{"account" => %{"email" => email}}) when is_binary(email) do
    with :ok <- RateLimit.hit(:magic_link_ip, RateLimit.ip_key(conn.remote_ip)),
         :ok <- RateLimit.hit(:magic_link_email, RateLimit.email_key(email)) do
      # A suspended account gets no link, and the answer is the same.
      with %{} = account <- Accounts.get_account_by_email(email),
           false <- Accounts.suspended?(account) do
        Accounts.deliver_login_instructions(account, &url(~p"/accounts/log-in/#{&1}"))
      end

      # The log-in page reads this key in `mount` and shows the "check your
      # email" state instead of the form. It is not a notice the layout draws,
      # and the address stays out of the URL.
      conn
      |> put_flash(:magic_link_sent, String.slice(email, 0, 160))
      |> redirect(to: ~p"/accounts/log-in/magic-link")
    else
      {:error, :rate_limited, retry_after} ->
        conn
        |> put_flash(:error, RateLimited.message(retry_after))
        |> put_flash(:email, String.slice(email, 0, 160))
        |> redirect(to: ~p"/accounts/log-in/magic-link")
    end
  end

  def magic_link(conn, _params), do: redirect(conn, to: ~p"/accounts/log-in/magic-link")

  def update_password(conn, %{"account" => account_params}) do
    account = conn.assigns.current_scope.account
    true = Accounts.sudo_mode?(account)
    {:ok, {_account, expired_tokens}} = Accounts.update_account_password(account, account_params)

    # disconnect all existing LiveViews with old sessions
    AccountAuth.disconnect_sessions(expired_tokens)

    # Not rate limited: the password has just changed in sudo mode, and a
    # refusal here would leave the account logged out.
    conn
    |> put_session(:account_return_to, ~p"/accounts/settings")
    |> password_log_in(account_params, gettext("Password updated successfully!"), fn -> :ok end)
  end

  # The log-out of a device that gets notifications names it (`push_device`,
  # its FCM token or web push endpoint), so the account stops pushing to it.
  # Only a subscription of the account being logged out goes.
  def delete(conn, params) do
    with %{account: %{} = account} <- conn.assigns[:current_scope],
         identifier when is_binary(identifier) <- params["push_device"] do
      Accounts.delete_push_subscription(account, identifier)
    end

    conn
    |> put_flash(:info, gettext("Logged out successfully."))
    |> AccountAuth.log_out_account()
  end

  defp welcome_path(%{"account" => %{"group_id" => group_id}}) when is_binary(group_id) do
    case Integer.parse(group_id) do
      {id, ""} when id > 0 -> ~p"/groups/#{id}"
      _not_an_id -> ~p"/groups"
    end
  end

  defp welcome_path(_params), do: ~p"/groups"

  defp password_log_in(conn, account_params, info, on_failure) do
    %{"email" => email, "password" => password} = account_params

    account = Accounts.get_account_by_email_and_password(email, password)

    cond do
      # Only whoever knows the password learns of the suspension.
      account && Accounts.suspended?(account) ->
        conn
        |> put_flash(:error, OperatorRules.suspended_message(account))
        |> put_flash(:email, String.slice(email, 0, 160))
        |> redirect(to: ~p"/accounts/log-in")

      account ->
        conn
        |> put_flash(:info, info)
        |> AccountAuth.log_in_account(account, account_params)

      true ->
        on_failure.()

        # In order to prevent user enumeration attacks, don't disclose whether the email is registered.
        conn
        |> put_flash(:error, gettext("Invalid email or password"))
        |> put_flash(:email, String.slice(email, 0, 160))
        |> redirect(to: ~p"/accounts/log-in")
    end
  end
end
