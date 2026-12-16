defmodule PotokIdeWeb.GroupLive.AppFrameKeyTest do
  @moduledoc """
  The key by which the page knows the document it put in an app's frame
  (`PotokIdeWeb.AppFrameKey`, `app_bridge.js`): the same in the frame's head
  and on the hook, the same when the page connects and connects again, or the
  app would load anew, and another one for every viewer, group, app and code.
  """

  use PotokIdeWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import PotokIde.EventsFixtures

  alias PotokIde.Social
  alias PotokIde.Social.{Access, AppBuilds, AppViewer}
  alias PotokIdeWeb.AppFrameKey
  alias PotokIdeWeb.GroupLive.Show.AppApi

  defp unique, do: System.unique_integer([:positive])

  setup do
    {account, owner} = account_with_profile!("fk#{unique()}")
    %{account: account, owner: owner, group: app_group!(owner)}
  end

  defp app_group!(owner, members \\ []) do
    group_with_members!(owner, members, %{
      "is_public" => true,
      "uses_api" => true,
      "description" => "<p>app</p>",
      "description_format" => :html,
      "description_for_guests" => true,
      "home_page" => :description
    })
  end

  # The keys of the hook and of the frame's document, which must be one.
  defp key(html, frame \\ "#group-app-frame") do
    document = if is_binary(html), do: LazyHTML.from_document(html), else: html
    [on_hook] = document |> LazyHTML.query(frame) |> LazyHTML.attribute("data-frame-key")
    [srcdoc] = document |> LazyHTML.query("#{frame} iframe") |> LazyHTML.attribute("srcdoc")

    [in_frame] =
      srcdoc
      |> LazyHTML.from_document()
      |> LazyHTML.query(~s(head meta[name="potok-frame"]))
      |> LazyHTML.attribute("content")

    assert on_hook == in_frame
    assert byte_size(on_hook) >= 22
    on_hook
  end

  defp open(account, path) do
    {:ok, _lv, html} = build_conn() |> log_in_account(account) |> live(path)
    html
  end

  test "stays the same when a member's page connects again", context do
    %{account: account, group: group} = context
    path = ~p"/groups/#{group.id}/group_home"

    assert key(open(account, path)) == key(open(account, path))
  end

  test "stays the same for a guest, whose frame stands there before the page connects",
       %{group: group} do
    conn = get(build_conn(), ~p"/groups/#{group.id}")
    {:ok, view, connected} = live(conn)

    assert key(html_response(conn, 200)) == key(connected)
    assert key(render(view)) == key(connected)
  end

  test "is another one for another viewer, group and app", context do
    %{account: account, owner: owner, group: group} = context
    {other_account, _other} = account_with_profile!("fk#{unique()}")

    {:ok, alt} =
      Social.create_alt_description(owner, group, %{
        "name" => "Second",
        "description" => "<p>second</p>",
        "description_format" => "html",
        "uses_api" => true
      })

    default = ~p"/groups/#{group.id}/group_home?#{[d: "default"]}"
    second = open(account, ~p"/groups/#{group.id}/group_home?#{[d: alt.id]}")
    elsewhere = open(account, ~p"/groups/#{app_group!(owner).id}/group_home")

    keys = [
      key(open(account, default)),
      key(open(other_account, default)),
      key(second, "#group-app-frame-alt-#{alt.id}"),
      key(elsewhere)
    ]

    assert keys == Enum.uniq(keys)
  end

  test "is another one once the app's code changes, at the same place", context do
    %{account: account, owner: owner, group: group} = context
    path = ~p"/groups/#{group.id}/group_home"
    {:ok, view, html} = build_conn() |> log_in_account(account) |> live(path)

    {:ok, _group} =
      Social.update_group_description(owner, group, %{
        "description" => "<p>new</p>",
        "description_format" => "html"
      })

    [before, now] = [key(html), key(render(view))]
    assert before != now
    assert hd(String.split(before, ".")) == hd(String.split(now, "."))
  end

  test "a guest's goes by where they come from", %{group: group} do
    page = fn ip ->
      %{build_conn() | remote_ip: ip} |> get(~p"/groups/#{group.id}") |> html_response(200)
    end

    assert key(page.({10, 0, 0, 1})) == key(page.({10, 0, 0, 1}))
    assert key(page.({10, 0, 0, 1})) != key(page.({10, 0, 0, 2}))
  end

  test "parts of it cannot run into each other" do
    place = fn viewer, group_id, app_id ->
      [place, _document] = viewer |> AppFrameKey.sign(group_id, app_id, "x") |> String.split(".")
      place
    end

    assert place.({:profile, 1}, 23, "") != place.({:profile, 12}, 3, "")
    assert place.({:profile, 1}, 2, "3") != place.({:profile, 1}, 23, "")
    assert place.({:guest, "1"}, 2, "") != place.({:profile, 1}, 2, "")
  end

  # A frame that sends no key is no document the page can vouch for: it is
  # trusted with no more than an app of someone's own (`AppViewer`), while a
  # build of Potok's own keeps its viewer's sight, as its code is known
  # (`AppBuilds.shipped?/1`).
  test "a call without a key is no more than an app of someone's own", %{
    owner: owner,
    group: group
  } do
    {:ok, group} =
      Social.update_group_description(owner, group, %{
        "description" => AppBuilds.current_html("potok-feed"),
        "description_format" => "html"
      })

    assert app_viewer(group, owner) == {:ok, owner}

    {:ok, group} =
      Social.update_group_description(owner, group, %{
        "description" => "<p>app</p>",
        "description_format" => "html"
      })

    assert {:ok, %AppViewer{profile: %{id: id}}} = app_viewer(group, owner)
    assert id == owner.id
  end

  # What the server decided the caller may see, for a call that names no key.
  defp app_viewer(group, profile) do
    socket =
      %Phoenix.LiveView.Socket{}
      |> Phoenix.Component.assign(:current_profile, profile)
      |> Phoenix.Component.assign(:group, group)
      |> Phoenix.Component.assign(:access, Access.for_profile(profile, group))
      |> Phoenix.Component.assign(:active_alt_description, nil)

    {_reply, socket} = AppApi.call("get_group", %{}, AppApi.sender(%{"frame_key" => nil}), socket)

    socket.private.app_viewer
  end
end
