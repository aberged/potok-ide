defmodule PotokIdeWeb.OperatorLive.Format do
  @moduledoc """
  How the system administrators' page (`PotokIdeWeb.OperatorLive.Index`)
  writes numbers, sizes, lengths of time and moments.
  """

  use Gettext, backend: PotokIdeWeb.Gettext

  alias PotokIdeWeb.GroupLive.Show.Components

  @doc "A whole number with the page language's thousands separator: `12.345` or `12,345`."
  def num(nil, _locale), do: "—"

  def num(n, locale) when is_integer(n) do
    sign = if n < 0, do: "−", else: ""

    digits =
      n
      |> abs()
      |> Integer.to_string()
      |> String.reverse()
      |> String.graphemes()
      |> Enum.chunk_every(3)
      |> Enum.map_join(if(locale == "en", do: ",", else: "."), &Enum.join/1)
      |> String.reverse()

    sign <> digits
  end

  @doc "A byte count: `840 B`, `2.4 MB`."
  def bytes(nil), do: "—"
  def bytes(n) when is_integer(n), do: Components.format_bytes(n)

  @doc "A length of time in its two largest units: `3 d 4 h`, `5 h 10 min`, `42 s`."
  def duration(nil), do: "—"

  def duration(seconds) when is_integer(seconds) and seconds >= 0 do
    days = div(seconds, 86_400)
    hours = div(rem(seconds, 86_400), 3600)
    minutes = div(rem(seconds, 3600), 60)

    cond do
      days > 0 -> "#{days} d #{hours} h"
      hours > 0 -> "#{hours} h #{minutes} min"
      minutes > 0 -> "#{minutes} min"
      true -> "#{seconds} s"
    end
  end

  @doc "How long ago `at` was, from `now`: `just now`, `5 min ago`."
  def ago(nil, _now), do: "—"

  def ago(%DateTime{} = at, %DateTime{} = now) do
    case DateTime.diff(now, at, :second) do
      seconds when seconds < 60 -> gettext("just now")
      seconds -> gettext("%{time} ago", time: duration(seconds))
    end
  end

  @doc "A moment in the viewer's time zone: `14:05:10`, or `8. 12. 14:05` on another day."
  def moment(nil, _zone), do: "—"

  def moment(%DateTime{} = at, zone) do
    local = DateTime.shift_zone!(at, zone)
    today = DateTime.now!(zone) |> DateTime.to_date()

    if DateTime.to_date(local) == today,
      do: Calendar.strftime(local, "%H:%M:%S"),
      else: Calendar.strftime(local, "%-d. %-m. %H:%M")
  end
end
