defmodule PotokIdeWeb.ConnCase do
  @moduledoc """
  This module defines the test case to be used by
  tests that require setting up a connection.

  Such tests rely on `Phoenix.ConnTest` and also
  import other functionality to make it easier
  to build common data structures and query the data layer.

  Finally, if the test case interacts with the database,
  we enable the SQL sandbox, so changes done to the database
  are reverted at the end of every test. If you are using
  PostgreSQL, you can even run database tests asynchronously
  by setting `use PotokIdeWeb.ConnCase, async: true`, although
  this option is not recommended for other databases.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      # The default endpoint for testing
      @endpoint PotokIdeWeb.Endpoint

      use PotokIdeWeb, :verified_routes

      # Import conveniences for testing with connections
      import Plug.Conn
      import Phoenix.ConnTest, except: [build_conn: 0]
      import PotokIdeWeb.ConnCase
    end
  end

  setup tags do
    PotokIde.DataCase.setup_sandbox(tags)
    {:ok, conn: build_conn()}
  end

  @doc """
  Builds a conn whose session has already picked English.

  Assertions check the English copy (the msgids), while visitors default to
  Serbian. `PotokIdeWeb.LocaleTest` covers that default with
  `Phoenix.ConnTest.build_conn/0`.

  Each conn comes from an IP of its own, so the limits `PotokIde.RateLimit`
  keeps per IP do not add up over the whole suite.
  """
  def build_conn do
    Phoenix.ConnTest.build_conn()
    |> Map.put(:remote_ip, unique_ip())
    |> Phoenix.ConnTest.init_test_session(%{locale: "en"})
  end

  defp unique_ip do
    n = System.unique_integer([:positive])
    {10, rem(div(n, 65_536), 256), rem(div(n, 256), 256), rem(n, 256)}
  end

  @doc """
  Setup helper that registers and logs in accounts.

      setup :register_and_log_in_account

  It stores an updated connection and a registered account in the
  test context.
  """
  def register_and_log_in_account(%{conn: conn} = context) do
    account = PotokIde.AccountsFixtures.account_fixture()
    scope = PotokIde.Accounts.Scope.for_account(account)

    opts =
      context
      |> Map.take([:token_authenticated_at])
      |> Enum.into([])

    %{conn: log_in_account(conn, account, opts), account: account, scope: scope}
  end

  @doc """
  Logs the given `account` into the `conn`.

  It returns an updated `conn`.
  """
  def log_in_account(conn, account, opts \\ []) do
    token = PotokIde.Accounts.generate_account_session_token(account)

    maybe_set_token_authenticated_at(token, opts[:token_authenticated_at])

    conn
    |> Phoenix.ConnTest.init_test_session(%{})
    |> Plug.Conn.put_session(:account_token, token)
  end

  defp maybe_set_token_authenticated_at(_token, nil), do: nil

  defp maybe_set_token_authenticated_at(token, authenticated_at) do
    PotokIde.AccountsFixtures.override_token_authenticated_at(token, authenticated_at)
  end

  @doc """
  Opens the menu of the group a `GroupLive.Show` page has open, which the page
  draws only once its button takes the focus. Returns the view. A menu already
  drawn is left as it is.
  """
  def open_group_menu(view) do
    if Phoenix.LiveViewTest.has_element?(view, "#group-actions-menu[phx-focus]") do
      view
      |> Phoenix.LiveViewTest.element("#group-actions-menu")
      |> Phoenix.LiveViewTest.render_focus()
    end

    view
  end

  @doc """
  The selector of a chat value's `action` ("reply", "edit", "delete"…), there
  while the value takes it. A value sends only the names of its actions; the
  browser copies the buttons in from `#value-actions-template`
  (`Components.value_actions_template/1`), which a test has no script for.
  """
  def value_action(value_id, action), do: "#value-actions-#{value_id}[data-actions~='#{action}']"

  @doc """
  Clicks `action` of a chat value as its copied button would: the template's
  button with the value's id. Fails when the value does not take it. Returns
  what `render_click/2` does.
  """
  def click_value_action(view, value_id, action) do
    unless Phoenix.LiveViewTest.has_element?(view, value_action(value_id, action)) do
      raise ArgumentError, "value #{value_id} does not take the action #{inspect(action)}"
    end

    view
    |> Phoenix.LiveViewTest.element("#value-action-#{action}")
    |> Phoenix.LiveViewTest.render_click(%{"id" => to_string(value_id)})
  end
end
