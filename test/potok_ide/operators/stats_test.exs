defmodule PotokIde.Operators.StatsTest do
  use PotokIde.DataCase, async: true

  import PotokIde.AccountsFixtures
  import PotokIde.EventsFixtures

  alias PotokIde.Operators.Stats
  alias PotokIde.Social

  defp unique, do: System.unique_integer([:positive])

  defp message!(profile, group, content) do
    {:ok, value} =
      Social.create_value(profile, group, %{"content" => content, "content_format" => "markdown"})

    value
  end

  test "counts what people made, by kind and by day" do
    {:ok, before} = Stats.read()

    {_account, owner} = account_with_profile!("st#{unique()}")
    {_account, member} = account_with_profile!("st#{unique()}")
    _unconfirmed = unconfirmed_account_fixture()

    public =
      group_with_members!(owner, [member], %{"name" => "Javna #{unique()}", "is_public" => true})

    _private = group_with_members!(owner, [], %{"name" => "Tajna #{unique()}"})

    root_message = message!(member, public, "prva")
    message!(owner, public, "druga")

    # A thread is not a group of its own in these numbers.
    {:ok, _thread} =
      Social.get_or_create_value_thread(owner, public, root_message, %{"name" => "prva"})

    {:ok, now} = Stats.read()

    assert now.totals.accounts == before.totals.accounts + 2
    assert now.totals.people == before.totals.people + 2
    assert now.totals.public_groups == before.totals.public_groups + 1
    assert now.totals.private_groups == before.totals.private_groups + 1
    assert now.totals.messages == before.totals.messages + 2
    assert now.active.day == before.active.day + 2
    assert now.active.month == before.active.month + 2

    assert length(now.days) == Stats.days()
    assert %{date: today} = List.last(now.days)
    assert today == Date.utc_today()

    today_now = List.last(now.days)
    today_before = List.last(before.days)
    assert today_now.accounts == today_before.accounts + 2
    assert today_now.groups == today_before.groups + 2
    assert today_now.messages == today_before.messages + 2
  end

  test "names no one" do
    {_account, owner} = account_with_profile!("niko#{unique()}")
    group = group_with_members!(owner, [], %{"name" => "Grupa #{unique()}"})
    message!(owner, group, "tekst koji se ne vidi")

    {:ok, stats} = Stats.read()
    dump = inspect(stats, limit: :infinity)

    refute dump =~ owner.username
    refute dump =~ group.name
    refute dump =~ "tekst koji se ne vidi"
  end
end
