defmodule PotokIdeWeb.OperatorLive.IndexTest do
  @moduledoc """
  `/nadzor` and LiveDashboard under it: only the system administrators
  (`OPERATOR_EMAILS`, `operator@example.com` in tests) get in.
  """

  use PotokIdeWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import PotokIde.AccountsFixtures
  import PotokIde.EventsFixtures

  alias PotokIde.Social
  alias PotokIde.Social.ValueReports

  defp unique, do: System.unique_integer([:positive])

  defp with_profile(account) do
    {:ok, profile} =
      Social.create_profile_for_account(account, %{
        username: "op#{unique()}",
        profile_picture_url: nil,
        description: "",
        description_format: :markdown,
        sharing: :unique
      })

    {account, profile}
  end

  defp operator, do: with_profile(account_fixture(%{email: "operator@example.com"}))

  describe "who gets in" do
    test "a guest is sent to log in" do
      conn = get(build_conn(), ~p"/nadzor")
      assert redirected_to(conn) == ~p"/accounts/log-in"

      conn = get(build_conn(), ~p"/nadzor/dashboard")
      assert redirected_to(conn) == ~p"/accounts/log-in"
    end

    test "an account that is no system administrator gets 404" do
      {account, _profile} = with_profile(account_fixture())
      conn = log_in_account(build_conn(), account)

      assert_error_sent 404, fn -> get(conn, ~p"/nadzor") end
      assert_error_sent 404, fn -> get(conn, ~p"/nadzor/dashboard") end
    end

    test "the operator's address, unconfirmed, is not enough" do
      account = unconfirmed_account_fixture(%{email: "operator@example.com"})
      conn = log_in_account(build_conn(), account)

      assert_error_sent 404, fn -> get(conn, ~p"/nadzor") end
    end

    test "a system administrator opens the page and LiveDashboard", %{conn: conn} do
      {account, profile} = operator()
      conn = log_in_account(conn, account)

      {:ok, view, html} = live(conn, ~p"/nadzor")
      assert html =~ profile.username
      assert has_element?(view, "#operator-tab-health[aria-current=page]")

      assert conn |> get(~p"/nadzor/dashboard/home") |> html_response(200) =~ "Dashboard"
    end

    test "a system administrator with no profile makes one first", %{conn: conn} do
      conn = log_in_account(conn, account_fixture(%{email: "operator@example.com"}))
      assert {:error, {_kind, %{to: "/profiles"}}} = live(conn, ~p"/nadzor")
    end
  end

  describe "the page" do
    setup %{conn: conn} do
      {account, _profile} = operator()
      %{conn: log_in_account(conn, account)}
    end

    test "goes from section to section by the address", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/nadzor?tab=reports")
      assert has_element?(view, "#operator-reports")

      view |> element("#operator-tab-measures") |> render_click()
      assert_patch(view, ~p"/nadzor?tab=measures")
      assert has_element?(view, "#operator-measures")

      {:ok, view, _html} = live(conn, ~p"/nadzor?tab=nothing")
      assert has_element?(view, "#operator-health")
    end

    test "the health section shows its cards once connected", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/nadzor")

      for card <- ~w(nodes jobs push emails storage costs) do
        assert has_element?(view, "#operator-health-#{card}")
      end

      assert has_element?(view, ~s|#operator-dashboard-link[href="/nadzor/dashboard"]|)

      # It reads itself again on its timer, and stops in another section.
      send(view.pid, :health)
      assert has_element?(view, "#operator-health-taken")

      view |> element("#operator-tab-numbers") |> render_click()
      send(view.pid, :health)
      refute has_element?(view, "#operator-health-nodes")
    end

    test "the numbers section shows the totals and a chart per measure", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/nadzor?tab=numbers")

      assert has_element?(view, "#operator-total-accounts")
      assert has_element?(view, "#operator-active-week")

      for chart <- ~w(accounts groups messages) do
        assert has_element?(view, "#operator-chart-#{chart} svg title")
      end

      assert has_element?(view, "#operator-days-table tbody tr")
    end

    test "the reports section lists the reports sent there, without who reported", %{conn: conn} do
      {_account, author} = account_with_profile!("autor#{unique()}")
      {_account, reporter} = account_with_profile!("prijavio#{unique()}")
      group = group_with_members!(author, [reporter], %{"name" => "Tajna #{unique()}"})

      {:ok, value} =
        Social.create_value(author, group, %{
          "content" => "nezakonito",
          "content_format" => "markdown"
        })

      {:ok, report} =
        ValueReports.report(reporter, value, %{"reason" => "abuse", "to_operators" => "true"})

      {:ok, view, html} = live(conn, ~p"/nadzor?tab=reports")
      assert has_element?(view, "#operator-reports-count", "1")
      assert has_element?(view, "#app-operator-link", "1")
      assert has_element?(view, "#operator-report-#{report.id}", "nezakonito")
      assert has_element?(view, "#operator-report-#{report.id}", group.name)
      # A private group is named, never opened.
      refute has_element?(view, "#operator-report-#{report.id}-open")
      refute html =~ reporter.username

      view |> element("#operator-report-#{report.id}-dismiss") |> render_click()
      refute has_element?(view, "#operator-report-#{report.id}")
      assert has_element?(view, "#operator-reports-empty")
      refute has_element?(view, "#operator-reports-count")
      # The group's admins still have it.
      assert ValueReports.open_count(author) == 1
    end

    test "a new report reaches the open page", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/nadzor?tab=reports")
      assert has_element?(view, "#operator-reports-empty")

      {_account, author} = account_with_profile!("autor#{unique()}")
      {_account, reporter} = account_with_profile!("prijavio#{unique()}")
      group = group_with_members!(author, [reporter])
      {:ok, value} = Social.create_value(author, group, %{"content" => "loše"})

      {:ok, report} =
        ValueReports.report(reporter, value, %{"reason" => "spam", "to_operators" => "true"})

      assert has_element?(view, "#operator-report-#{report.id}")
    end

    test "the menu leads there for system administrators only", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/nadzor")
      assert has_element?(view, "#app-operator-link")

      {account, _profile} = with_profile(account_fixture())
      {:ok, view, _html} = build_conn() |> log_in_account(account) |> live(~p"/profiles")
      refute has_element?(view, "#app-operator-link")
    end
  end
end
