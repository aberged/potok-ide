defmodule PotokIdeWeb.GroupLive.AppEventsApiTest do
  @moduledoc """
  The events an app keeps in its group's calendar through the App API
  (`save_event`, `cancel_event`, `set_event_reminders`): in the viewer's
  name and with the viewer's rights, under keys of the app's own, never
  announced, and never an event a person added.
  """
  use PotokIdeWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import PotokIde.EventsFixtures

  alias PotokIde.Events
  alias PotokIde.Events.{AppEvents, Recurrence}
  alias PotokIde.RateLimit
  alias PotokIde.Repo
  alias PotokIde.Social

  setup do
    {owner_account, owner} = account_with_profile!("ev-owner")
    {member_account, member} = account_with_profile!("ev-member")
    {visitor_account, _visitor} = account_with_profile!("ev-visitor")

    {:ok, app} =
      Social.create_group(owner, Social.get_root_group!(), %{
        "name" => "narucivanje",
        "description" => "<p>app</p>",
        "description_format" => :html,
        "uses_api" => true,
        "is_public" => true
      })

    add_member!(owner, app, member)

    %{
      owner_account: owner_account,
      member_account: member_account,
      visitor_account: visitor_account,
      owner: owner,
      member: member,
      app: app,
      date: Date.add(today(), 2)
    }
  end

  defp open_app(account, app) do
    {:ok, view, _html} =
      build_conn()
      |> log_in_account(account)
      |> put_connect_params(%{"time_zone" => zone()})
      |> live(~p"/groups/#{app.id}/group_home")

    view
  end

  defp call(view, method, params) do
    render_hook(view, "app_api", %{"method" => method, "params" => params})
  end

  defp at(date, time), do: Recurrence.to_utc(date, time, zone())

  defp handout(ctx, attrs \\ %{}) do
    Map.merge(
      %{
        "title" => "Podela robe",
        "starts_at" => DateTime.to_iso8601(at(ctx.date, ~T[18:00:00])),
        "place" => "Ispred zgrade",
        "point" => %{"lat" => 45.2671, "lng" => 19.8335},
        "reminders" => []
      },
      attrs
    )
  end

  test "a member puts an event in the calendar and changes it under the same key", ctx do
    view = open_app(ctx.member_account, ctx.app)

    call(view, "save_event", %{"key" => "round:7:meet", "event" => handout(ctx)})
    assert_reply(view, %{ok: true, event_id: id, created: true} = reply)
    # The frame spreads a reply over the call's own `id` (`GroupAppFrame`).
    refute Map.has_key?(reply, :id)

    event = Events.get_event(ctx.member, id) |> elem(1)
    assert event.app_key == "round:7:meet"
    # The page's zone, as the browser sent it.
    assert event.time_zone == zone()
    assert event.starts_at == at(ctx.date, ~T[18:00:00])
    assert event.value_id == nil

    moved = handout(ctx, %{"starts_at" => DateTime.to_iso8601(at(ctx.date, ~T[19:00:00]))})
    call(view, "save_event", %{"key" => "round:7:meet", "event" => moved})
    assert_reply(view, %{ok: true, event_id: ^id, created: false})
    assert Repo.reload!(event).starts_at == at(ctx.date, ~T[19:00:00])

    call(view, "set_event_reminders", %{"key" => "round:7:meet", "minutes" => [60]})
    assert_reply(view, %{ok: true})
    assert Events.member_reminders(ctx.member, event) == [60]

    call(view, "set_event_reminders", %{"key" => "round:7:meet", "minutes" => nil})
    assert_reply(view, %{ok: true})
    assert Events.member_reminders(ctx.member, event) == nil

    call(view, "cancel_event", %{"key" => "round:7:meet"})
    assert_reply(view, %{ok: true})
    assert Repo.reload!(event).cancelled_at
  end

  test "says what it could not take", ctx do
    view = open_app(ctx.member_account, ctx.app)

    call(view, "save_event", %{"key" => "a b", "event" => handout(ctx)})
    assert_reply(view, %{ok: false, error: "invalid_key"})

    call(view, "save_event", %{"key" => "k", "event" => handout(ctx, %{"reminders" => [7]})})
    assert_reply(view, %{ok: false, error: "invalid_event"})

    call(view, "save_event", %{"key" => "k", "event" => handout(ctx, %{"title" => ""})})
    assert_reply(view, %{ok: false, error: "invalid_event", fields: ["title"]})

    point = %{"lat" => 91, "lng" => 19}
    call(view, "save_event", %{"key" => "k", "event" => handout(ctx, %{"point" => point})})
    assert_reply(view, %{ok: false, error: "invalid_event", fields: ["point"]})

    call(view, "save_event", %{"key" => "k", "event" => "soon"})
    assert_reply(view, %{ok: false, error: "invalid_event"})

    call(view, "cancel_event", %{"key" => "none"})
    assert_reply(view, %{ok: false, error: "not_found"})

    call(view, "set_event_reminders", %{"key" => "none", "minutes" => [60]})
    assert_reply(view, %{ok: false, error: "not_found"})

    assert AppEvents.get(ctx.app, "k") == nil
  end

  test "a non-member of a public app's group gets nowhere", ctx do
    view = open_app(ctx.visitor_account, ctx.app)

    call(view, "save_event", %{"key" => "k", "event" => handout(ctx)})
    assert_reply(view, %{ok: false, error: "not_a_member"})

    call(view, "cancel_event", %{"key" => "k"})
    assert_reply(view, %{ok: false, error: "not_a_member"})

    assert AppEvents.get(ctx.app, "k") == nil
  end

  test "the viewer's rights decide: create_events, and the author or manage_events", ctx do
    {:ok, _event, true} = AppEvents.save(ctx.owner, ctx.app, "owners", handout(ctx), zone())
    view = open_app(ctx.member_account, ctx.app)

    call(view, "save_event", %{"key" => "owners", "event" => handout(ctx)})
    assert_reply(view, %{ok: false, error: "forbidden"})

    call(view, "cancel_event", %{"key" => "owners"})
    assert_reply(view, %{ok: false, error: "forbidden"})

    # Anyone who sees the event picks their own reminders for it.
    call(view, "set_event_reminders", %{"key" => "owners", "minutes" => [60]})
    assert_reply(view, %{ok: true})

    {:ok, _manifest} = Social.create_own_group_manifest(ctx.owner, ctx.app)

    {:ok, _role} =
      Social.set_group_role_permission(ctx.owner, ctx.app, "everyone", :create_events, :neutral)

    view = open_app(ctx.member_account, ctx.app)
    call(view, "save_event", %{"key" => "mine", "event" => handout(ctx)})
    assert_reply(view, %{ok: false, error: "forbidden"})
  end

  test "an event a person added is out of the app's reach", ctx do
    person_made = create_event!(ctx.owner, ctx.app, event_attrs(ctx.date))
    view = open_app(ctx.owner_account, ctx.app)

    call(view, "cancel_event", %{"key" => Integer.to_string(person_made.id)})
    assert_reply(view, %{ok: false, error: "not_found"})
    assert Repo.reload!(person_made).cancelled_at == nil
  end

  test "the calendar says which events the app keeps", ctx do
    person_made = create_event!(ctx.owner, ctx.app, event_attrs(ctx.date))
    {:ok, kept, true} = AppEvents.save(ctx.member, ctx.app, "k", handout(ctx), zone())

    path = fn event ->
      query = [
        month: Calendar.strftime(ctx.date, "%Y-%m"),
        event: event.id,
        on: Date.to_iso8601(ctx.date)
      ]

      ~p"/groups/#{ctx.app.id}/calendar?#{query}"
    end

    {:ok, lv, _html} =
      build_conn()
      |> log_in_account(ctx.member_account)
      |> put_connect_params(%{"time_zone" => zone()})
      |> live(path.(kept))

    assert has_element?(lv, "#calendar-event-detail #calendar-event-app")

    {:ok, lv, _html} =
      build_conn()
      |> log_in_account(ctx.member_account)
      |> put_connect_params(%{"time_zone" => zone()})
      |> live(path.(person_made))

    assert has_element?(lv, "#calendar-event-detail")
    refute has_element?(lv, "#calendar-event-app")
  end

  test "an app adds and cancels only so many events an hour", ctx do
    {max, _window} = RateLimit.limit(:app_events)
    for _ <- 1..max, do: :ok = RateLimit.hit(:app_events, ctx.member.id)

    view = open_app(ctx.member_account, ctx.app)
    call(view, "save_event", %{"key" => "k", "event" => handout(ctx)})
    assert_reply(view, %{ok: false, error: "rate_limited"})
  end
end
