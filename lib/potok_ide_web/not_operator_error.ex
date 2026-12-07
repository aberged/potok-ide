defmodule PotokIdeWeb.NotOperatorError do
  @moduledoc """
  Raised when someone who is no system administrator (`PotokIde.Operators`)
  opens one of their pages: the answer is 404, as for a page that does not
  exist (`PotokIdeWeb.OperatorAuth`).
  """

  defexception message: "not found", plug_status: 404
end
