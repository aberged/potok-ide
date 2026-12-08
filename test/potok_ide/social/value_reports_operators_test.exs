defmodule PotokIde.Social.ValueReportsOperatorsTest do
  @moduledoc """
  Reports that reach Potok's system administrators: when the reporter sends
  them there, when no group up the chain has an admin, what they see, and
  how each side dismisses only for itself.
  """

  use PotokIde.DataCase, async: true

  import PotokIde.AccountsFixtures
  import PotokIde.EventsFixtures

  alias PotokIde.Accounts.Scope
  alias PotokIde.{History, Repo, Social}
  alias PotokIde.Social.ValueReports

  setup do
    {_account, admin} = account_with_profile!("vro-admin")
    {_account, author} = account_with_profile!("vro-author")
    {_account, reporter} = account_with_profile!("vro-reporter")
    group = group_with_members!(admin, [author, reporter])
    {:ok, value} = say(author, group, "nezakonita poruka")

    {operator_account, operator} = account_with_profile!("vro-operator")
    {:ok, operator_account} = set_email(operator_account, "operator@example.com")

    %{
      admin: admin,
      author: author,
      reporter: reporter,
      group: group,
      value: value,
      operator: operator,
      operator_scope: Scope.for_account(operator_account)
    }
  end

  defp set_email(account, email) do
    account |> Ecto.Changeset.change(email: email) |> Repo.update()
  end

  defp say(profile, group, text),
    do: Social.create_value(profile, group, %{"content" => text, "content_format" => "markdown"})

  defp report(profile, value, extra \\ %{}),
    do:
      ValueReports.report(
        profile,
        value,
        Map.merge(%{"reason" => "abuse", "note" => "preti"}, extra)
      )

  test "a report goes to the group's admins only, unless the reporter sends it on", ctx do
    assert {:ok, report} = report(ctx.reporter, ctx.value)
    refute report.to_operators
    assert ValueReports.operator_open_count() == 0
    assert ValueReports.list_for_operators() == []
  end

  test "the reporter sends it to the system administrators too, who never see who reported",
       ctx do
    Phoenix.PubSub.subscribe(PotokIde.PubSub, ValueReports.operators_topic())

    assert {:ok, report} = report(ctx.reporter, ctx.value, %{"to_operators" => "true"})
    assert report.to_operators
    assert_receive :operator_reports_changed

    assert ValueReports.open_count(ctx.admin) == 1
    assert ValueReports.operator_open_count() == 1

    assert [listed] = ValueReports.list_for_operators()
    assert listed.id == report.id
    assert listed.reporter_id == nil
    assert listed.reporter == nil
    assert listed.value.creator.id == ctx.author.id
    assert listed.value.group.id == ctx.group.id
    assert listed.note == "preti"

    refute inspect(listed) =~ ctx.reporter.username
    assert ValueReports.get_for_operators(report.id).reporter_id == nil
  end

  test "a report from a chain with no admin reaches the system administrators", ctx do
    History.off(fn ->
      Repo.delete_all(
        from(r in "group_member_roles",
          where: r.group_id == ^ctx.group.id and r.role_key == "admin"
        )
      )
    end)

    assert {:ok, report} = report(ctx.reporter, ctx.value)
    assert report.to_operators
    assert report.group_id == ctx.group.id
    assert ValueReports.operator_open_count() == 1
  end

  test "each side dismisses the report only for itself", ctx do
    {:ok, report} = report(ctx.reporter, ctx.value, %{"to_operators" => "true"})

    assert :ok = ValueReports.dismiss(ctx.admin, report.id)
    assert ValueReports.open_count(ctx.admin) == 0
    assert ValueReports.operator_open_count() == 1

    assert {:error, :not_permitted} =
             ValueReports.operator_dismiss(
               Scope.for_account(account_fixture()),
               ctx.admin,
               report.id
             )

    assert :ok = ValueReports.operator_dismiss(ctx.operator_scope, ctx.operator, report.id)
    assert ValueReports.operator_open_count() == 0

    assert {:error, :not_found} =
             ValueReports.operator_dismiss(ctx.operator_scope, ctx.operator, report.id)

    {:ok, other} = say(ctx.author, ctx.group, "druga")
    {:ok, other_report} = report(ctx.reporter, other, %{"to_operators" => "true"})
    assert :ok = ValueReports.operator_dismiss(ctx.operator_scope, ctx.operator, other_report.id)
    assert ValueReports.open_count(ctx.admin) == 1
  end

  test "deleting the message takes the report from both sides", ctx do
    {:ok, _report} = report(ctx.reporter, ctx.value, %{"to_operators" => "true"})
    Phoenix.PubSub.subscribe(PotokIde.PubSub, ValueReports.operators_topic())

    assert {:ok, _deleted} = Social.delete_value(ctx.author, ctx.value)
    assert_receive :operator_reports_changed
    assert ValueReports.operator_open_count() == 0
    assert ValueReports.open_count(ctx.admin) == 0
  end
end
