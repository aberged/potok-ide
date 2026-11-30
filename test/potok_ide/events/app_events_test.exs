defmodule PotokIde.Events.AppEventsTest do
  # Push requests are captured through the global push configuration.
  use PotokIde.DataCase, async: false

  import PotokIde.EventsFixtures

  alias PotokIde.Events
  alias PotokIde.Events.{AppEvents, Event, Recurrence, Reminders}
  alias PotokIde.Repo
  alias PotokIde.Social

  setup do
    capture_push_requests!()

    {owner_account, owner} = account_with_profile!("ae-owner")
    {member_account, member} = account_with_profile!("ae-member")
    {other_account, other} = account_with_profile!("ae-other")
    group = group_with_members!(owner, [member, other])

    push_device!(owner_account)
    push_device!(member_account)
    push_device!(other_account)

    %{
      owner: owner,
      member: member,
      other: other,
      owner_account: owner_account,
      member_account: member_account,
      other_account: other_account,
      group: group,
      date: Date.add(today(), 3)
    }
  end

  defp at(date, time), do: Recurrence.to_utc(date, time, zone())
  defp iso(date, time), do: DateTime.to_iso8601(at(date, time))

  # The accounts an hour-before reminder of the occurrence on `date` reaches.
  defp recipients(event, date) do
    event
    |> Repo.reload!()
    |> Reminders.recipient_account_ids(date, 60)
    |> Repo.all()
    |> Enum.sort()
  end

  defp handout(ctx, attrs \\ %{}) do
    Map.merge(
      %{
        "title" => "Podela robe",
        "starts_at" => iso(ctx.date, ~T[18:00:00]),
        "place" => "Ispred zgrade",
        "point" => %{"lat" => 45.2671, "lng" => 19.8335},
        "description" => "Ponesite flaše.",
        "reminders" => []
      },
      attrs
    )
  end

  describe "save/5" do
    test "adds an event under the key, in the viewer's zone, without telling anyone", ctx do
      assert {:ok, event, true} =
               AppEvents.save(ctx.member, ctx.group, "round:1:meet", handout(ctx), zone())

      event = Repo.reload!(event)
      assert event.app_key == "round:1:meet"
      assert event.time_zone == zone()
      assert event.starts_at == at(ctx.date, ~T[18:00:00])
      # Without an end it lasts an hour.
      assert event.ends_at == at(ctx.date, ~T[19:00:00])
      assert event.location == "Ispred zgrade"
      assert {event.latitude, event.longitude} == {45.2671, 19.8335}
      assert event.description == "Ponesite flaše."
      assert event.reminder_minutes == []
      assert event.creator_id == ctx.member.id
      assert event.value_id == nil
      assert pushed_endpoints() == []
    end

    test "a deadline may end when it starts", ctx do
      starts = iso(ctx.date, ~T[20:00:00])

      assert {:ok, event, true} =
               AppEvents.save(
                 ctx.member,
                 ctx.group,
                 "round:1:closes",
                 %{"title" => "Rok", "starts_at" => starts, "ends_at" => starts},
                 zone()
               )

      assert event.starts_at == event.ends_at
      assert {event.latitude, event.location} == {nil, ""}
    end

    test "a second save changes the same event, quietly, and sets all of it", ctx do
      {:ok, event, true} = AppEvents.save(ctx.member, ctx.group, "k", handout(ctx), zone())

      attrs =
        ctx
        |> handout(%{"starts_at" => iso(ctx.date, ~T[19:30:00]), "reminders" => [60]})
        |> Map.drop(["point", "description"])

      assert {:ok, changed, false} = AppEvents.save(ctx.member, ctx.group, "k", attrs, zone())

      changed = Repo.reload!(changed)
      assert changed.id == event.id
      assert changed.starts_at == at(ctx.date, ~T[19:30:00])
      assert changed.ends_at == at(ctx.date, ~T[20:30:00])
      assert changed.sequence == event.sequence + 1
      # What the app left out is cleared.
      assert {changed.latitude, changed.longitude, changed.description} == {nil, nil, ""}
      assert changed.reminder_minutes == [60]
      assert changed.next_reminder_at == at(ctx.date, ~T[18:30:00])
      assert pushed_endpoints() == []
    end

    test "a save brings a cancelled event back, with members' own reminders", ctx do
      {:ok, event, true} = AppEvents.save(ctx.member, ctx.group, "k", handout(ctx), zone())
      :ok = AppEvents.set_reminders(ctx.other, ctx.group, "k", [60])

      assert {:ok, %Event{cancelled_at: %DateTime{}}} =
               AppEvents.cancel(ctx.member, ctx.group, "k")

      assert pushed_endpoints() == []
      # Cancelling again changes nothing.
      assert {:ok, %Event{cancelled_at: %DateTime{}}} =
               AppEvents.cancel(ctx.member, ctx.group, "k")

      assert {:ok, back, false} = AppEvents.save(ctx.member, ctx.group, "k", handout(ctx), zone())

      back = Repo.reload!(back)
      assert back.id == event.id
      assert back.cancelled_at == nil
      assert back.sequence > event.sequence
      assert Events.member_reminders(ctx.other, back) == [60]
      assert back.next_reminder_at == at(ctx.date, ~T[17:00:00])
      assert pushed_endpoints() == []
    end

    test "refuses what it cannot read", ctx do
      assert {:error, :invalid} =
               AppEvents.save(
                 ctx.member,
                 ctx.group,
                 "k",
                 handout(ctx, %{"reminders" => [7]}),
                 zone()
               )

      assert {:error, :invalid} =
               AppEvents.save(
                 ctx.member,
                 ctx.group,
                 "k",
                 handout(ctx, %{"point" => %{"lat" => "45"}}),
                 zone()
               )

      assert {:error, :invalid} =
               AppEvents.save(
                 ctx.member,
                 ctx.group,
                 "k",
                 handout(ctx, %{"starts_at" => "soon"}),
                 zone()
               )

      assert {:error, %Ecto.Changeset{} = changeset} =
               AppEvents.save(ctx.member, ctx.group, "k", handout(ctx, %{"title" => " "}), zone())

      assert Keyword.has_key?(changeset.errors, :title)

      assert {:error, %Ecto.Changeset{}} =
               AppEvents.save(
                 ctx.member,
                 ctx.group,
                 "k",
                 handout(ctx, %{"point" => %{"lat" => 95, "lng" => 19}}),
                 zone()
               )

      assert AppEvents.get(ctx.group, "k") == nil
    end
  end

  describe "who reaches what" do
    test "a key reaches only the app's events of its own group", ctx do
      person_made = create_event!(ctx.owner, ctx.group, event_attrs(ctx.date))
      assert person_made.app_key == nil

      other_group = group_with_members!(ctx.owner, [ctx.member])
      {:ok, here, true} = AppEvents.save(ctx.member, ctx.group, "k", handout(ctx), zone())
      {:ok, there, true} = AppEvents.save(ctx.member, other_group, "k", handout(ctx), zone())

      assert here.id != there.id
      assert AppEvents.get(ctx.group, "k").id == here.id
      assert AppEvents.cancel(ctx.member, ctx.group, "other") == {:error, :not_found}
      assert AppEvents.set_reminders(ctx.member, ctx.group, "other", [60]) == {:error, :not_found}
      assert Repo.reload!(person_made).cancelled_at == nil
    end

    test "a new event takes create_events, a change its author or manage_events", ctx do
      {:ok, _event, true} = AppEvents.save(ctx.member, ctx.group, "k", handout(ctx), zone())

      assert {:error, :not_permitted} =
               AppEvents.save(ctx.other, ctx.group, "k", handout(ctx), zone())

      assert {:error, :not_permitted} = AppEvents.cancel(ctx.other, ctx.group, "k")
      # The group's admin holds manage_events.
      assert {:ok, _event, false} =
               AppEvents.save(ctx.owner, ctx.group, "k", handout(ctx), zone())

      {:ok, _manifest} = Social.create_own_group_manifest(ctx.owner, ctx.group)

      {:ok, _role} =
        Social.set_group_role_permission(
          ctx.owner,
          ctx.group,
          "everyone",
          :create_events,
          :neutral
        )

      assert {:error, :not_permitted} =
               AppEvents.save(ctx.other, ctx.group, "new", handout(ctx), zone())

      outsider = elem(account_with_profile!("ae-outsider"), 1)

      assert {:error, :not_permitted} =
               AppEvents.set_reminders(outsider, ctx.group, "k", [60])
    end
  end

  describe "set_reminders/4" do
    test "a reminder reaches only those the app gave one, or all but those who turned it off",
         ctx do
      {:ok, trip, true} = AppEvents.save(ctx.owner, ctx.group, "trip", handout(ctx), zone())

      {:ok, deadline, true} =
        AppEvents.save(
          ctx.owner,
          ctx.group,
          "deadline",
          handout(ctx, %{"reminders" => [60], "point" => nil}),
          zone()
        )

      assert Repo.reload!(trip).next_reminder_at == nil

      :ok = AppEvents.set_reminders(ctx.member, ctx.group, "trip", [60])
      :ok = AppEvents.set_reminders(ctx.member, ctx.group, "deadline", [])

      assert Repo.reload!(trip).next_reminder_at == at(ctx.date, ~T[17:00:00])

      assert recipients(trip, ctx.date) == [ctx.member_account.id]

      assert recipients(deadline, ctx.date) ==
               Enum.sort([ctx.owner_account.id, ctx.other_account.id])

      # Back to the organizer's: none for the trip.
      :ok = AppEvents.set_reminders(ctx.member, ctx.group, "trip", nil)
      assert Events.member_reminders(ctx.member, trip) == nil
      assert Repo.reload!(trip).next_reminder_at == nil

      assert {:error, %Ecto.Changeset{}} =
               AppEvents.set_reminders(ctx.member, ctx.group, "trip", [7])
    end
  end

  test "keys" do
    assert AppEvents.valid_key?("round:12:meet")
    assert AppEvents.valid_key?(String.duplicate("a", 64))
    refute AppEvents.valid_key?(String.duplicate("a", 65))
    refute AppEvents.valid_key?("")
    refute AppEvents.valid_key?("a b")
    refute AppEvents.valid_key?(12)
  end
end
