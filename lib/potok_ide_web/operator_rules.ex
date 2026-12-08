defmodule PotokIdeWeb.OperatorRules do
  @moduledoc """
  The words of the system administrators' measures
  (`PotokIde.Operators.Measures`), shared by `/nadzor`, the public log
  `/mere`, the emails and the log-in page: the rules of the Terms (§5) a
  measure names, the measures themselves, and how long a suspension holds.
  """
  use Gettext, backend: PotokIdeWeb.Gettext

  alias PotokIde.Accounts.Account
  alias PotokIde.Operators.Measure

  @doc "The rule as the Terms name it."
  def rule("minors"), do: gettext("Sexual content involving minors")
  def rule("intimate"), do: gettext("Intimate images without consent")
  def rule("harassment"), do: gettext("Threats and harassment")
  def rule("hate"), do: gettext("Hate speech")
  def rule("violence"), do: gettext("Violence and self-harm")
  def rule("personal_data"), do: gettext("Someone else's personal data")
  def rule("spam_fraud"), do: gettext("Spam and fraud")
  def rule("rights"), do: gettext("Copyright and other rights")
  def rule("illegal"), do: gettext("Other illegal content")
  def rule("disruption"), do: gettext("Disrupting Potok")
  def rule(_other), do: nil

  @doc "The rules for a select: `[{label, key}]`, in the order of the Terms."
  def rule_options, do: Enum.map(Measure.rules(), &{rule(&1), &1})

  @doc "The measure, as a short label."
  def kind("remove_value"), do: gettext("Message removed")
  def kind("remove_group"), do: gettext("Group removed")
  def kind("suspend"), do: gettext("Account suspended")
  def kind("lift"), do: gettext("Suspension lifted")

  @doc "How long a suspension holds, for a select: `[{label, days}]`."
  def suspension_options do
    [
      {gettext("1 day"), "1"},
      {gettext("7 days"), "7"},
      {gettext("30 days"), "30"},
      {gettext("For good"), "permanent"}
    ]
  end

  @doc "Until when, in UTC, or nil for good."
  def until(nil), do: nil
  def until(%DateTime{} = at), do: Calendar.strftime(at, "%Y-%m-%d %H:%M") <> " UTC"

  @doc "What the log-in page tells a suspended account."
  def suspended_message(%Account{suspended_until: nil}) do
    gettext(
      "A system administrator has suspended your account. To object, reply to the email we sent you about it."
    )
  end

  def suspended_message(%Account{suspended_until: until}) do
    gettext(
      "A system administrator has suspended your account until %{until}. To object, reply to the email we sent you about it.",
      until: until(until)
    )
  end
end
