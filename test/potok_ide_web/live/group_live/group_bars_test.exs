defmodule PotokIdeWeb.GroupLive.GroupBarsTest do
  @moduledoc """
  A group's page folds the top bar and its own header away, so its content
  has the whole screen, and brings them back: a tab in the middle under the
  header, and the same tab at the top while they are away. The browser keeps
  the choice per device (`data-group-bars` on `<html>`, root.html.heex), and
  the bars fade and slide (`fold-bars` in app.css).
  """

  use PotokIdeWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import PotokIde.EventsFixtures

  alias PotokIde.Social

  setup do
    {owner_account, owner} = account_with_profile!("bars-owner")
    group = group_with_members!(owner, [], %{"name" => "bars-garden"})
    %{owner_account: owner_account, group: group}
  end

  defp live_as(account, path), do: build_conn() |> log_in_account(account) |> live(path)

  test "a group's header folds the bars away, and a tab at the top brings them back", ctx do
    {:ok, lv, _html} = live_as(ctx.owner_account, ~p"/groups/#{ctx.group.id}/values")

    assert has_element?(lv, "#group-header #group-bars-hide[phx-click*='phx:toggle-group-bars']")
    assert has_element?(lv, "#group-bars-show[phx-click*='phx:toggle-group-bars']")
    refute has_element?(lv, "#group-header #group-bars-show")

    assert has_element?(lv, "#group-header[class*='group-bars-hidden:hidden']")
    assert has_element?(lv, "nav[class*='group-bars-hidden:hidden']")

    # They fade and slide away, and come back the same way (`.fold-bars`).
    assert has_element?(lv, "#group-header[class*='fold-bars']")
    assert has_element?(lv, "#app-bar[class*='fold-bars']")
  end

  test "the root folds them away too", ctx do
    {:ok, lv, _html} = live_as(ctx.owner_account, ~p"/groups/#{Social.get_root_group!().id}")

    assert has_element?(lv, "#group-header #group-bars-hide")
    assert has_element?(lv, "#group-bars-show")

    # The filters reach the middle of the row: they start below the hanging tab.
    assert has_element?(lv, "#group-children-filters[class~='pt-4']")
  end

  test "the root's path folds and fades with the bars", ctx do
    root = Social.get_root_group!()

    {:ok, lv, _html} =
      build_conn()
      |> log_in_account(ctx.owner_account)
      |> put_connect_params(%{"time_zone" => "Europe/Belgrade"})
      |> live(~p"/groups/#{root.id}/map")

    # The page of the root that lists its groups keeps the path in the panel,
    # and it fades and slides with the bars (`.fold-bars`).
    assert has_element?(lv, "#group-path[class*='fold-bars']")
  end

  test "other pages keep their top bar whatever the device remembers", ctx do
    {:ok, lv, _html} = live_as(ctx.owner_account, ~p"/profiles")

    assert has_element?(lv, "nav #nav-root-group-link")
    refute has_element?(lv, "nav[class*='group-bars-hidden:hidden']")
  end

  test "the choice is read before the first paint, so folded bars do not flash", ctx do
    html =
      build_conn()
      |> log_in_account(ctx.owner_account)
      |> get(~p"/groups/#{ctx.group.id}/values")
      |> html_response(200)

    script =
      html
      |> LazyHTML.from_document()
      |> LazyHTML.query("head script:not([src])")
      |> LazyHTML.text()

    assert script =~ ~s|localStorage.getItem("potok:group-bars")|
    assert script =~ ~s|"phx:toggle-group-bars"|
    assert script =~ "data-group-bars-animating"
    assert File.read!("assets/css/app.css") =~ "@custom-variant group-bars-hidden"
    assert File.read!("assets/css/app.css") =~ ".fold-bars"
  end
end
