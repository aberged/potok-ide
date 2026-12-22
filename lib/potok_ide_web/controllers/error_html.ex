defmodule PotokIdeWeb.ErrorHTML do
  @moduledoc """
  The pages for errors on HTML requests: a path that matches no route, a group
  that is gone (`Ecto.NoResultsError` answers 404, through `phoenix_ecto`), or a
  page that broke while it was drawn.

  The endpoint renders them outside any route, so no plug of the `:browser`
  pipeline ran: unless the request had already reached a controller or a
  LiveView, there is no locale, flash or scope in the assigns.
  `error_assigns/1` fills in what the page and its layout need, and reads
  nothing from the database, so a 500 is drawn even while the database is down.

  See `config/config.exs` for the formats and the root layout.
  """
  use PotokIdeWeb, :html

  alias PotokIdeWeb.Locale

  def render("404.html", assigns), do: error_page(assigns, :not_found)
  def render("500.html", assigns), do: error_page(assigns, :broken)

  # Any other status keeps the words Phoenix gives it ("Bad Request",
  # "Unauthorized" ...): a page with a sentence of its own would say little more.
  def render(template, _assigns) do
    Phoenix.Controller.status_message_from_template(template)
  end

  defp error_page(assigns, kind) do
    assigns
    |> error_assigns()
    |> Map.put(:kind, kind)
    |> Map.put(:status, status_of(kind))
    |> page()
  end

  defp status_of(:not_found), do: 404
  defp status_of(:broken), do: 500

  defp error_assigns(assigns) do
    conn = assigns[:conn]
    locale = assigns[:current_locale] || Locale.from_conn(conn)
    scope = assigns[:current_scope]

    # The words of the page come from Gettext, whose locale lives in the
    # process: `PotokIdeWeb.Locale.put_locale/2` never ran for a path with no
    # route.
    Gettext.put_locale(PotokIdeWeb.Gettext, locale)

    assigns
    |> Map.put(:current_locale, locale)
    |> Map.put(:available_locales, Locale.supported_locales())
    |> Map.put(:flash, assigns[:flash] || %{})
    |> Map.put(:current_scope, scope)
    |> Map.put(:home_path, home_path(scope))
  end

  defp home_path(%{account: %{}}), do: ~p"/groups"
  defp home_path(_scope), do: ~p"/"

  attr :kind, :atom, required: true, values: [:not_found, :broken]
  attr :status, :integer, required: true
  attr :home_path, :string, required: true
  attr :flash, :map, required: true
  attr :current_scope, :map, default: nil
  attr :current_locale, :string, required: true
  attr :available_locales, :list, required: true

  defp page(assigns) do
    ~H"""
    <Layouts.guest
      flash={@flash}
      current_locale={@current_locale}
      available_locales={@available_locales}
      current_scope={@current_scope}
      about_link
      centered
    >
      <section
        id="error-page"
        class="lp-panel lp-rise w-full max-w-md px-6 py-9 text-center sm:px-10 sm:py-11"
      >
        <Layouts.mark id="error-mark" class="mx-auto size-12" />
        <p
          id="error-code"
          class="lp-serif lp-accent mt-5 text-5xl leading-none font-semibold tracking-tight"
        >
          {@status}
        </p>
        <h1 id="error-title" class="lp-serif mt-3 text-3xl tracking-tight text-balance sm:text-4xl">
          {title(@kind)}
        </h1>
        <p id="error-body" class="mt-3 leading-7 text-pretty text-base-content/70">
          {body(@kind)}
        </p>
        <div class="mt-8 flex flex-col gap-3 sm:flex-row sm:justify-center">
          <.button id="error-home-link" variant="landing" href={@home_path}>
            {home_label(@current_scope)}
          </.button>
          <.button
            :if={@kind == :not_found}
            id="error-help-link"
            variant="landing_quiet"
            href={~p"/pomoc"}
          >
            {gettext("Help")}
          </.button>
        </div>
      </section>
    </Layouts.guest>
    """
  end

  defp title(:not_found), do: gettext("This page does not exist.")
  defp title(:broken), do: gettext("Something went wrong.")

  defp body(:not_found),
    do: gettext("The link may be old, or the group may be deleted or closed to you.")

  defp body(:broken), do: gettext("Something broke on our side. Try again in a moment.")

  defp home_label(%{account: %{}}), do: gettext("Groups")
  defp home_label(_scope), do: gettext("Home")
end
