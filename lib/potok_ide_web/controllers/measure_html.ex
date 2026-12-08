defmodule PotokIdeWeb.MeasureHTML do
  @moduledoc """
  The page `/mere` (`PotokIdeWeb.MeasureController`), in the look of
  `/stack` and `/troskovi`.
  """

  use PotokIdeWeb, :html

  alias PotokIde.Events.Format
  alias PotokIde.Social.Profile
  alias PotokIdeWeb.OperatorRules

  embed_templates "measure_html/*"

  def lead do
    gettext(
      "Potok's system administrators remove content and suspend accounts that break the Terms of use. Every measure they take is listed here: when, what, under which rule and who took it. The note, the message and the suspended person are not shown here: the person it concerns gets them by email."
    )
  end

  @doc "What the measure concerned, as far as anyone may know it."
  def target(%{kind: kind, group_name: nil}) when kind in ["remove_value", "remove_group"],
    do: gettext("in a private group")

  def target(%{kind: "remove_value", group_name: name}),
    do: gettext("in the group “%{name}”", name: name)

  def target(%{kind: "remove_group", group_name: name}),
    do: gettext("the group “%{name}”", name: name)

  def target(%{kind: "suspend", suspended_until: nil}), do: gettext("for good")

  def target(%{kind: "suspend", suspended_until: until}),
    do: gettext("until %{until}", until: OperatorRules.until(until))

  def target(_row), do: nil

  def date_text(%DateTime{} = at, "en"),
    do: "#{at.day} #{Format.month_name(at.month)} #{at.year}, " <> time_text(at)

  def date_text(%DateTime{} = at, _serbian),
    do: "#{at.day}. #{Format.month_name(at.month)} #{at.year}, " <> time_text(at)

  defp time_text(at), do: Calendar.strftime(at, "%H:%M") <> " UTC"

  def actor_name(%Profile{} = profile), do: Profile.display_name(profile)
  def actor_name(nil), do: gettext("a deleted profile")
end
