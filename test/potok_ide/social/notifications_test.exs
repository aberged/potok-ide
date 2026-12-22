defmodule PotokIde.Social.NotificationsTest do
  use PotokIde.DataCase, async: false

  import PotokIde.AccountsFixtures
  import PotokIde.PushFixtures

  alias PotokIde.Accounts
  alias PotokIde.PushNotifications
  alias PotokIde.Social
  alias PotokIde.Social.{Group, GroupRole, Notifications, Profile, Value}

  @ana %Profile{id: 1, username: "ana"}
  @group %Group{id: 2, name: "Hall"}
  @value %Value{id: 3, content: "Bring chairs", content_format: :markdown}

  describe "payloads" do
    test "are titled with the group and written in the language of each device" do
      payload_for = Notifications.value_created(@ana, @group, @value)
      en = PushNotifications.payload_for(payload_for, "en")

      assert en.title == "Hall"
      assert en.body == "ana: Bring chairs"
      assert en.text == "Bring chairs"
      assert en.sender == "ana"
      assert en.kind == "message"
      assert en.group_id == 2
      assert en.tag == "group-2-chat"
      assert en.url == "/groups/2/values"
      assert en.icon == PotokIdeWeb.Avatars.group_badge_url(@group)
      assert en.sender_icon == PotokIdeWeb.Avatars.profile_badge_url(@ana)
      assert is_integer(en.timestamp) and is_integer(en.expires_at)

      assert PushNotifications.payload_for(payload_for, "sr").body == "ana: Bring chairs"

      assert PushNotifications.payload_for(payload_for, nil) ==
               PushNotifications.payload_for(payload_for, "sr")

      assert PushNotifications.payload_for(payload_for, "de") ==
               PushNotifications.payload_for(payload_for, "sr")

      assert PushNotifications.payload_for(payload_for, "pl") ==
               PushNotifications.payload_for(payload_for, "sr")
    end

    test "of a mention and a reply say so, under the same tag as the conversation" do
      mention =
        PushNotifications.payload_for(Notifications.value_mention(@ana, @group, @value), "sr")

      reply = PushNotifications.payload_for(Notifications.value_reply(@ana, @group, @value), "sr")

      assert mention.title == "Hall"
      assert mention.body == "ana te pominje: Bring chairs"
      assert mention.kind == "mention"
      assert reply.body == "ana ti odgovara: Bring chairs"
      assert reply.kind == "reply"
      assert reply.url == "/groups/2/values?value=3"
      assert mention.tag == reply.tag
      assert mention.tag == "group-2-chat"

      assert PushNotifications.payload_for(
               Notifications.value_mention(@ana, @group, @value),
               "en"
             ).body ==
               "ana mentioned you: Bring chairs"
    end

    test "of a direct conversation are titled with the person, who is the one writing" do
      direct = %Group{id: 7, name: "ana & bojan", is_direct: true}

      payload =
        PushNotifications.payload_for(Notifications.value_created(@ana, direct, @value), "sr")

      assert payload.title == "ana"
      assert payload.body == "Bring chairs"
      assert payload.direct == true
      assert payload.icon == PotokIdeWeb.Avatars.profile_badge_url(@ana)
    end

    test "show the words of a message, not its markdown" do
      value = %Value{id: 3, content: "**Bring** chairs", content_format: :markdown}

      payload =
        PushNotifications.payload_for(Notifications.value_created(@ana, @group, value), "en")

      assert payload.body == "ana: Bring chairs"
    end

    test "of reactions, invitations and shared profiles are translated" do
      bojan = %Profile{id: 4, username: "bojan"}

      for payload_for <- [
            Notifications.value_reaction(@ana, @group, @value, "👍"),
            Notifications.group_invitation(@ana, @group),
            Notifications.group_invitation_accepted(@group, @ana),
            Notifications.shared_profile_invitation(@ana, bojan),
            Notifications.shared_profile_invitation_accepted(bojan, @ana)
          ] do
        en = PushNotifications.payload_for(payload_for, "en")
        sr = PushNotifications.payload_for(payload_for, "sr")
        cyrl = PushNotifications.payload_for(payload_for, "sr_Cyrl")

        assert en.title <> en.body =~ "ana"
        assert sr.title <> sr.body =~ "ana"
        refute {sr.title, sr.body} == {en.title, en.body}
        refute {cyrl.title, cyrl.body} == {en.title, en.body}
        assert en.kind in ["reaction", "invitation"]
      end

      reaction = Notifications.value_reaction(@ana, @group, @value, "👍")
      assert PushNotifications.payload_for(reaction, "en").title == "Hall"
      assert PushNotifications.payload_for(reaction, "en").body == "ana: 👍 to “Bring chairs”"
      assert PushNotifications.payload_for(reaction, "sr").body == "ana: 👍 na „Bring chairs“"
    end

    test "of a request that waits say who asks, for what and why, to whoever decides" do
      join =
        Notifications.request_received(
          @group,
          @ana,
          :join,
          [],
          "Živim u ulazu A.\r\nLift ne radi."
        )

      en = PushNotifications.payload_for(join, "en")
      assert en.title == "Hall"
      assert en.body == "ana asks to join. „Živim u ulazu A. Lift ne radi.“"
      assert en.kind == "request"
      assert en.tag == "group-2-request-asked"
      assert en.url == "/requests"
      assert en.group_id == 2
      assert en.label == "Request"
      assert en.icon == PotokIdeWeb.Avatars.group_badge_url(@group)
      assert is_integer(en.timestamp) and is_integer(en.expires_at)

      assert PushNotifications.payload_for(join, "sr").body ==
               "ana traži pristup. „Živim u ulazu A. Lift ne radi.“"

      # What one wrote stays in its own letters; the sentence around it is Cyrillic.
      assert PushNotifications.payload_for(join, "sr_Cyrl").body ==
               "ana тражи приступ. „Živim u ulazu A. Lift ne radi.“"

      roles = [
        %GroupRole{key: "komsija", name: "komsija"},
        %GroupRole{key: "admin", name: "Admin"}
      ]

      ask = Notifications.request_received(@group, @ana, :roles, roles, nil)

      assert PushNotifications.payload_for(ask, "en").body ==
               "ana asks for roles. Roles: komsija, Admin."

      assert PushNotifications.payload_for(ask, "sr").body ==
               "ana traži uloge. Uloge: komsija, Administrator."

      assert PushNotifications.payload_for(ask, "sr_Cyrl").body ==
               "ana тражи улоге. Улоге: komsija, Администратор."

      # A join with roles asked and nothing said.
      joined = Notifications.request_received(@group, @ana, :join, roles, nil)

      assert PushNotifications.payload_for(joined, "sr").body ==
               "ana traži pristup. Uloge: komsija, Administrator."

      # A long note stops at the excerpt length, in quotes.
      long =
        Notifications.request_received(@group, @ana, :join, [], String.duplicate("a", 300))

      assert PushNotifications.payload_for(long, "en").body ==
               "ana asks to join. „#{String.duplicate("a", 119)}…“"
    end
  end

  describe "a thread" do
    test "is titled with its group and the thread, and shows the group's picture" do
      author = profile!("thread-author")
      group = group!(author, "Zgrada")
      {:ok, value} = Social.create_value(author, group, %{"content" => "Lift ne radi"})
      {:ok, thread} = Social.get_or_create_value_thread(author, group, value, %{"name" => "Lift"})

      payload =
        PushNotifications.payload_for(Notifications.value_created(author, thread, @value), "sr")

      assert payload.title == "Zgrada › Lift"
      assert payload.icon == PotokIdeWeb.Avatars.group_badge_url(group)
      assert payload.group_id == thread.id
    end
  end

  describe "delivery" do
    setup do
      configure_firebase()
      :ok
    end

    test "a value reaches each device of a member in that device's language" do
      author = profile!("notif-author")
      member_account = account_fixture()
      member = profile!("notif-member", member_account)
      group = group!(author, "notif-group")
      add_member!(author, group, member)

      device!(member_account, "en")
      device!(member_account, "sr_Cyrl")

      assert {:ok, _value} = Social.create_value(author, group, %{"content" => "Bring chairs"})

      messages = for _request <- 1..2, do: sent_message()
      assert Enum.map(messages, & &1.data["title"]) == ["notif-group", "notif-group"]

      # The app draws them itself, also in the background, in its channel.
      for message <- messages do
        refute Map.has_key?(message, :notification)
        assert message.data["kind"] == "message"
        assert message.data["android_channel_id"] == "potok-messages"
        assert message.data["badge"] == message.data["icon"]
        assert message.data["icon"] =~ ~r"\Ahttps?://.+/avatar/group/#{group.id}\?format=png"
        refute Map.has_key?(message.data, "expires_at")
        assert message.android.collapse_key == "group-#{group.id}-chat"
        assert message.android.ttl =~ ~r/\A\d+s\z/
      end
    end

    test "an iPhone groups a conversation's notifications and replaces the older" do
      author = profile!("ios-author")
      member_account = account_fixture()
      member = profile!("ios-member", member_account)
      group = group!(author, "ios-group")
      add_member!(author, group, member)
      device!(member_account, "sr", :ios)

      assert {:ok, _value} = Social.create_value(author, group, %{"content" => "Bring chairs"})

      message = sent_message()
      assert message.notification == %{title: "ios-group", body: "ios-author: Bring chairs"}
      assert message.apns.payload.aps."thread-id" == "group-#{group.id}"
      assert message.apns.payload.aps."mutable-content" == 1
      assert message.apns.headers["apns-collapse-id"] == "group-#{group.id}-chat"
      assert message.data["sender_icon"] =~ ~r"\Ahttps?://.+/avatar/profile/#{author.id}\?"
    end

    test "an expired payload is not sent" do
      account = account_fixture()
      device!(account, "en")

      payload =
        PushNotifications.localized(fn ->
          %{title: "Old", body: "news", expires_at: System.system_time(:second) - 1}
        end)

      assert :ok =
               PushNotifications.DeliverWorker.perform(%Oban.Job{
                 args: %{"account_ids" => [account.id], "payload" => payload}
               })

      refute_receive {:firebase_send_request, _request}
    end

    test "the test notification follows the device's language" do
      account = account_fixture()
      device!(account, nil)

      assert {:ok, _result} = Accounts.send_test_push_notification(account)
      assert sent_titles(1) == ["Potok obaveštenja su uključena"]
    end

    test "a request that waits goes to the decider's device in its language, not the asker's" do
      owner_account = account_fixture()
      owner = profile!("request-owner", owner_account)
      asker_account = account_fixture()
      asker = profile!("request-asker", asker_account)

      {:ok, group} =
        Social.create_group(owner, Social.get_root_group!(), %{
          "name" => "request-group",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => true
        })

      device!(owner_account, "en")
      device!(asker_account, "en")

      assert {:ok, _request} = Social.request_group_access(asker, group)

      message = sent_message()
      assert message.data["kind"] == "request"
      assert message.data["title"] == "request-group"
      assert message.data["body"] == "request-asker asks to join."
      assert message.data["android_channel_id"] == "potok-invitations"

      refute_receive {:firebase_send_request, _request}
    end
  end

  defp sent_titles(count) do
    for _request <- 1..count, do: sent_message().data["title"]
  end

  defp profile!(username, account \\ account_fixture()) do
    {:ok, profile} =
      Social.create_profile_for_account(account, %{
        username: username,
        profile_picture_url: nil,
        description: "",
        description_format: :markdown,
        sharing: :unique
      })

    profile
  end

  defp group!(owner, name) do
    {:ok, group} =
      Social.create_group(owner, Social.get_root_group!(), %{
        "name" => name,
        "description" => "",
        "description_format" => :markdown
      })

    group
  end

  defp add_member!(owner, group, profile) do
    {:ok, invitation} = Social.invite_profile_to_group(owner, group, profile)
    {:ok, _accepted} = Social.accept_group_invitation(invitation, profile)
    :ok
  end
end
