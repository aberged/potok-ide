defmodule PotokIde.Operators do
  @moduledoc """
  The people who run Potok itself, its system administrators, named by the
  emails of their accounts in `OPERATOR_EMAILS` (comma separated). Nothing in
  the app makes one: whoever holds the servers names them there.

  They supervise Potok at `/nadzor` (`PotokIdeWeb.OperatorLive.Index`) and
  copy Fly's invoices onto `/troskovi` (`PotokIde.HostingCosts`). In groups
  they are like anyone: they open no private group.
  """

  alias PotokIde.Accounts.Scope

  # Only once the email is confirmed: whoever holds the address is the operator.
  def operator?(%Scope{account: %{email: email, confirmed_at: %DateTime{}}})
      when is_binary(email) do
    email = String.downcase(email)
    Enum.any?(emails(), &(&1 == email))
  end

  def operator?(_scope), do: false

  defp emails do
    :potok_ide
    |> Application.get_env(:operator_emails, [])
    |> Enum.map(&String.downcase/1)
  end
end
