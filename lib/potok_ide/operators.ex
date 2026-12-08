defmodule PotokIde.Operators do
  @moduledoc """
  The people who run Potok itself, its system administrators, named by the
  emails of their accounts in `OPERATOR_EMAILS` (comma separated). Nothing in
  the app makes one: whoever holds the servers names them there.

  They supervise Potok at `/nadzor` (`PotokIdeWeb.OperatorLive.Index`) and
  copy Fly's invoices onto `/troskovi` (`PotokIde.HostingCosts`). In groups
  they are like anyone: they open no private group.
  """

  import Ecto.Query

  alias PotokIde.Accounts.{Account, Scope}

  # Only once the email is confirmed: whoever holds the address is the operator.
  def operator?(%Scope{account: %{email: email, confirmed_at: %DateTime{}}})
      when is_binary(email) do
    email = String.downcase(email)
    Enum.any?(emails(), &(&1 == email))
  end

  def operator?(_scope), do: false

  @doc "Whether `account` is one of them: the same rule as `operator?/1`."
  def account?(%Account{} = account), do: operator?(%Scope{account: account})
  def account?(_account), do: false

  @doc """
  The ids of the system administrators' accounts, as a query: for what they
  are told by push.
  """
  def account_ids_query do
    from(a in Account,
      where: fragment("lower(?)", a.email) in ^emails() and not is_nil(a.confirmed_at),
      select: a.id
    )
  end

  defp emails do
    :potok_ide
    |> Application.get_env(:operator_emails, [])
    |> Enum.map(&String.downcase/1)
  end
end
