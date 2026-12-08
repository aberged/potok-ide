defmodule PotokIdeWeb.MeasureController do
  @moduledoc """
  `/mere`: the public log of the system administrators' measures
  (`PotokIde.Operators.Measures.public_log/1`), for every logged-in account;
  the router sends guests to log in. It shows when, what, under which rule
  and who took each measure, and never the note, the message or a suspended
  person.
  """

  use PotokIdeWeb, :controller

  alias PotokIde.Operators.Measures

  def index(conn, params) do
    page =
      case Integer.parse(params["strana"] || "1") do
        {page, ""} when page in 1..10_000 -> page
        _other -> 1
      end

    {rows, more?} = Measures.public_log(page)

    conn
    |> assign(:page_title, gettext("Measures of the system administrators"))
    |> assign(:page_description, PotokIdeWeb.MeasureHTML.lead())
    |> render(:index, rows: rows, page: page, more?: more?)
  end
end
