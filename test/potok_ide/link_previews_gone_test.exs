defmodule PotokIde.LinkPreviewsGoneTest do
  @moduledoc """
  A kept card of a link to a Potok group goes once the group is gone: it would
  name a group nobody opens any more, and lead nowhere.
  """

  use PotokIde.DataCase, async: true

  import PotokIde.EventsFixtures

  alias PotokIde.LinkPreviews
  alias PotokIde.Social.{GroupDeletion, Value}

  defp card(url), do: %{"url" => url, "title" => "Kartica", "site_name" => "Potok"}

  setup do
    {_account, owner} = account_with_profile!("lpg#{System.unique_integer([:positive])}")
    app = group_with_members!(owner, [], %{"is_public" => true, "name" => "Aplikacija"})
    item = group_with_members!(owner, [], %{:parent => app, "name" => "Članak"})
    other = group_with_members!(owner, [], %{"is_public" => true, "name" => "Druga"})
    %{owner: owner, app: app, item: item, other: other}
  end

  test "a card of a group that is gone goes, and the others stay", ctx do
    base = PotokIdeWeb.Endpoint.url()

    values = [
      %Value{id: 1, link_preview: card("#{base}/groups/#{ctx.item.id}")},
      %Value{
        id: 2,
        link_preview: card("#{base}/groups/#{ctx.app.id}/group_home?at=#{ctx.item.id}")
      },
      %Value{id: 3, link_preview: card("#{base}/groups/#{ctx.other.id}/calendar")},
      %Value{id: 4, link_preview: card("https://example.com/groups/#{ctx.item.id}")},
      %Value{
        id: 5,
        link_preview: %{"kind" => "message", "url" => "#{base}/groups/#{ctx.item.id}?value=9"}
      },
      %Value{id: 6, link_preview: nil}
    ]

    assert LinkPreviews.forget_gone_groups(values) == values

    assert {:ok, _} = GroupDeletion.delete(ctx.owner, ctx.item)
    refute PotokIde.Repo.get(PotokIde.Social.Group, ctx.item.id)

    kept = values |> LinkPreviews.forget_gone_groups() |> Map.new(&{&1.id, &1.link_preview})

    assert kept[1] == nil
    assert kept[2] == nil
    assert kept[3] == card("#{base}/groups/#{ctx.other.id}/calendar")
    # Another site's address that looks like Potok's is no card of a group.
    assert kept[4] == card("https://example.com/groups/#{ctx.item.id}")
    assert kept[5] == nil
  end

  test "a form's card goes with its form", ctx do
    form = %{"url" => "https://example.com/f", "group_id" => ctx.item.id, "open" => false}
    {:ok, _} = GroupDeletion.delete(ctx.owner, ctx.item)

    assert [%Value{link_preview: nil}] =
             LinkPreviews.forget_gone_groups([%Value{link_preview: form}])
  end
end
