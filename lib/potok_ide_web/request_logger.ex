defmodule PotokIdeWeb.RequestLogger do
  @moduledoc """
  `Phoenix.LiveDashboard.RequestLogger`, which an operator turns on to watch
  requests in `/nadzor/dashboard`, except for the addresses that carry a token:
  a sign-in link (`/accounts/log-in/<token>`) or an account-deletion link
  (`/brisanje-naloga/<token>`) would otherwise stay in that log, and in the
  cookie that turns it on. Those requests are not logged at all; the pages that
  name no token (`/accounts/log-in/password`, `/brisanje-naloga/gotovo`) are
  logged as any other.
  """

  @behaviour Plug

  @impl true
  def init(opts), do: Phoenix.LiveDashboard.RequestLogger.init(opts)

  @impl true
  def call(conn, opts) do
    if token_in_path?(conn.request_path),
      do: conn,
      else: Phoenix.LiveDashboard.RequestLogger.call(conn, opts)
  end

  defp token_in_path?("/accounts/log-in/" <> rest),
    do: rest != "" and not String.contains?(rest, "/")

  defp token_in_path?("/brisanje-naloga/" <> rest), do: rest != "" and rest != "gotovo"
  defp token_in_path?(_path), do: false
end
