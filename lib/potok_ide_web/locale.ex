defmodule PotokIdeWeb.Locale do
  @moduledoc "Locale resolution and LiveView locale mounting helpers."

  import Plug.Conn, except: [assign: 3]
  import Phoenix.Component, only: [assign: 3]

  @default_locale "sr"
  @supported_locales ~w(en sr sr_Cyrl)
  # Nearly every browser lists English somewhere in Accept-Language, so it says
  # little about the visitor; only the other languages override the default.
  @browser_locales @supported_locales -- ["en"]
  @locale_names %{
    "en" => "English",
    "sr" => "Srpski",
    "sr_Cyrl" => "Српски"
  }

  def default_locale, do: @default_locale

  def supported_locales, do: @supported_locales

  def locale_name(locale), do: Map.get(@locale_names, locale, locale)

  @doc "The BCP 47 tag of a Gettext locale, for `lang` attributes."
  def html_lang(locale), do: String.replace(locale, "_", "-")

  def init(opts), do: opts

  def call(conn, opts), do: put_locale(conn, opts)

  def put_locale(conn, _opts) do
    conn = fetch_query_params(conn)
    locale = from_conn(conn)

    Gettext.put_locale(PotokIdeWeb.Gettext, locale)

    conn
    |> put_session(:locale, locale)
    |> Plug.Conn.assign(:current_locale, locale)
    |> Plug.Conn.assign(:available_locales, @supported_locales)
  end

  def on_mount(:mount_locale, _params, session, socket) do
    locale = normalize_locale(session["locale"]) || @default_locale

    Gettext.put_locale(PotokIdeWeb.Gettext, locale)

    {:cont,
     socket
     |> assign(:current_locale, locale)
     |> assign(:available_locales, @supported_locales)}
  end

  def normalize_locale(locale) when is_binary(locale) do
    locale
    |> String.downcase()
    |> String.replace("_", "-")
    |> String.split("-", parts: 3)
    |> case do
      ["sr", "cyrl" | _] -> "sr_Cyrl"
      [locale | _] when locale in @supported_locales -> locale
      _ -> nil
    end
  end

  def normalize_locale(_), do: nil

  @doc """
  The locale a request asks for: the one in its address, the one it chose
  before, the languages its browser offers, then the default.

  `PotokIdeWeb.ErrorHTML` reads it too: a path that matches no route never
  reached `put_locale/2`, so the page draws itself from the conn alone.
  """
  def from_conn(%Plug.Conn{} = conn) do
    conn = conn |> fetch_session_if_needed() |> fetch_query_params()

    normalize_locale(conn.params["locale"]) ||
      normalize_locale(session_locale(conn)) ||
      locale_from_accept_language(get_req_header(conn, "accept-language")) ||
      @default_locale
  end

  # The root layout of a page drawn without a request has no language to ask
  # for: it takes the default.
  def from_conn(_no_conn), do: @default_locale

  # `Plug.Session` reads the cookie lazily: a request that failed before the
  # `:browser` pipeline never fetched the session. A cookie the store cannot
  # read costs the error page its language, not the page itself.
  defp fetch_session_if_needed(%Plug.Conn{private: %{plug_session_fetch: fetch}} = conn)
       when is_function(fetch, 1) do
    fetch_session(conn)
  rescue
    _ -> conn
  end

  defp fetch_session_if_needed(conn), do: conn

  # A request without a session at all has no language in it.
  defp session_locale(%Plug.Conn{private: %{plug_session_fetch: :done}} = conn),
    do: get_session(conn, :locale)

  defp session_locale(_conn), do: nil

  defp locale_from_accept_language([header | _]) do
    header
    |> String.split(",")
    |> Enum.find_value(fn entry ->
      locale =
        entry
        |> String.split(";", parts: 2)
        |> List.first()
        |> String.trim()
        |> normalize_locale()

      if locale in @browser_locales, do: locale
    end)
  end

  defp locale_from_accept_language(_), do: nil
end
