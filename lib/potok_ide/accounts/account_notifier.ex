defmodule PotokIde.Accounts.AccountNotifier do
  import Swoosh.Email
  require Logger

  alias PotokIde.Mailer
  alias PotokIde.Accounts.Account
  alias PotokIde.Operators.Health
  alias PotokIdeWeb.AccountEmails

  # Delivers the email using the application mailer.
  defp deliver(recipient, %{subject: subject, html: html, text: text}) do
    email =
      new()
      |> to(recipient)
      |> from(Mailer.from())
      |> subject(subject)
      |> html_body(html)
      |> text_body(text)

    with {:ok, delivery_config} <- Mailer.delivery_config(),
         {:ok, _metadata} <- Mailer.deliver(email, delivery_config) do
      Health.email_delivered(:sent)
      {:ok, email}
    else
      error ->
        Logger.error("Email delivery failed for #{inspect(subject)}: #{inspect(error)}")
        Mailer.delivery_failed()
        Health.email_delivered(:failed)
        error
    end
  end

  @doc """
  Deliver instructions to confirm a new account email, to that new address.
  """
  def deliver_update_email_instructions(account, current_email, url) do
    deliver(
      account.email,
      AccountEmails.email_change(%{to: account.email, old_email: current_email, url: url})
    )
  end

  @doc """
  Deliver the link that deletes the account, to its address.
  """
  def deliver_deletion_instructions(account, url) do
    deliver(account.email, AccountEmails.account_deletion(%{to: account.email, url: url}))
  end

  @doc """
  Deliver a system administrator's measure to an account it concerns
  (`PotokIde.Operators.Measures`).
  """
  def deliver_measure(%Account{} = account, measure) when is_map(measure) do
    deliver(account.email, AccountEmails.measure(Map.put(measure, :to, account.email)))
  end

  @doc """
  Deliver the last email of a deleted account, to the address it had.
  """
  def deliver_account_deleted(email) when is_binary(email) do
    deliver(email, AccountEmails.account_deleted(%{to: email}))
  end

  @doc """
  Deliver an invitation into `group` to an account in use, from the profile
  whose username is `inviter`.
  """
  def deliver_group_invitation(account, inviter, group) do
    deliver(
      account.email,
      AccountEmails.group_invitation(%{to: account.email, inviter: inviter, group: group})
    )
  end

  @doc """
  Deliver an invitation to Potok to an account in use.
  """
  def deliver_potok_invitation(account, inviter) do
    deliver(
      account.email,
      AccountEmails.potok_invitation(%{to: account.email, inviter: inviter})
    )
  end

  @doc """
  Deliver a magic link: the sign-in link of a confirmed account, or the
  invitation of an unconfirmed one, which an invitation opened.

  ## Options

    * `:inviter` - the username of the profile who invited the account
    * `:group` - the name of the group the account is invited to
  """
  def deliver_login_instructions(account, web_url, app_url \\ nil, opts \\ []) do
    params = %{to: account.email, url: web_url, app_url: app_url}

    email =
      case account do
        %Account{confirmed_at: nil} ->
          AccountEmails.invitation(Map.merge(params, Map.new(opts)))

        _ ->
          AccountEmails.sign_in(params)
      end

    deliver(account.email, email)
  end
end
