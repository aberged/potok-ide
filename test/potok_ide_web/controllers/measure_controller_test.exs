defmodule PotokIdeWeb.MeasureControllerTest do
  @moduledoc """
  `/mere`, the public log of the system administrators' measures: for every
  account, and naming no private group, note or suspended person.
  """

  use PotokIdeWeb.ConnCase, async: true

  import PotokIde.EventsFixtures

  alias PotokIde.Operators.Measure
  alias PotokIde.Repo

  defp measure!(attrs), do: Repo.insert!(struct!(Measure, attrs))

  test "a guest logs in first", %{conn: conn} do
    conn = get(conn, ~p"/mere")
    assert redirected_to(conn) == ~p"/accounts/log-in"
  end

  test "an account sees that nothing was done yet", %{conn: conn} do
    {account, _profile} = account_with_profile!("mc-reader")
    html = conn |> log_in_account(account) |> get(~p"/mere") |> html_response(200)

    document = LazyHTML.from_document(html)
    assert LazyHTML.query(document, "#measures-empty") |> Enum.count() == 1
  end

  test "shows when, what, under which rule and who, and nothing that is not public", %{
    conn: conn
  } do
    {account, _profile} = account_with_profile!("mc-reader")
    {_account, operator} = account_with_profile!("mc-operator")
    {_account, suspended} = account_with_profile!("mc-suspended")
    until = DateTime.add(DateTime.utc_now(:second), 7, :day)

    hidden =
      measure!(%{
        kind: "remove_value",
        rule: "hate",
        note: "tajna beleška",
        group_id: 1,
        group_name: "Tajna grupa",
        group_public: false,
        actor_profile_id: operator.id
      })

    open =
      measure!(%{
        kind: "remove_group",
        rule: "illegal",
        note: "druga beleška",
        group_id: 2,
        group_name: "Javna grupa",
        group_public: true,
        actor_profile_id: operator.id
      })

    suspension =
      measure!(%{
        kind: "suspend",
        rule: "spam_fraud",
        note: "treća beleška",
        target_profile_id: suspended.id,
        accounts_count: 1,
        suspended_until: until,
        actor_profile_id: operator.id
      })

    html = conn |> log_in_account(account) |> get(~p"/mere") |> html_response(200)
    document = LazyHTML.from_document(html)

    for measure <- [hidden, open, suspension] do
      row = LazyHTML.query(document, "#measure-#{measure.id}")
      assert Enum.count(row) == 1
      assert LazyHTML.query(row, ~s|a[href="/u/mc-operator"]|) |> Enum.count() == 1
    end

    assert LazyHTML.text(LazyHTML.query(document, "#measure-#{open.id}")) =~ "Javna grupa"

    assert LazyHTML.text(LazyHTML.query(document, "#measure-#{suspension.id}")) =~
             PotokIdeWeb.OperatorRules.until(until)

    for secret <- ["Tajna grupa", "beleška", "mc-suspended"] do
      refute html =~ secret
    end
  end

  test "goes page by page", %{conn: conn} do
    {account, _profile} = account_with_profile!("mc-reader")
    {_account, operator} = account_with_profile!("mc-operator")

    for _ <- 1..51,
        do: measure!(%{kind: "lift", actor_profile_id: operator.id, accounts_count: 1})

    conn = log_in_account(conn, account)
    first = conn |> get(~p"/mere") |> html_response(200) |> LazyHTML.from_document()
    assert LazyHTML.query(first, "#measures-list > li") |> Enum.count() == 50
    assert LazyHTML.query(first, "#measures-older") |> Enum.count() == 1
    assert LazyHTML.query(first, "#measures-newer") |> Enum.count() == 0

    second = conn |> get(~p"/mere?strana=2") |> html_response(200) |> LazyHTML.from_document()
    assert LazyHTML.query(second, "#measures-list > li") |> Enum.count() == 1
    assert LazyHTML.query(second, "#measures-newer") |> Enum.count() == 1
  end
end
