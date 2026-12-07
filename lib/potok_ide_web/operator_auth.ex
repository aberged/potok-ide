defmodule PotokIdeWeb.OperatorAuth do
  @moduledoc """
  Keeps the system administrators' pages (`/nadzor`, `PotokIde.Operators`) to
  them: the plug for the HTTP request and `on_mount` for the LiveView socket.
  Anyone else gets 404, as for a page that does not exist, after the router
  has sent a guest to log in.
  """

  alias PotokIde.Operators

  @doc "The plug: 404 unless the request's account is a system administrator."
  def require_operator(conn, _opts) do
    if Operators.operator?(conn.assigns[:current_scope]),
      do: conn,
      else: raise(PotokIdeWeb.NotOperatorError)
  end

  @doc """
  `on_mount :require_operator`: the same for the socket, after
  `PotokIdeWeb.AccountAuth` assigned the scope. A connected socket of an
  account that stopped being one crashes, and the page that loads again gets
  404.
  """
  def on_mount(:require_operator, _params, _session, socket) do
    if Operators.operator?(socket.assigns[:current_scope]),
      do: {:cont, socket},
      else: raise(PotokIdeWeb.NotOperatorError)
  end
end
