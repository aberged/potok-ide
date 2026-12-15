defmodule PotokIdeWeb.GroupLive.AppLiveTest do
  @moduledoc """
  An app's live room (`AppLive`): who is in it, and the messages its members
  send each other, which reach the others at once and are never stored.
  """

  use PotokIdeWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import PotokIde.AccountsFixtures

  alias PotokIde.Accounts
  alias PotokIde.Social
  alias PotokIdeWeb.GroupLive.Show.AppLive

  setup do
    {ana_account, ana} = account_with_profile!("live-ana")
    {marko_account, marko} = account_with_profile!("live-marko")
    {visitor_account, visitor} = account_with_profile!("live-visitor")

    {:ok, group} =
      Social.create_group(ana, Social.get_root_group!(), %{
        "name" => "live-room-group",
        "description" => "<p>app</p>",
        "description_format" => :html,
        "is_public" => true,
        "has_public_chat" => false,
        "uses_api" => true
      })

    {:ok, invitation} = Social.invite_profile_to_group(ana, group, marko)
    {:ok, _accepted} = Social.accept_group_invitation(invitation, marko)

    %{
      ana_account: ana_account,
      ana: ana,
      marko_account: marko_account,
      marko: marko,
      visitor_account: visitor_account,
      visitor: visitor,
      group: group
    }
  end

  defp open_app(conn, account, group, query \\ "") do
    {:ok, view, _html} =
      conn |> log_in_account(account) |> live(~p"/groups/#{group.id}/group_home" <> query)

    view
  end

  defp call(view, method, params \\ %{}, app_id \\ "") do
    render_hook(view, "app_api", %{method: method, params: params, app_id: app_id})
    assert_reply(view, reply)
    reply
  end

  defp ids(profiles), do: profiles |> Enum.map(& &1.profile_id) |> Enum.sort()

  defp joined!(view, app_id \\ "") do
    assert %{ok: true, profiles: profiles} = call(view, "join_live", %{}, app_id)
    profiles
  end

  test "who joins learns who is in the room, and the others hear them come", ctx do
    ana = open_app(ctx.conn, ctx.ana_account, ctx.group)
    assert ids(joined!(ana)) == [ctx.ana.id]

    marko = open_app(ctx.conn, ctx.marko_account, ctx.group)
    both = Enum.sort([ctx.ana.id, ctx.marko.id])
    assert ids(joined!(marko)) == both

    assert_push_event ana, "app_presence", %{profiles: [_, _] = profiles}, 1_000
    assert ids(profiles) == both

    assert Enum.any?(
             profiles,
             &(&1.username == "live-marko" and is_binary(&1.profile_picture_url))
           )
  end

  test "a message reaches the others in the room with its sender, and not the page that sent it",
       ctx do
    ana = open_app(ctx.conn, ctx.ana_account, ctx.group)
    marko = open_app(ctx.conn, ctx.marko_account, ctx.group)
    joined!(ana)
    joined!(marko)
    ana_id = ctx.ana.id

    assert %{ok: true} = call(ana, "broadcast", %{data: ~s({"move": 3})})

    assert_push_event marko, "app_broadcast", %{
      message: %{data: %{"move" => 3}, profile_id: ^ana_id, username: "live-ana"}
    }

    render(ana)
    refute_push_event ana, "app_broadcast", %{}
  end

  test "a member's page that did not join hears nothing", ctx do
    ana = open_app(ctx.conn, ctx.ana_account, ctx.group)
    in_room = open_app(ctx.conn, ctx.marko_account, ctx.group)
    outside = open_app(ctx.conn, ctx.marko_account, ctx.group)
    joined!(ana)
    joined!(in_room)

    assert %{ok: true} = call(ana, "broadcast", %{data: ~s({"move": 1})})

    # The message went out, and the other page has dealt with it.
    assert_push_event in_room, "app_broadcast", %{message: %{data: %{"move" => 1}}}
    render(outside)
    refute_push_event outside, "app_broadcast", %{}
  end

  test "each app of the group has a room of its own", ctx do
    {:ok, other} =
      Social.create_alt_description(ctx.ana, ctx.group, %{"name" => "Other", "uses_api" => true})

    other_id = Integer.to_string(other.id)
    ana = open_app(ctx.conn, ctx.ana_account, ctx.group)
    marko_here = open_app(ctx.conn, ctx.marko_account, ctx.group)
    marko_there = open_app(ctx.conn, ctx.marko_account, ctx.group, "?d=#{other.id}")
    joined!(ana)
    joined!(marko_here)
    assert ids(joined!(marko_there, other_id)) == [ctx.marko.id]

    assert %{ok: true} = call(ana, "broadcast", %{data: ~s({"move": 2})})

    assert_push_event marko_here, "app_broadcast", %{message: %{data: %{"move" => 2}}}
    render(marko_there)
    refute_push_event marko_there, "app_broadcast", %{}

    # The default app's call from a page that shows the other one is refused.
    assert %{ok: false, error: "stale_app"} = call(marko_there, "broadcast", %{data: "{}"})
  end

  test "a page leaves the room with its tab, and comes back with it", ctx do
    ana = open_app(ctx.conn, ctx.ana_account, ctx.group)
    marko = open_app(ctx.conn, ctx.marko_account, ctx.group)
    joined!(ana)
    joined!(marko)
    ana_id = ctx.ana.id
    assert_push_event ana, "app_presence", %{profiles: [_, _]}, 1_000

    render_patch(marko, ~p"/groups/#{ctx.group.id}/values")
    assert_push_event ana, "app_presence", %{profiles: [%{profile_id: ^ana_id}]}, 1_000

    render_patch(marko, ~p"/groups/#{ctx.group.id}/group_home")
    assert_push_event ana, "app_presence", %{profiles: [_, _]}, 1_000
  end

  test "leaving the room, or closing the page, takes the viewer out", ctx do
    ana = open_app(ctx.conn, ctx.ana_account, ctx.group)
    marko = open_app(ctx.conn, ctx.marko_account, ctx.group)
    joined!(ana)
    joined!(marko)
    ana_id = ctx.ana.id
    assert_push_event ana, "app_presence", %{profiles: [_, _]}, 1_000

    assert %{ok: true} = call(marko, "leave_live")
    assert_push_event ana, "app_presence", %{profiles: [%{profile_id: ^ana_id}]}, 1_000

    joined!(marko)
    assert_push_event ana, "app_presence", %{profiles: [_, _]}, 1_000

    GenServer.stop(marko.pid)
    assert_push_event ana, "app_presence", %{profiles: [%{profile_id: ^ana_id}]}, 2_000
  end

  test "only members join and send", ctx do
    refute Social.get_group_access(ctx.visitor, ctx.group).member?
    visitor = open_app(ctx.conn, ctx.visitor_account, ctx.group)

    assert %{ok: false, error: "not_a_member"} = call(visitor, "join_live")
    assert %{ok: false, error: "not_a_member"} = call(visitor, "broadcast", %{data: "{}"})
  end

  test "a message is a JSON object of at most 4 KB, and a page sends only so many in a row",
       ctx do
    ana = open_app(ctx.conn, ctx.ana_account, ctx.group)
    joined!(ana)

    for data <- ["[1, 2]", "{", ~s("text"), Jason.encode!(%{"x" => String.duplicate("a", 4_100)})] do
      assert %{ok: false, error: "invalid_value"} = call(ana, "broadcast", %{data: data})
    end

    # A refused message takes no token.
    for _ <- 1..AppLive.live_burst(),
        do: assert(%{ok: true} = call(ana, "broadcast", %{data: "{}"}))

    assert %{ok: false, error: "rate_limited"} = call(ana, "broadcast", %{data: "{}"})
  end

  test "the bigger the room, the fewer messages a page sends in a row", ctx do
    full = AppLive.full_rate_pages()
    assert AppLive.live_burst(1) == AppLive.live_burst()
    assert AppLive.live_burst(full) == AppLive.live_burst()
    assert AppLive.live_burst(full * 2) == div(AppLive.live_burst(), 2)
    assert AppLive.live_burst(1_000_000) > 0

    # As many pages as it takes for a fourth of the messages, the sender's among them.
    topic = AppLive.topic(ctx.group.id, "")

    meta = %{username: "someone", profile_picture_url: nil}

    for n <- 2..(full * 4),
        do: {:ok, _ref} = PotokIde.Presence.track(self(), topic, to_string(-n), meta)

    ana = open_app(ctx.conn, ctx.ana_account, ctx.group)
    assert length(joined!(ana)) == full * 4

    for _ <- 1..AppLive.live_burst(full * 4),
        do: assert(%{ok: true} = call(ana, "broadcast", %{data: "{}"}))

    assert %{ok: false, error: "rate_limited"} = call(ana, "broadcast", %{data: "{}"})
  end

  defp account_with_profile!(username) do
    account = account_fixture()

    {:ok, profile} =
      Social.create_profile_for_account(account, %{
        username: username,
        profile_picture_url: nil,
        description: "",
        description_format: :markdown,
        sharing: :unique
      })

    {Accounts.get_account!(account.id), profile}
  end
end
