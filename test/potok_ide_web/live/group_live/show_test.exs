defmodule PotokIdeWeb.GroupLive.ShowTest do
  use PotokIdeWeb.ConnCase, async: true

  import Ecto.Query, only: [from: 2]
  import Phoenix.LiveViewTest
  import PotokIde.AccountsFixtures

  import PotokIde.EventsFixtures,
    only: [account_with_profile!: 1, add_member!: 3, group_with_members!: 3]

  alias PotokIde.Accounts
  alias PotokIde.Repo
  alias PotokIde.Social
  alias PotokIde.Social.Value

  describe "group page" do
    test "shows parent link only for non-root groups", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "parent-link",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      root_group = Social.get_root_group!()

      {:ok, child_group} =
        Social.create_group(profile, root_group, %{
          "name" => "child-group",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false
        })

      {:ok, root_lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{root_group.id}")

      refute has_element?(root_lv, "a", "Back to Parent Group")

      {:ok, child_lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{child_group.id}")

      # The hook goes back in history; the href is where it goes without one.
      assert has_element?(
               child_lv,
               "#group-back-link[phx-hook][href='/groups/#{root_group.id}/sub_groups'] .hero-chevron-left"
             )
    end

    test "shows values first with composer at the bottom and switches tabs", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "tabs-profile",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      root_group = Social.get_root_group!()

      {:ok, group} =
        Social.create_group(profile, root_group, %{
          "name" => "tabs-child-group",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false
        })

      {:ok, _value} =
        Social.create_value(profile, group, %{
          "content" => "tabbed value",
          "content_format" => :markdown
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/values")

      assert has_element?(lv, "#group-panel-values")
      assert has_element?(lv, "#group-value-form")
      refute has_element?(lv, "#group-tab-create-value")

      lv
      |> element("#group-members-summary")
      |> render_click()

      assert_patch(lv, ~p"/groups/#{group.id}/members")

      refute has_element?(lv, "#group-panel-values")
      assert has_element?(lv, "#group-panel-members")
    end

    test "loads the tab from the URL path", %{conn: conn} do
      owner_account = account_fixture()
      invitee_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "tab-path-owner",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, invitee_profile} =
        Social.create_profile_for_account(invitee_account, %{
          username: "tab-path-invitee",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      owner_account = Accounts.get_account!(owner_account.id)
      root_group = Social.get_root_group!()

      {:ok, group} =
        Social.create_group(owner_profile, root_group, %{
          "name" => "tab-path-group",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false
        })

      assert {:ok, invitation} =
               Social.invite_profile_to_group(owner_profile, group, invitee_profile)

      assert {:ok, _accepted_invitation} =
               Social.accept_group_invitation(invitation, invitee_profile)

      {:ok, lv, _html} =
        conn
        |> log_in_account(owner_account)
        |> live(~p"/groups/#{group.id}/members")

      assert has_element?(lv, "#group-panel-members")
      refute has_element?(lv, "#group-panel-values")
    end

    test "falls back to the configured home page for invalid tab paths", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "invalid-tab",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      root_group = Social.get_root_group!()

      {:ok, group} =
        Social.create_group(profile, root_group, %{
          "name" => "invalid-tab-group",
          "description" => "",
          "description_format" => :markdown,
          "home_page" => :description,
          "is_public" => false
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/not-a-tab")

      assert has_element?(lv, "#group-description-empty")

      # Its illustration, and the sharper one a dense screen takes, are there.
      image =
        lv |> element("#group-description-empty img") |> render() |> LazyHTML.from_fragment()

      srcset = image |> LazyHTML.attribute("srcset") |> List.first()

      paths =
        LazyHTML.attribute(image, "src") ++
          if(srcset, do: Regex.scan(~r{(/images/\S+)}, srcset, capture: :all_but_first), else: [])

      for path <- List.flatten(paths),
          do: assert(File.exists?(Path.join("priv/static", path)), "#{path} is missing")
    end

    test "opens the values tab by default when home_page is chat", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "homechat-prof",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      root_group = Social.get_root_group!()

      {:ok, group} =
        Social.create_group(profile, root_group, %{
          "name" => "home-page-chat-group",
          "description" => "",
          "description_format" => :markdown,
          "home_page" => :chat,
          "is_public" => false
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}")

      assert has_element?(lv, "#group-panel-values")
      refute has_element?(lv, "#group-panel-description")
    end

    test "opens the sub-groups tab by default when home_page is subgroups", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "homesub-prof",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      root_group = Social.get_root_group!()

      {:ok, group} =
        Social.create_group(profile, root_group, %{
          "name" => "home-page-subgroups-group",
          "description" => "",
          "description_format" => :markdown,
          "home_page" => :subgroups,
          "is_public" => false
        })

      {:ok, _child_group} =
        Social.create_group(profile, group, %{
          "name" => "nested-child-group",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}")

      assert has_element?(lv, "#group-panel-sub-groups")
      refute has_element?(lv, "#group-panel-description")
    end

    test "opens direct groups on the values tab regardless of home_page", %{conn: conn} do
      current_account = account_fixture()
      other_account = account_fixture()

      {:ok, current_profile} =
        Social.create_profile_for_account(current_account, %{
          username: "dirhome-cur",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, other_profile} =
        Social.create_profile_for_account(other_account, %{
          username: "dirhome-oth",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      current_account = Accounts.get_account!(current_account.id)

      {:ok, direct_group} =
        Social.get_or_create_direct_group(current_profile, other_profile)

      {:ok, lv, _html} =
        conn
        |> log_in_account(current_account)
        |> live(~p"/groups/#{direct_group.id}")

      assert has_element?(lv, "#group-panel-values")
      refute has_element?(lv, "#group-panel-description")
    end

    test "clicking the member avatar summary switches to the members tab", %{conn: conn} do
      owner_account = account_fixture()
      invitee_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "memsum-owner",
          profile_picture_url: "https://example.com/member-summary-owner.png",
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, invitee_profile} =
        Social.create_profile_for_account(invitee_account, %{
          username: "memsum-invitee",
          profile_picture_url: "https://example.com/member-summary-invitee.png",
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      owner_account = Accounts.get_account!(owner_account.id)
      root_group = Social.get_root_group!()

      {:ok, group} =
        Social.create_group(owner_profile, root_group, %{
          "name" => "member-summary-group",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false
        })

      assert {:ok, invitation} =
               Social.invite_profile_to_group(owner_profile, group, invitee_profile)

      assert {:ok, _accepted_invitation} =
               Social.accept_group_invitation(invitation, invitee_profile)

      {:ok, lv, _html} =
        conn
        |> log_in_account(owner_account)
        |> live(~p"/groups/#{group.id}/values")

      assert has_element?(lv, "#group-panel-values")

      lv
      |> element("#group-members-summary")
      |> render_click()

      refute has_element?(lv, "#group-panel-values")
      assert has_element?(lv, "#group-panel-members")
    end

    test "shows online presence for members viewing the group", %{conn: conn} do
      owner_account = account_fixture()
      invitee_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "presence-owner",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, invitee_profile} =
        Social.create_profile_for_account(invitee_account, %{
          username: "presence-invitee",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      owner_account = Accounts.get_account!(owner_account.id)
      invitee_account = Accounts.get_account!(invitee_account.id)
      group = create_child_group!(owner_profile, "presence-group")

      assert {:ok, invitation} =
               Social.invite_profile_to_group(owner_profile, group, invitee_profile)

      assert {:ok, _accepted_invitation} =
               Social.accept_group_invitation(invitation, invitee_profile)

      {:ok, owner_lv, _html} =
        conn
        |> log_in_account(owner_account)
        |> live(~p"/groups/#{group.id}/members")

      # Badges are always rendered; `#group-presence-style` reveals the online ones.
      assert has_element?(
               owner_lv,
               "#group-member-presence-#{owner_profile.id}.presence-p#{owner_profile.id}",
               "Online"
             )

      assert shown_online?(owner_lv, owner_profile.id)
      refute shown_online?(owner_lv, invitee_profile.id)

      {:ok, invitee_lv, _html} =
        build_conn()
        |> log_in_account(invitee_account)
        |> live(~p"/groups/#{group.id}/members")

      assert shown_online?(invitee_lv, invitee_profile.id)

      assert eventually(fn -> shown_online?(owner_lv, invitee_profile.id) end)

      assert eventually(fn ->
               online_profile_ids = Social.list_online_profile_ids_for_group(group)

               MapSet.member?(online_profile_ids, owner_profile.id) and
                 MapSet.member?(online_profile_ids, invitee_profile.id)
             end)
    end

    test "renders only the header first and loads the panel once connected", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "skeleton-own",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      group = create_child_group!(profile, "skeleton-group")
      conn = log_in_account(conn, Accounts.get_account!(account.id))

      dead =
        conn
        |> get(~p"/groups/#{group.id}/values")
        |> html_response(200)
        |> LazyHTML.from_document()

      assert Enum.count(LazyHTML.query(dead, "#group-panel-loading")) == 1
      assert Enum.empty?(LazyHTML.query(dead, "#group-panel-values"))

      {:ok, lv, _html} = live(conn, ~p"/groups/#{group.id}/values")

      refute has_element?(lv, "#group-panel-loading")
      assert has_element?(lv, "#group-panel-values")
    end

    test "does not track presence on the root page, which shows no online dots", %{conn: conn} do
      account = account_fixture()

      {:ok, _profile} =
        Social.create_profile_for_account(account, %{
          username: "presence-root",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      root_group = Social.get_root_group!()

      {:ok, lv, _html} =
        conn
        |> log_in_account(Accounts.get_account!(account.id))
        |> live(~p"/groups/#{root_group.id}")

      assert has_element?(lv, "#group-presence-style")
      assert Social.list_online_profile_ids_for_group(root_group) == MapSet.new()
    end

    test "allows the group creator to remove a member from the members tab", %{conn: conn} do
      owner_account = account_fixture()
      invitee_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "remove-ui-owner",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, invitee_profile} =
        Social.create_profile_for_account(invitee_account, %{
          username: "remove-ui-member",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      owner_account = Accounts.get_account!(owner_account.id)
      group = create_child_group!(owner_profile, "remove-ui-group")

      assert {:ok, invitation} =
               Social.invite_profile_to_group(owner_profile, group, invitee_profile)

      assert {:ok, _accepted_invitation} =
               Social.accept_group_invitation(invitation, invitee_profile)

      {:ok, lv, _html} =
        conn
        |> log_in_account(owner_account)
        |> live(~p"/groups/#{group.id}/members")

      assert has_element?(lv, "#group-remove-member-#{invitee_profile.id}")

      lv
      |> element("#group-remove-member-#{invitee_profile.id}")
      |> render_click()

      assert has_element?(lv, "#group-members-list", owner_profile.username)
      refute has_element?(lv, "#group-members-list", invitee_profile.username)
      refute Social.member_of_group?(invitee_profile, group)
    end

    test "does not show member removal controls to non-creators", %{conn: conn} do
      owner_account = account_fixture()
      member_account = account_fixture()
      invitee_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "rmui-own-2",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, member_profile} =
        Social.create_profile_for_account(member_account, %{
          username: "rmui-actor",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, invitee_profile} =
        Social.create_profile_for_account(invitee_account, %{
          username: "rmui-target",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      member_account = Accounts.get_account!(member_account.id)
      group = create_child_group!(owner_profile, "remove-ui-group-2")

      assert {:ok, member_invitation} =
               Social.invite_profile_to_group(owner_profile, group, member_profile)

      assert {:ok, _accepted_member_invitation} =
               Social.accept_group_invitation(member_invitation, member_profile)

      assert {:ok, target_invitation} =
               Social.invite_profile_to_group(owner_profile, group, invitee_profile)

      assert {:ok, _accepted_target_invitation} =
               Social.accept_group_invitation(target_invitation, invitee_profile)

      {:ok, lv, _html} =
        conn
        |> log_in_account(member_account)
        |> live(~p"/groups/#{group.id}/members")

      refute has_element?(lv, "#group-remove-member-#{invitee_profile.id}")
      refute has_element?(lv, "#group-remove-member-#{owner_profile.id}")
    end

    test "an email with no account opens one, whose invitation waits for the account",
         %{conn: conn} do
      owner_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "email-ui-own",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      owner_account = Accounts.get_account!(owner_account.id)
      group = create_child_group!(owner_profile, "email-ui-group")
      email = unique_account_email()

      {:ok, lv, _html} =
        conn
        |> log_in_account(owner_account)
        |> live(~p"/groups/#{group.id}/members")

      lv
      |> open_group_menu()
      |> element("#group-tab-invite-profile")
      |> render_click()

      lv
      |> form("#group-invite-form-0", %{"invite" => %{"identifier" => email}})
      |> render_submit()

      assert has_element?(lv, "#flash-info p", "Invitation sent to #{email}.")

      assert_received {:email, %Swoosh.Email{to: [{"", ^email}], subject: subject}}
      assert subject =~ "@email-ui-own"
      assert subject =~ group.name

      assert invited_account = Accounts.get_account_by_email(email)
      assert is_nil(invited_account.invited_by_id)
      assert is_nil(Social.get_account_default_profile(invited_account))

      {:ok, invited_profile} =
        Social.create_profile_for_account(invited_account, %{
          username: "email-ui-inv",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      assert Social.list_pending_invitations(invited_profile) == []

      assert [%{group: %{id: group_id}, inviter: %{id: inviter_id}, email: ^email}] =
               PotokIde.Social.EmailInvitations.list(invited_account)

      assert group_id == group.id
      assert inviter_id == owner_profile.id
    end

    test "a member who may not invite opens no account and sends no email", %{conn: conn} do
      {_owner_account, owner_profile} = account_with_profile!("email-perm-own")
      {member_account, member_profile} = account_with_profile!("email-perm-mem")
      group = create_child_group!(owner_profile, "email-perm-group")

      {:ok, invitation} = Social.invite_profile_to_group(owner_profile, group, member_profile)
      {:ok, _accepted} = Social.accept_group_invitation(invitation, member_profile)
      {:ok, _manifest} = Social.create_own_group_manifest(owner_profile, group)

      {:ok, _role} =
        Social.set_group_role_permission(
          owner_profile,
          group,
          "everyone",
          :invite_members,
          :neutral
        )

      email = unique_account_email()

      {:ok, lv, _html} =
        conn
        |> log_in_account(member_account)
        |> live(~p"/groups/#{group.id}/members")

      # The form is hidden from such a member, so the event comes on its own.
      render_hook(lv, "invite", %{"invite" => %{"identifier" => email}})

      assert has_element?(lv, "#flash-error")
      refute Accounts.get_account_by_email(email)
      refute_received {:email, %Swoosh.Email{to: [{"", ^email}]}}
    end

    test "invitations to new addresses share the account's limit with the invite page", %{
      conn: conn
    } do
      {owner_account, owner_profile} = account_with_profile!("email-limit-own")
      group = create_child_group!(owner_profile, "email-limit-group")

      {max, _window} = PotokIde.RateLimit.limit(:invitation_email)
      for _ <- 1..max, do: PotokIde.RateLimit.hit(:invitation_email, owner_account.id)

      email = unique_account_email()

      {:ok, lv, _html} =
        conn
        |> log_in_account(owner_account)
        |> live(~p"/groups/#{group.id}/members")

      lv |> open_group_menu() |> element("#group-tab-invite-profile") |> render_click()

      lv
      |> form("#group-invite-form-0", %{"invite" => %{"identifier" => email}})
      |> render_submit()

      assert has_element?(lv, "#flash-error p", "Too many requests in a short time.")
      refute Accounts.get_account_by_email(email)
      refute_received {:email, %Swoosh.Email{to: [{"", ^email}]}}
    end

    test "shows invite suggestions with avatars and excludes existing members and pending invitees",
         %{conn: conn} do
      owner_account = account_fixture()
      member_account = account_fixture()
      pending_account = account_fixture()
      suggested_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "sug-own",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, member_profile} =
        Social.create_profile_for_account(member_account, %{
          username: "sug-member",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, pending_profile} =
        Social.create_profile_for_account(pending_account, %{
          username: "sug-pending",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, suggested_profile} =
        Social.create_profile_for_account(suggested_account, %{
          username: "sug-pick",
          profile_picture_url: "https://example.com/suggested-profile.png",
          description: "",
          description_format: :markdown,
          sharing: :unique,
          discovery: :everyone
        })

      # A stranger found only by name stays out; someone the inviter shares
      # another group with comes in, whatever they chose.
      {:ok, hidden_profile} =
        Social.create_profile_for_account(account_fixture(), %{
          username: "sug-hidden",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, friend_profile} =
        Social.create_profile_for_account(account_fixture(), %{
          username: "sug-friend",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique,
          discovery: :shared_groups
        })

      owner_account = Accounts.get_account!(owner_account.id)
      group = create_child_group!(owner_profile, "invite-suggest-group")
      other_group = create_child_group!(owner_profile, "invite-suggest-other")

      {:ok, friend_invitation} =
        Social.invite_profile_to_group(owner_profile, other_group, friend_profile)

      {:ok, _} = Social.accept_group_invitation(friend_invitation, friend_profile)

      assert {:ok, member_invitation} =
               Social.invite_profile_to_group(owner_profile, group, member_profile)

      assert {:ok, _accepted_member_invitation} =
               Social.accept_group_invitation(member_invitation, member_profile)

      assert {:ok, _pending_invitation} =
               Social.invite_profile_to_group(owner_profile, group, pending_profile)

      {:ok, lv, _html} =
        conn
        |> log_in_account(owner_account)
        |> live(~p"/groups/#{group.id}/members")

      lv
      |> open_group_menu()
      |> element("#group-tab-invite-profile")
      |> render_click()

      lv
      |> form("#group-invite-form-0", %{"invite" => %{"identifier" => "sug"}})
      |> render_change()

      assert has_element?(lv, "#group-invite-suggestions")

      assert has_element?(
               lv,
               "#group-invite-suggestion-#{suggested_profile.id}",
               suggested_profile.username
             )

      assert has_element?(
               lv,
               "#group-invite-suggestion-#{suggested_profile.id} img[src^='/avatar/profile/#{suggested_profile.id}']"
             )

      refute has_element?(lv, "#group-invite-suggestion-#{owner_profile.id}")
      refute has_element?(lv, "#group-invite-suggestion-#{member_profile.id}")
      refute has_element?(lv, "#group-invite-suggestion-#{pending_profile.id}")
      assert has_element?(lv, "#group-invite-suggestion-#{friend_profile.id}")
      refute has_element?(lv, "#group-invite-suggestion-#{hidden_profile.id}")
    end

    test "selecting an invite suggestion fills the invite input", %{conn: conn} do
      owner_account = account_fixture()
      suggested_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "sel-own",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, suggested_profile} =
        Social.create_profile_for_account(suggested_account, %{
          username: "sel-pick",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique,
          discovery: :everyone
        })

      owner_account = Accounts.get_account!(owner_account.id)
      group = create_child_group!(owner_profile, "invite-select-group")

      {:ok, lv, _html} =
        conn
        |> log_in_account(owner_account)
        |> live(~p"/groups/#{group.id}/members")

      lv
      |> open_group_menu()
      |> element("#group-tab-invite-profile")
      |> render_click()

      lv
      |> form("#group-invite-form-0", %{"invite" => %{"identifier" => "sel"}})
      |> render_change()

      lv
      |> element("#group-invite-suggestion-#{suggested_profile.id}")
      |> render_click()

      assert has_element?(lv, "#group-invite-identifier-0[value='#{suggested_profile.username}']")
      refute has_element?(lv, "#group-invite-suggestions")
    end

    test "the answer to an email is the same whoever is behind it", %{conn: conn} do
      {owner_account, owner_profile} = account_with_profile!("email-own-now")
      {with_profile, invitee_profile} = account_with_profile!("email-now-inv")
      without_profile = account_fixture()
      group = create_child_group!(owner_profile, "email-now-group")

      answers =
        for email <- [with_profile.email, without_profile.email, unique_account_email()] do
          {:ok, lv, _html} =
            conn
            |> log_in_account(owner_account)
            |> live(~p"/groups/#{group.id}/invite_profile")

          lv
          |> form("#group-invite-form-0", %{"invite" => %{"identifier" => email}})
          |> render_submit()

          lv |> element("#flash-info p") |> render() |> String.replace(email, "EMAIL")
        end

      assert [answer, answer, answer] = answers

      # Nothing names the profile, and no conversation opens with it.
      assert Social.list_pending_invitations(invitee_profile) == []

      assert Social.get_root_group!()
             |> Social.list_child_groups()
             |> Enum.filter(& &1.is_direct) == []
    end

    test "updates value avatars with creator presence in realtime", %{conn: conn} do
      owner_account = account_fixture()
      invitee_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "valpres-own",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, invitee_profile} =
        Social.create_profile_for_account(invitee_account, %{
          username: "valpres-inv",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      owner_account = Accounts.get_account!(owner_account.id)
      invitee_account = Accounts.get_account!(invitee_account.id)
      group = create_child_group!(owner_profile, "value-presence-group")

      assert {:ok, invitation} =
               Social.invite_profile_to_group(owner_profile, group, invitee_profile)

      assert {:ok, _accepted_invitation} =
               Social.accept_group_invitation(invitation, invitee_profile)

      {:ok, invitee_value} =
        Social.create_value(invitee_profile, group, %{
          "content" => "invitee value",
          "content_format" => :markdown
        })

      {:ok, owner_lv, _html} =
        conn
        |> log_in_account(owner_account)
        |> live(~p"/groups/#{group.id}/values")

      assert has_element?(
               owner_lv,
               "#value-creator-presence-#{invitee_value.id}.presence-p#{invitee_profile.id}"
             )

      refute shown_online?(owner_lv, invitee_profile.id)

      {:ok, invitee_lv, _html} =
        build_conn()
        |> log_in_account(invitee_account)
        |> live(~p"/groups/#{group.id}/values")

      assert shown_online?(invitee_lv, invitee_profile.id)

      assert eventually(fn -> shown_online?(owner_lv, invitee_profile.id) end)
    end

    test "shows only sub-groups where current profile is a member", %{conn: conn} do
      account = account_fixture()
      other_account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "subgrp-mem",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, other_profile} =
        Social.create_profile_for_account(other_account, %{
          username: "subgrp-oth",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      root_group = Social.get_root_group!()

      {:ok, _visible_child_group} =
        Social.create_group(profile, root_group, %{
          "name" => "member-child-group",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false
        })

      {:ok, _hidden_child_group} =
        Social.create_group(other_profile, root_group, %{
          "name" => "other-child-group",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{root_group.id}")

      lv
      |> open_group_menu()
      |> element("#group-tab-sub-groups")
      |> render_click()

      assert has_element?(lv, "#group-panel-sub-groups a", "member-child-group")
      refute has_element?(lv, "#group-panel-sub-groups a", "other-child-group")
    end

    test "shows direct and other sub-group tabs on root and filters each list", %{conn: conn} do
      account = account_fixture()
      other_account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "root-tabs-owner",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, other_profile} =
        Social.create_profile_for_account(other_account, %{
          username: "root-tabs-other",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      root_group = Social.get_root_group!()

      {:ok, other_child_group} =
        Social.create_group(profile, root_group, %{
          "name" => "root-other-sub-group",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false
        })

      assert {:ok, invitation} =
               Social.invite_profile_to_group(profile, other_child_group, other_profile)

      assert {:ok, _accepted_invitation} =
               Social.accept_group_invitation(invitation, other_profile)

      {:ok, direct_group} = Social.get_or_create_direct_group(profile, other_profile)

      assert {:ok, _other_unread_value} =
               Social.create_value(other_profile, other_child_group, %{
                 "content" => "other subgroup unread",
                 "content_format" => :markdown
               })

      assert {:ok, _direct_unread_value} =
               Social.create_value(other_profile, direct_group, %{
                 "content" => "direct subgroup unread",
                 "content_format" => :markdown
               })

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{root_group.id}")

      # Only icons: the names are for screen readers and the tooltip.
      assert has_element?(lv, "#group-sub-groups-kind-direct[aria-label='Conversations']")
      assert has_element?(lv, "#group-sub-groups-kind-other[aria-label='Groups']")
      refute has_element?(lv, "#group-sub-groups-kind-direct", "Conversations")
      refute has_element?(lv, "#group-sub-groups-kind-other", "Groups")
      assert has_element?(lv, "#group-sub-groups-kind-direct-unread-badge", "1")
      assert has_element?(lv, "#group-sub-groups-kind-other-unread-badge", "1")

      assert has_element?(lv, "#group-children-list", "root-other-sub-group")
      refute has_element?(lv, "#group-children-list", direct_group.name)

      lv
      |> element("#group-sub-groups-kind-direct")
      |> render_click()

      assert_patch(lv, ~p"/groups/#{root_group.id}/sub_groups?sub_groups_kind=direct")

      assert has_element?(lv, "#group-children-list", other_profile.username)
      refute has_element?(lv, "#group-children-list", "root-other-sub-group")
    end

    test "does not show sub-groups kind tabs on non-root groups", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "nonroot-own",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      root_group = Social.get_root_group!()

      {:ok, parent_group} =
        Social.create_group(profile, root_group, %{
          "name" => "nonroot-tabs-parent",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false
        })

      {:ok, _child_group} =
        Social.create_group(profile, parent_group, %{
          "name" => "nonroot-tabs-child",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{parent_group.id}/sub_groups")

      refute has_element?(lv, "#group-sub-groups-kind-tabs")
      refute has_element?(lv, "#group-sub-groups-kind-direct")
      refute has_element?(lv, "#group-sub-groups-kind-other")
      assert has_element?(lv, "#group-children-list", "nonroot-tabs-child")
    end

    test "shows the current group path in the sub-groups tab", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "group-path",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      root_group = Social.get_root_group!()

      {:ok, parent_group} =
        Social.create_group(profile, root_group, %{
          "name" => "path-parent-group",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false
        })

      {:ok, current_group} =
        Social.create_group(profile, parent_group, %{
          "name" => "path-current-group",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{current_group.id}/sub_groups")

      assert has_element?(
               lv,
               "#group-path a[href='#{~p"/groups/#{root_group.id}/sub_groups"}'] .hero-home"
             )

      assert has_element?(
               lv,
               "#group-path a[href='#{~p"/groups/#{parent_group.id}/sub_groups"}']",
               "path-parent-group"
             )

      assert has_element?(lv, "#group-path span", "path-current-group")

      lv |> element("#group-values-summary") |> render_click()

      assert has_element?(
               lv,
               "#group-header #group-path a[href='#{~p"/groups/#{parent_group.id}/sub_groups"}']",
               "path-parent-group"
             )

      assert has_element?(lv, "#group-header #group-path span", "path-current-group")

      # In the root group itself (its overview has no path), the house leads
      # to the overview of every group.
      {:ok, lv, _html} =
        build_conn() |> log_in_account(account) |> live(~p"/groups/#{root_group.id}/calendar")

      assert has_element?(
               lv,
               "#group-path a[href='#{~p"/groups/#{root_group.id}/sub_groups"}'][aria-current='page'] .hero-home"
             )

      refute has_element?(lv, "#group-path span", "/")
    end

    test "an empty description leads those who may write it to its editor", %{conn: conn} do
      account = account_fixture()
      member_account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "desc-owner",
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, member} =
        Social.create_profile_for_account(member_account, %{
          username: "desc-member",
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      group = create_child_group!(profile, "desc-group")
      {:ok, invitation} = Social.invite_profile_to_group(profile, group, member)
      {:ok, _member} = Social.accept_group_invitation(invitation, member)

      {:ok, lv, _html} =
        conn
        |> log_in_account(Accounts.get_account!(account.id))
        |> live(~p"/groups/#{group.id}/group_home")

      lv |> element("#group-description-add") |> render_click()
      assert_patch(lv, ~p"/groups/#{group.id}/edit_group")
      assert has_element?(lv, ~s(#group-edit-tab-description[aria-selected="true"]))

      {:ok, member_lv, _html} =
        build_conn()
        |> log_in_account(Accounts.get_account!(member_account.id))
        |> live(~p"/groups/#{group.id}/group_home")

      assert has_element?(member_lv, "#group-description-empty")
      refute has_element?(member_lv, "#group-description-add")
    end

    test "a direct conversation has no sub-groups to open", %{conn: conn} do
      account = account_fixture()
      other_account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "tabsdir-mine",
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, other_profile} =
        Social.create_profile_for_account(other_account, %{
          username: "tabsdir-oth",
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, direct_group} = Social.get_or_create_direct_group(profile, other_profile)
      account = Accounts.get_account!(account.id)

      {:ok, lv, _html} =
        conn |> log_in_account(account) |> live(~p"/groups/#{direct_group.id}/values")

      assert has_element?(lv, "#group-tabs #group-values-summary")
      assert has_element?(lv, "#group-tabs #group-files-summary")
      assert has_element?(lv, "#group-tabs #group-members-summary")
      refute has_element?(lv, "#group-subgroups-summary")
      refute has_element?(open_group_menu(lv), "#group-tab-sub-groups")
    end

    test "the sections of a group lead to its tabs and the menu holds the rest", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "tabs-owner",
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      group = create_child_group!(profile, "tabs-group")
      account = Accounts.get_account!(account.id)

      {:ok, lv, _html} = conn |> log_in_account(account) |> live(~p"/groups/#{group.id}/values")

      assert has_element?(lv, ~s(#group-values-summary[aria-current="true"]))

      for id <- ~w(values files calendar subgroups members) do
        assert has_element?(lv, "#group-tabs #group-#{id}-summary")
      end

      # The bar and the menu do not repeat each other.
      open_group_menu(lv)
      refute has_element?(lv, "#group-actions-menu-container #group-tab-files")
      refute has_element?(lv, "#group-actions-menu-container #group-tab-members")
      assert has_element?(lv, "#group-actions-menu-container #group-tab-group-home")
      assert has_element?(lv, "#group-actions-menu-container #group-tab-edit-group", "Edit group")

      lv |> element("#group-members-summary") |> render_click()
      assert_patch(lv, ~p"/groups/#{group.id}/members")

      lv |> element("#group-members-invite") |> render_click()
      assert_patch(lv, ~p"/groups/#{group.id}/invite_profile")
      assert has_element?(lv, "#group-panel-invite-profile")
    end

    test "the menu is drawn when its button is first pressed, and stays", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "lazy-menu-owner",
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      group = create_child_group!(profile, "lazy-menu-group")
      account = Accounts.get_account!(account.id)

      {:ok, lv, _html} = conn |> log_in_account(account) |> live(~p"/groups/#{group.id}/values")

      assert has_element?(lv, "#group-actions-menu-container #group-actions-menu-loading")
      refute has_element?(lv, "#group-actions-menu-container #group-tab-group-home")

      lv |> element("#group-actions-menu[phx-focus='group_menu_open']") |> render_focus()

      assert has_element?(lv, "#group-actions-menu-container #group-tab-group-home")
      refute has_element?(lv, "#group-actions-menu-loading")
      # Opened once, it asks no more.
      refute has_element?(lv, "#group-actions-menu[phx-focus]")

      lv |> element("#group-members-summary") |> render_click()
      assert has_element?(lv, "#group-actions-menu-container #group-tab-group-home")
    end

    test "the menu marks the tab on screen and no other", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "menu-owner",
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      group = create_child_group!(profile, "menu-group")
      account = Accounts.get_account!(account.id)

      {:ok, lv, _html} = conn |> log_in_account(account) |> live(~p"/groups/#{group.id}/values")

      # A tab of the bar is on screen: the menu has nothing to mark.
      refute has_element?(lv, "#group-actions-menu-container [aria-current]")

      lv |> open_group_menu() |> element("#group-tab-roles") |> render_click()
      assert_patch(lv, ~p"/groups/#{group.id}/roles")

      assert has_element?(lv, ~s(#group-tab-roles[aria-current="true"]))
      refute has_element?(lv, "#group-tab-group-home[aria-current]")
      refute has_element?(lv, "#group-tab-edit-group[aria-current]")
    end

    test "the root keeps its shortcuts instead of the sections", %{conn: conn} do
      account = account_fixture()

      {:ok, _profile} =
        Social.create_profile_for_account(account, %{
          username: "tabs-root",
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      root_group = Social.get_root_group!()

      {:ok, lv, _html} = conn |> log_in_account(account) |> live(~p"/groups/#{root_group.id}")

      refute has_element?(lv, "#group-tabs")
      assert has_element?(lv, "#group-sub-groups-kind-tabs")
      assert has_element?(lv, "#group-calendar-summary")
    end

    test "shows the other member username for direct groups in the current group path", %{
      conn: conn
    } do
      current_account = account_fixture()
      other_account = account_fixture()

      {:ok, current_profile} =
        Social.create_profile_for_account(current_account, %{
          username: "dirpath-cur",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, other_profile} =
        Social.create_profile_for_account(other_account, %{
          username: "dirpath-oth",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, direct_group} = Social.get_or_create_direct_group(current_profile, other_profile)
      current_account = Accounts.get_account!(current_account.id)

      {:ok, lv, _html} =
        conn
        |> log_in_account(current_account)
        |> live(~p"/groups/#{direct_group.id}/members")

      assert has_element?(lv, "#group-path span", "dirpath-oth")
      refute has_element?(lv, "#group-path span", direct_group.name)
    end

    test "paginates sub-groups with streams", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "subgrp-page",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      root_group = Social.get_root_group!()

      Enum.each(1..21, fn idx ->
        {:ok, _group} =
          Social.create_group(profile, root_group, %{
            "name" => "paged-child-#{pad_2(idx)}",
            "description" => "",
            "description_format" => :markdown,
            "is_public" => false
          })
      end)

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{root_group.id}")

      assert has_element?(lv, "#group-children-load-more")
      refute has_element?(lv, "#group-children-list", "paged-child-01")
      assert has_element?(lv, "#group-children-list", "paged-child-02")
      assert has_element?(lv, "#group-children-list", "paged-child-21")

      lv
      |> element("#group-children-load-more")
      |> render_click()

      assert has_element?(lv, "#group-children-list", "paged-child-01")
      refute has_element?(lv, "#group-children-load-more")
    end

    test "filters sub-groups by search query", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "subgrp-search",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      root_group = Social.get_root_group!()

      {:ok, _group} =
        Social.create_group(profile, root_group, %{
          "name" => "alpha-children-team",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false
        })

      {:ok, _group} =
        Social.create_group(profile, root_group, %{
          "name" => "beta-children-team",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{root_group.id}")

      assert has_element?(lv, "#group-children-list", "alpha-children-team")
      assert has_element?(lv, "#group-children-list", "beta-children-team")

      lv
      |> form("#group-children-search-form", %{"children_search" => %{"q" => "beta"}})
      |> render_change()

      assert has_element?(lv, "#group-children-list li")
      refute has_element?(lv, "#group-children-list", "alpha-children-team")
      assert has_element?(lv, ".bg-yellow-300", "beta")

      lv
      |> form("#group-children-search-form", %{"children_search" => %{"q" => "no-match"}})
      |> render_change()

      assert has_element?(lv, "#group-children-empty", "No sub-groups match your search.")
    end

    test "renders pending join request badges for manageable sub-groups", %{conn: conn} do
      owner_account = account_fixture()
      requester_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "subbadge-own",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, requester_profile} =
        Social.create_profile_for_account(requester_account, %{
          username: "subbadge-req",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      owner_account = Accounts.get_account!(owner_account.id)
      root_group = Social.get_root_group!()

      {:ok, public_child_group} =
        Social.create_group(owner_profile, root_group, %{
          "name" => "subgroup-join-badge-child",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => true,
          "has_public_chat" => false
        })

      assert {:ok, _request} = Social.request_group_access(requester_profile, public_child_group)

      {:ok, lv, _html} =
        conn
        |> log_in_account(owner_account)
        |> live(~p"/groups/#{root_group.id}")

      assert has_element?(lv, "#group-pending-join-requests-badge-#{public_child_group.id}", "1")
    end

    test "sub-groups list marks the kind of each group next to the avatar", %{conn: conn} do
      owner_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "appbadge-own",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      owner_account = Accounts.get_account!(owner_account.id)
      root_group = Social.get_root_group!()

      {:ok, app_group} =
        Social.create_group(owner_profile, root_group, %{
          "name" => "subgroup-app-badge-app",
          "description" => "",
          "description_format" => :html,
          "is_public" => true,
          "has_public_chat" => false,
          "uses_api" => true
        })

      {:ok, plain_group} =
        Social.create_group(owner_profile, root_group, %{
          "name" => "subgroup-app-badge-plain",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => true,
          "has_public_chat" => false
        })

      {:ok, %{group: feed_group}} =
        Social.create_group_from_preset(owner_profile, root_group, "feed", %{
          "name" => "subgroup-kind-feed",
          "is_public" => "true"
        })

      {:ok, %{group: chat_group}} =
        Social.create_group_from_preset(owner_profile, root_group, "chat", %{
          "name" => "subgroup-kind-chat"
        })

      # A chat that later got an app is marked as an app.
      {:ok, %{group: chat_app_group}} =
        Social.create_group_from_preset(owner_profile, root_group, "chat", %{
          "name" => "subgroup-kind-chat-app"
        })

      {:ok, chat_app_group} =
        Social.update_group(owner_profile, chat_app_group, %{"uses_api" => "true"})

      {:ok, lv, _html} =
        conn
        |> log_in_account(owner_account)
        |> live(~p"/groups/#{root_group.id}")

      assert has_element?(lv, "#group-kind-mark-#{app_group.id}[data-kind=app]")
      assert has_element?(lv, "#group-kind-mark-#{app_group.id} .hero-puzzle-piece-micro")
      refute has_element?(lv, "#group-kind-mark-#{plain_group.id}")

      assert has_element?(lv, "#group-kind-mark-#{feed_group.id}[data-kind=feed]")
      assert has_element?(lv, "#group-kind-mark-#{feed_group.id} .hero-newspaper-micro")
      assert has_element?(lv, "#group-kind-mark-#{chat_group.id}[data-kind=chat]")

      assert has_element?(
               lv,
               "#group-kind-mark-#{chat_group.id} .hero-chat-bubble-left-right-micro"
             )

      assert has_element?(lv, "#group-kind-mark-#{chat_app_group.id}[data-kind=app]")

      # Public groups are marked with a globe.
      assert has_element?(lv, ".hero-globe-alt-micro")
    end

    test "renders group pictures in header and sub-group list", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "grppic-mem",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      root_group = Social.get_root_group!()

      {:ok, child_group} =
        Social.create_group(profile, root_group, %{
          "name" => "pictured-child-group",
          "group_picture_url" => "https://example.com/group-avatar.png",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false
        })

      {:ok, root_lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{root_group.id}")

      root_lv
      |> open_group_menu()
      |> element("#group-tab-sub-groups")
      |> render_click()

      assert has_element?(
               root_lv,
               "#group-panel-sub-groups img[src^='/avatar/group/#{child_group.id}']"
             )

      {:ok, child_lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{child_group.id}")

      assert has_element?(
               child_lv,
               "img[src^='/avatar/group/#{child_group.id}'][alt='pictured-child-group']"
             )

      # The avatar route never follows an external picture: it draws initials,
      # even by the signed address of a private group.
      conn = get(conn, PotokIdeWeb.Avatars.group_avatar_url(child_group))
      assert response(conn, 200) =~ "<svg"
      assert get_resp_header(conn, "location") == []
    end

    test "renders values in chronological order with newest at the bottom", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "chronology",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      group = create_child_group!(profile, "chronology-group")

      {:ok, _older_value} =
        Social.create_value(profile, group, %{
          "content" => "older value",
          "content_format" => :markdown
        })

      {:ok, _newer_value} =
        Social.create_value(profile, group, %{
          "content" => "newer value",
          "content_format" => :markdown
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/values")

      html = render(lv)

      assert elem(:binary.match(html, "older value"), 0) <
               elem(:binary.match(html, "newer value"), 0)

      assert has_element?(lv, "#group-value-form")
    end

    test "paginates values with streams from the latest page", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "valpage-prof",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      group = create_child_group!(profile, "value-pagination-group")

      Enum.each(1..21, fn idx ->
        {:ok, _value} =
          Social.create_value(profile, group, %{
            "content" => "paged value #{pad_2(idx)}",
            "content_format" => :markdown
          })
      end)

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/values")

      assert has_element?(lv, "#group-values-load-more")
      refute has_element?(lv, "#group-values-list", "paged value 01")
      assert has_element?(lv, "#group-values-list", "paged value 02")
      assert has_element?(lv, "#group-values-list", "paged value 21")

      lv
      |> element("#group-values-load-more")
      |> render_click()

      assert has_element?(lv, "#group-values-list", "paged value 01")
      assert has_element?(lv, "#group-values-list", "paged value 21")
      refute has_element?(lv, "#group-values-load-more")
    end

    test "loads value parent options when create-group tab is opened", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "creopt-prof",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      group = create_child_group!(profile, "create-group-options")

      {:ok, _value} =
        Social.create_value(profile, group, %{
          "content" => "parent option value",
          "content_format" => :markdown
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/create_group")

      assert has_element?(lv, "#group-panel-create-group")
      assert has_element?(lv, "#group_group_picture_url-picker")

      assert has_element?(
               lv,
               "#group_group_picture_url-picker input[type='file'][accept='image/*']"
             )

      assert has_element?(lv, "input[name='group[is_public]'][type='hidden']")
      assert has_element?(lv, "input[name='group[is_public]'][type='checkbox']")
      # "Root public" is folded into "Public", as on the edit tab.
      assert has_element?(lv, "input[name='group[is_root_public]'][type='hidden'][value='false']")
      refute has_element?(lv, "input[name='group[is_root_public]'][type='checkbox']")
    end

    test "create sub-group shows one card at a time, with its actions in reach", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "create-cards",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      group = create_child_group!(profile, "create-cards-parent")

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/create_group")

      cards = [
        basics: "group-create-basics",
        access: "group-create-access",
        home: "group-create-home",
        description: "group-create-description"
      ]

      for {key, id} <- cards do
        assert has_element?(lv, "#group-create-tab-#{key}[aria-controls='#{id}']")

        if key == :basics,
          do: assert(has_element?(lv, "##{id}:not(.hidden)")),
          else: assert(has_element?(lv, "##{id}.hidden"))
      end

      assert has_element?(lv, "#group-create-bar #group-create-submit[form='group-create-form']")
      # The browser cannot point at a required field in a hidden card.
      assert has_element?(lv, "#group-create-form[novalidate]")
      assert has_element?(lv, "#group-create-description textarea[name='group[description]']")

      lv |> element("#group-create-tab-description") |> render_click()
      assert has_element?(lv, "#group-create-description:not(.hidden)")
      assert has_element?(lv, "#group-create-basics.hidden")

      # An empty name opens "Basics" again.
      lv |> form("#group-create-form", group: %{name: ""}) |> render_submit()
      assert has_element?(lv, "#group-create-basics:not(.hidden)")

      # Fields of several cards are sent together.
      lv |> form("#group-create-form", group: %{name: "made-in-cards"}) |> render_change()
      lv |> element("#group-create-tab-description") |> render_click()

      lv
      |> form("#group-create-form", group: %{description: "Hello", is_public: "true"})
      |> render_submit()

      created =
        group
        |> Social.list_child_groups_for_profile(profile, limit: 20)
        |> Enum.find(&(&1.name == "made-in-cards"))

      assert created.description == "Hello"
      assert created.is_public
      refute created.is_root_public
    end

    test "edit group shows one card at a time, with a save bar for unsaved changes", %{
      conn: conn
    } do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "edit-sections",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      group = create_child_group!(profile, "edit-sections-group")
      {:ok, group} = Social.update_group(profile, group, %{"is_root_public" => "true"})
      {:ok, alt} = Social.create_alt_description(profile, group, %{"name" => "Poll"})

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/edit_group")

      cards = [
        basics: "group-edit-basics",
        access: "group-edit-access",
        home: "group-edit-home",
        description: "group-edit-description",
        alt_descriptions: "group-alt-descriptions",
        location: "group-edit-location",
        danger: "group-edit-danger"
      ]

      # "Basics" is on screen first; every other card is there, hidden.
      for {key, id} <- cards do
        assert has_element?(lv, "#group-edit-tab-#{key}[aria-controls='#{id}']")

        if key == :basics,
          do: assert(has_element?(lv, "##{id}:not(.hidden)")),
          else: assert(has_element?(lv, "##{id}.hidden"))
      end

      assert has_element?(lv, "#group-edit-tab-basics[aria-selected='true']")
      assert has_element?(lv, "#group-edit-form[novalidate]")

      lv |> element("#group-edit-tab-danger") |> render_click()
      assert has_element?(lv, "#group-edit-danger:not(.hidden)")
      assert has_element?(lv, "#group-edit-basics.hidden")
      assert has_element?(lv, "#group-edit-tab-danger[aria-selected='true']")

      # "Root public" is folded into "Public"; the app switch sits with the description.
      refute has_element?(lv, "input[name='group[is_root_public]'][type='checkbox']")

      assert has_element?(
               lv,
               "#group-edit-access input[name='group[is_public]'][type='checkbox']"
             )

      assert has_element?(
               lv,
               "#group-edit-description input[name='group[uses_api]'][type='checkbox']"
             )

      assert has_element?(lv, "#group-edit-danger #group-delete-button")
      assert has_element?(lv, "#group-edit-danger #group-delete-data-values-button")
      refute has_element?(lv, "#group-edit-save-bar")

      lv |> form("#group-edit-form", group: %{name: "renamed"}) |> render_change()
      assert has_element?(lv, "#group-edit-save-bar #group-edit-save[form='group-edit-form']")

      lv |> element("#group-edit-discard") |> render_click()
      refute has_element?(lv, "#group-edit-save-bar")

      assert has_element?(
               lv,
               "#group-edit-form input[name='group[name]'][value='edit-sections-group']"
             )

      # An edit survives a switch to another card: the hidden cards still post.
      lv |> element("#group-edit-tab-basics") |> render_click()
      lv |> form("#group-edit-form", group: %{name: "renamed"}) |> render_change()
      lv |> element("#group-edit-tab-description") |> render_click()
      lv |> form("#group-edit-form", group: %{description_name: "About"}) |> render_submit()

      saved = Social.get_group!(group.id)
      assert saved.name == "renamed"
      assert saved.description_name == "About"
      refute saved.is_root_public
      assert saved.is_public
      refute has_element?(lv, "#group-edit-save-bar")

      # A cleared name is no change to save, but the bar still shows for it.
      lv |> form("#group-edit-form", group: %{name: ""}) |> render_change()
      assert has_element?(lv, "#group-edit-save-bar")

      # A save that fails opens the card with the error.
      lv |> form("#group-edit-form", group: %{name: ""}) |> render_submit()
      assert has_element?(lv, "#group-edit-basics:not(.hidden)")
      assert has_element?(lv, "#group-edit-description.hidden")

      # An edited alternative description opens under its own row.
      lv |> element("#alt-description-#{alt.id}-edit") |> render_click()
      assert has_element?(lv, "#alt-description-#{alt.id} #alt-description-form")
    end

    test "a cleared picture stays cleared after saving", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "edit-pic-owner",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      group = create_child_group!(profile, "edit-picture-group")

      {:ok, group} =
        Social.update_group(profile, group, %{
          "group_picture_url" => "data:image/png;base64,QUJD"
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(Accounts.get_account!(account.id))
        |> live(~p"/groups/#{group.id}/edit_group")

      assert has_element?(lv, "#group_group_picture_url[value='data:image/png;base64,QUJD']")

      lv |> form("#group-edit-form", group: %{group_picture_url: ""}) |> render_change()
      assert has_element?(lv, "#group-edit-save-bar")

      lv |> form("#group-edit-form", group: %{group_picture_url: ""}) |> render_submit()

      assert Social.load_picture(Social.get_group!(group.id)).group_picture_url == nil
      refute has_element?(lv, "#group-edit-save-bar")
      refute has_element?(lv, "#group_group_picture_url[value]:not([value=''])")
    end

    test "shows edit group only to members and persists edits", %{conn: conn} do
      owner_account = account_fixture()
      viewer_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "edit-group-owner",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, viewer_profile} =
        Social.create_profile_for_account(viewer_account, %{
          username: "editgrp-view",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      owner_account = Accounts.get_account!(owner_account.id)
      viewer_account = Accounts.get_account!(viewer_account.id)
      root_group = Social.get_root_group!()

      {:ok, group} =
        Social.create_group(owner_profile, root_group, %{
          "name" => "editable-group",
          "description" => "before",
          "description_format" => :markdown,
          "is_public" => true,
          "has_public_chat" => false
        })

      assert {:ok, invitation} =
               Social.invite_profile_to_group(owner_profile, group, viewer_profile)

      assert {:ok, _accepted_invitation} =
               Social.accept_group_invitation(invitation, viewer_profile)

      {:ok, owner_lv, _html} =
        conn
        |> log_in_account(owner_account)
        |> live(~p"/groups/#{group.id}/edit_group")

      group_picture_url = "data:image/png;base64," <> String.duplicate("a", 25_000)

      assert has_element?(open_group_menu(owner_lv), "#group-tab-edit-group")
      assert has_element?(owner_lv, "#group-panel-edit-group")
      assert has_element?(owner_lv, "#group-edit-header h1", "Edit group")
      assert has_element?(owner_lv, "#group_group_picture_url-picker")
      assert has_element?(owner_lv, "#group-delete-data-values-button")

      assert has_element?(
               owner_lv,
               "#group_group_picture_url-picker input[type='file'][accept='image/*']"
             )

      owner_lv
      |> form("#group-edit-form", %{
        "group" => %{
          "name" => "edited-group",
          "description" => "after",
          "group_picture_url" => group_picture_url,
          "home_page" => "chat",
          "is_public" => "true",
          "uses_api" => "true"
        }
      })
      |> render_submit()

      updated_group = Social.load_picture(Social.get_group!(group.id))

      assert updated_group.name == "edited-group"
      assert updated_group.description == "after"
      assert updated_group.group_picture_url == group_picture_url
      assert updated_group.home_page == :chat
      assert updated_group.uses_api
      refute updated_group.has_public_chat

      # The path is loaded once, but a rename of the group itself reloads it.
      assert has_element?(owner_lv, "#group-path span", "edited-group")

      {:ok, viewer_lv, _html} =
        conn
        |> log_in_account(viewer_account)
        |> live(~p"/groups/#{group.id}/edit_group")

      refute has_element?(open_group_menu(viewer_lv), "#group-tab-edit-group")
      refute has_element?(viewer_lv, "#group-panel-edit-group")
      refute has_element?(viewer_lv, "#group-edit-form")
      refute has_element?(viewer_lv, "#group-delete-data-values-button")
      assert has_element?(viewer_lv, "#group-panel-values")
    end

    test "shows root public status and allows enabling it in the create-group form", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "pubchat-prof",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      root_group = Social.get_root_group!()

      {:ok, existing_group} =
        Social.create_group(profile, root_group, %{
          "name" => "root-public-existing-group",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false,
          "is_root_public" => true
        })

      {:ok, existing_lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{existing_group.id}")

      assert render(existing_lv) =~ "root-public-existing-group"

      {:ok, create_lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{root_group.id}/create_group")

      create_lv
      |> form("#group-create-form", %{
        "group" => %{
          "name" => "created-with-public-chat",
          "description" => "",
          "group_picture_url" => "",
          "home_page" => "subgroups",
          "is_public" => "true",
          "uses_api" => "true"
        }
      })
      |> render_submit()

      created_group =
        root_group
        |> Social.list_child_groups_for_profile(profile, limit: 20)
        |> Enum.find(&(&1.name == "created-with-public-chat"))

      assert created_group
      # The form leaves "Root public" off; "Public" alone decides.
      refute created_group.is_root_public
      assert created_group.is_public
      assert created_group.home_page == :subgroups
      assert created_group.uses_api
    end

    test "shows group description to non-members on the values tab", %{conn: conn} do
      owner_account = account_fixture()
      viewer_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "descr-owner",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, _viewer_profile} =
        Social.create_profile_for_account(viewer_account, %{
          username: "descr-view",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      viewer_account = Accounts.get_account!(viewer_account.id)
      root_group = Social.get_root_group!()

      {:ok, group} =
        Social.create_group(owner_profile, root_group, %{
          "name" => "description-group",
          "description" => "# Welcome\n\nThis is a **public** group.",
          "description_format" => :markdown,
          "is_public" => true,
          "has_public_chat" => false
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(viewer_account)
        |> live(~p"/groups/#{group.id}")

      refute has_element?(lv, "#group-panel-values")
      assert has_element?(lv, "#group-panel-description")
      assert render(lv) =~ "Welcome"
      assert render(lv) =~ "<strong>public</strong>"
    end

    test "sanitizes html descriptions when uses_api is false", %{conn: conn} do
      owner_account = account_fixture()
      viewer_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "html-desc-owner",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, _viewer_profile} =
        Social.create_profile_for_account(viewer_account, %{
          username: "html-desc-viewer",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      viewer_account = Accounts.get_account!(viewer_account.id)
      root_group = Social.get_root_group!()

      {:ok, group} =
        Social.create_group(owner_profile, root_group, %{
          "name" => "sanitized-html-description-group",
          "description" =>
            ~s|<p><a href="javascript:alert('boom')" onclick="alert('boom')">unsafe link</a></p><script>alert('boom')</script>|,
          "description_format" => :html,
          "is_public" => true,
          "uses_api" => false
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(viewer_account)
        |> live(~p"/groups/#{group.id}")

      rendered = render(element(lv, "#group-panel-description .rich-content"))

      assert has_element?(lv, "#group-panel-description")
      assert rendered =~ "unsafe link"
      refute rendered =~ "javascript:alert"
      refute rendered =~ "onclick="
      refute rendered =~ "<script>alert('boom')</script>"
    end

    test "runs uses_api descriptions in a sandboxed app frame", %{conn: conn} do
      owner_account = account_fixture()
      viewer_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "api-html-owner",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, _viewer_profile} =
        Social.create_profile_for_account(viewer_account, %{
          username: "api-html-viewer",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      viewer_account = Accounts.get_account!(viewer_account.id)
      root_group = Social.get_root_group!()

      {:ok, group} =
        Social.create_group(owner_profile, root_group, %{
          "name" => "raw-html-description-group",
          "description" =>
            ~s|<p><a href="javascript:alert('boom')" onclick="alert('boom')">unsafe link</a></p>|,
          "description_format" => :html,
          "is_public" => true,
          "uses_api" => true
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(viewer_account)
        |> live(~p"/groups/#{group.id}")

      assert has_element?(lv, "#group-panel-description #group-app-frame iframe[sandbox]")
      refute has_element?(lv, "#group-app-frame iframe[sandbox*='allow-same-origin']")
      # A game may fill the screen and lock the mouse pointer.
      assert has_element?(lv, "#group-app-frame iframe[allowfullscreen]")
      assert has_element?(lv, "#group-app-frame iframe[sandbox~='allow-pointer-lock']")
      refute has_element?(lv, "#group-panel-description .rich-content")

      assert has_element?(lv, "#group-app-frame[data-storage-key^='potok-app:#{group.id}:p']")

      frame_html = lv |> element("#group-app-frame-iframe") |> render()

      assert frame_html =~ "srcdoc="
      assert frame_html =~ "potok_app_sdk.js"
      assert frame_html =~ "app.css"
      assert frame_html =~ "unsafe link"
    end

    test "restarts the app frame when its viewer becomes a member", %{conn: conn} do
      owner_account = account_fixture()
      requester_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "apjn-own",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, requester_profile} =
        Social.create_profile_for_account(requester_account, %{
          username: "apjn-req",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      requester_account = Accounts.get_account!(requester_account.id)

      {:ok, group} =
        Social.create_group(owner_profile, Social.get_root_group!(), %{
          "name" => "app-join-group",
          "description" => "<div id=\"app-main\"></div>",
          "description_format" => :html,
          "is_public" => true,
          "uses_api" => true
        })

      {:ok, requester_lv, _html} =
        conn
        |> log_in_account(requester_account)
        |> live(~p"/groups/#{group.id}")

      guest_srcdoc = requester_lv |> element("#group-app-frame-iframe") |> render()
      assert guest_srcdoc =~ "#{requester_profile.id}:false"

      requester_lv |> element("#group-request-access") |> render_click()
      requester_lv |> form("#request-form", request: %{note: ""}) |> render_submit()
      [request] = Social.list_pending_group_join_requests(group)
      {:ok, _} = Social.accept_group_join_request(owner_profile, group, request.id)

      # A new srcdoc makes the browser load the app again, now with access.
      assert eventually(fn ->
               requester_lv
               |> element("#group-app-frame-iframe")
               |> render() =~ "#{requester_profile.id}:true"
             end)
    end

    test "allows a non-member to request access and the creator to approve it from the members tab",
         %{conn: conn} do
      owner_account = account_fixture()
      requester_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "jrlive-own",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, requester_profile} =
        Social.create_profile_for_account(requester_account, %{
          username: "jrlive-req",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      owner_account = Accounts.get_account!(owner_account.id)
      requester_account = Accounts.get_account!(requester_account.id)
      root_group = Social.get_root_group!()

      {:ok, group} =
        Social.create_group(owner_profile, root_group, %{
          "name" => "join-request-live-group",
          "description" => "Public group for join requests",
          "description_format" => :markdown,
          "is_public" => true,
          "has_public_chat" => false
        })

      {:ok, requester_lv, _html} =
        conn
        |> log_in_account(requester_account)
        |> live(~p"/groups/#{group.id}")

      assert has_element?(requester_lv, "#group-request-access")

      requester_lv
      |> element("#group-request-access")
      |> render_click()

      # The dialog says how the group admits before anything is sent.
      assert has_element?(requester_lv, "#request-dialog-admission")

      requester_lv
      |> form("#request-form", request: %{note: "Živim u ulazu A."})
      |> render_submit()

      refute has_element?(requester_lv, "#request-dialog")
      assert has_element?(requester_lv, "#group-request-access-pending", "Access request pending")
      assert Social.count_pending_group_join_requests(group) == 1

      {:ok, owner_lv, _html} =
        build_conn()
        |> log_in_account(owner_account)
        |> live(~p"/groups/#{group.id}/members")

      assert has_element?(owner_lv, "#group-pending-join-requests-badge-#{group.id}", "1")
      assert has_element?(owner_lv, "#group-join-requests-count", "1")
      assert has_element?(owner_lv, "#group-join-requests-list", requester_profile.username)

      [request] = Social.list_pending_group_join_requests(group)
      assert has_element?(owner_lv, "#group-join-request-#{request.id}-note", "Živim u ulazu A.")

      owner_lv
      |> element("#group-accept-join-request-#{request.id}")
      |> render_click()

      assert Social.member_of_group?(requester_profile, group)
      refute has_element?(owner_lv, "#group-pending-join-requests-badge-#{group.id}")
      refute has_element?(owner_lv, "#group-join-requests-list", requester_profile.username)
      assert has_element?(owner_lv, "#group-join-requests-empty", "No pending requests.")

      assert eventually(fn ->
               not has_element?(requester_lv, "#group-request-access-pending") and
                 not has_element?(requester_lv, "#group-request-access")
             end)
    end

    test "lets the creator reject a pending access request from the members tab", %{conn: conn} do
      owner_account = account_fixture()
      requester_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "jrrej-own",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, requester_profile} =
        Social.create_profile_for_account(requester_account, %{
          username: "jrrej-req",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      owner_account = Accounts.get_account!(owner_account.id)
      requester_account = Accounts.get_account!(requester_account.id)
      group = create_child_group!(owner_profile, "join-request-reject-group", %{is_public: true})

      assert {:ok, _request} = Social.request_group_access(requester_profile, group)

      {:ok, owner_lv, _html} =
        conn
        |> log_in_account(owner_account)
        |> live(~p"/groups/#{group.id}/members")

      [request] = Social.list_pending_group_join_requests(group)

      owner_lv
      |> element("#group-reject-join-request-#{request.id}")
      |> render_click()

      refute Social.member_of_group?(requester_profile, group)
      assert Social.count_pending_group_join_requests(group) == 0

      {:ok, requester_lv, _html} =
        build_conn()
        |> log_in_account(requester_account)
        |> live(~p"/groups/#{group.id}")

      assert has_element?(requester_lv, "#group-request-access")
      refute has_element?(requester_lv, "#group-request-access-pending")
    end

    test "allows a member to delete a leaf group from the edit tab", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "delglive-own",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      root_group = Social.get_root_group!()

      {:ok, group} =
        Social.create_group(profile, root_group, %{
          "name" => "delete-group-live",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false,
          "has_public_chat" => false
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/edit_group")

      assert has_element?(lv, "#group-delete-button")

      lv
      |> element("#group-delete-button")
      |> render_click()

      # A group without sub-groups asks for no name.
      assert has_element?(lv, "#group-deletion-dialog #group-deletion-messages")
      refute has_element?(lv, "#group-deletion-name")
      refute has_element?(lv, "#group-deletion-subgroups")

      lv
      |> form("#group-deletion-form")
      |> render_submit()

      assert_redirect(lv, ~p"/groups/#{root_group.id}")
      assert_raise Ecto.NoResultsError, fn -> Social.get_group!(group.id) end
    end

    test "allows the creator to delete only data values from the edit tab", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "deldata-live",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      root_group = Social.get_root_group!()

      {:ok, group} =
        Social.create_group(profile, root_group, %{
          "name" => "delete-data-live-group",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false,
          "has_public_chat" => false
        })

      assert {:ok, _regular_value} =
               Social.create_value(profile, group, %{
                 "content" => "keep me",
                 "content_format" => :markdown
               })

      assert {:ok, _data_value_1} =
               Social.create_value(profile, group, %{
                 "content" => "data one",
                 "content_format" => :markdown,
                 "is_data" => true
               })

      assert {:ok, _data_value_2} =
               Social.create_value(profile, group, %{
                 "content" => "data two",
                 "content_format" => :markdown,
                 "is_data" => true
               })

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/edit_group")

      assert has_element?(lv, "#group-delete-data-values-button")
      refute has_element?(lv, "#group-panel-values #group-delete-data-values-button")

      result = render_click(lv, "delete_group_data_values")

      assert result =~ "Deleted 2 data values."
      assert Social.count_group_data_values(group) == 0
      assert Social.count_group_values(group) == 1
      assert has_element?(lv, "#group-panel-edit-group")
    end

    test "deletes a group with its sub-groups once its name is typed again", %{conn: conn} do
      {account, profile} = account_with_profile!("deltree-own")
      root_group = Social.get_root_group!()

      parent_group = group_with_members!(profile, [], %{"name" => "Stablo"})

      child_group =
        group_with_members!(profile, [], %{:parent => parent_group, "name" => "Grana"})

      leaf_group = group_with_members!(profile, [], %{:parent => child_group, "name" => "List"})

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{parent_group.id}/edit_group")

      # Someone reads the deepest group meanwhile.
      {:ok, leaf_lv, _html} =
        build_conn()
        |> log_in_account(account)
        |> live(~p"/groups/#{leaf_group.id}")

      lv
      |> element("#group-delete-button")
      |> render_click()

      assert has_element?(lv, "#group-deletion-subgroup-#{child_group.id}")
      assert has_element?(lv, "#group-deletion-subgroup-#{leaf_group.id}")
      assert has_element?(lv, "#group-deletion-submit[disabled]")

      lv
      |> form("#group-deletion-form", group_deletion: %{name: "Stablo"})
      |> render_change()

      refute has_element?(lv, "#group-deletion-submit[disabled]")

      html =
        lv
        |> form("#group-deletion-form", group_deletion: %{name: "Grana"})
        |> render_submit()

      assert html =~ "The name does not match."
      assert Social.get_group!(parent_group.id)

      lv
      |> form("#group-deletion-form", group_deletion: %{name: " stablo "})
      |> render_submit()

      assert_redirect(lv, ~p"/groups/#{root_group.id}")
      # Every page of the tree goes to the group that stays.
      assert_redirect(leaf_lv, ~p"/groups/#{root_group.id}")

      for group <- [parent_group, child_group, leaf_group] do
        assert_raise Ecto.NoResultsError, fn -> Social.get_group!(group.id) end
      end
    end

    test "keeps the group when a sub-group has other admins", %{conn: conn} do
      {account, profile} = account_with_profile!("delblock-own")
      {_other_account, other} = account_with_profile!("delblock-other")

      parent_group = group_with_members!(profile, [other], %{"name" => "Roditelj"})

      theirs =
        group_with_members!(other, [], %{
          :parent => parent_group,
          "name" => "Tudja",
          "is_public" => true
        })

      _hidden = group_with_members!(other, [], %{:parent => parent_group, "name" => "Skrivena"})

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{parent_group.id}/edit_group")

      lv
      |> element("#group-delete-button")
      |> render_click()

      assert has_element?(lv, "#group-deletion-blocking-#{theirs.id}")
      assert has_element?(lv, "#group-deletion-hidden-blocking")
      refute has_element?(lv, "#group-deletion-form")
      refute render(lv) =~ "Skrivena"
      assert Social.get_group!(parent_group.id)
    end

    test "renders value content as markdown and html", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "group-profile",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      group = create_child_group!(profile, "content-format-group")

      {:ok, _markdown_value} =
        Social.create_value(profile, group, %{
          "content" => "# Heading\n\n**bold** and [link](https://example.com)",
          "content_format" => :markdown
        })

      {:ok, _html_value} =
        Social.create_value(profile, group, %{
          "content" => "<strong>html value</strong>",
          "content_format" => :html
        })

      {:ok, _lv, html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/values")

      assert html =~ ~r/<h1>\s*Heading<\/h1>/
      assert html =~ "<strong>bold</strong>"
      assert html =~ "href=\"https://example.com\""
      assert html =~ ">link</a>"
      assert html =~ "<strong>html value</strong>"
    end

    test "preserves new lines in markdown values", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "newline-profile",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      group = create_child_group!(profile, "newline-group")

      {:ok, _value} =
        Social.create_value(profile, group, %{
          "content" => "first line\nsecond line",
          "content_format" => :markdown
        })

      {:ok, _lv, html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/values")

      assert html =~ ~r/first line\s*<br\/?/
      assert html =~ "second line"
    end

    test "toggles long value content between collapsed and expanded", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "toggle-profile",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      group = create_child_group!(profile, "toggle-group")

      long_content = Enum.map_join(1..7, "\n", fn line -> "line #{line}" end)

      {:ok, value} =
        Social.create_value(profile, group, %{
          "content" => long_content,
          "content_format" => :markdown
        })

      {:ok, lv, html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/values")

      assert html =~ "See more"

      # Expansion is a client-side attribute toggle on the value element; both
      # labels are rendered and CSS shows the one matching `data-expanded`.
      toggle_html = lv |> element("#value-toggle-#{value.id}") |> render()

      assert toggle_html =~ "See more"
      assert toggle_html =~ "See less"
      assert toggle_html =~ "data-expanded"
      assert toggle_html =~ "#value-#{value.id}"
    end

    test "updates values when a new value is added externally", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "realtime-profile",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      group = create_child_group!(profile, "realtime-group")

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/values")

      refute render(lv) =~ "realtime value"

      {:ok, _value} =
        Social.create_value(profile, group, %{
          "content" => "realtime value",
          "content_format" => :markdown
        })

      assert_push_event(lv, "scroll_values_to_latest", %{})
      assert render(lv) =~ "realtime value"
    end

    test "aggregates subgroup unread badges and updates them in realtime", %{conn: conn} do
      owner_account = account_fixture()
      writer_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "badge-owner",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, writer_profile} =
        Social.create_profile_for_account(writer_account, %{
          username: "badge-writer",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      owner_account = Accounts.get_account!(owner_account.id)
      root_group = Social.get_root_group!()
      child_group = create_child_group!(owner_profile, "badge-child-group")

      {:ok, hidden_child_group} =
        Social.create_group(writer_profile, root_group, %{
          "name" => "writer-private-child",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false
        })

      {:ok, grandchild_group} =
        Social.create_group(owner_profile, child_group, %{
          "name" => "badge-grandchild-group",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false
        })

      assert {:ok, invitation} =
               Social.invite_profile_to_group(owner_profile, child_group, writer_profile)

      assert {:ok, _accepted_invitation} =
               Social.accept_group_invitation(invitation, writer_profile)

      assert {:ok, invitation} =
               Social.invite_profile_to_group(owner_profile, grandchild_group, writer_profile)

      assert {:ok, _accepted_invitation} =
               Social.accept_group_invitation(invitation, writer_profile)

      {:ok, root_lv, _html} =
        conn
        |> log_in_account(owner_account)
        |> live(~p"/groups/#{root_group.id}")

      refute has_element?(root_lv, "#group-unread-badge-#{root_group.id}")
      refute has_element?(root_lv, "#group-unread-badge-#{child_group.id}")
      assert has_element?(root_lv, "#nav-root-group-unread-badge[hidden]")

      assert {:ok, _value} =
               Social.create_value(writer_profile, root_group, %{
                 "content" => "root unread value",
                 "content_format" => :markdown
               })

      refute has_element?(root_lv, "#group-unread-badge-#{root_group.id}")
      refute has_element?(root_lv, "#group-unread-badge-#{child_group.id}")
      assert has_element?(root_lv, "#nav-root-group-unread-badge[hidden]")

      assert {:ok, _value} =
               Social.create_value(writer_profile, hidden_child_group, %{
                 "content" => "hidden unread value",
                 "content_format" => :markdown
               })

      refute has_element?(root_lv, "#group-unread-badge-#{root_group.id}")
      refute has_element?(root_lv, "#group-unread-badge-#{child_group.id}")
      assert has_element?(root_lv, "#nav-root-group-unread-badge[hidden]")

      assert {:ok, _value} =
               Social.create_value(writer_profile, child_group, %{
                 "content" => "first unread value",
                 "content_format" => :markdown
               })

      assert eventually(
               fn ->
                 has_element?(root_lv, "#group-unread-badge-#{child_group.id}", "1")
               end,
               80
             )

      assert_push_event(root_lv, "root_group_unread_count_updated", %{count: 1})

      assert {:ok, _value} =
               Social.create_value(writer_profile, grandchild_group, %{
                 "content" => "second unread value",
                 "content_format" => :markdown
               })

      assert eventually(
               fn ->
                 has_element?(root_lv, "#group-unread-badge-#{child_group.id}", "2")
               end,
               80
             )

      assert_push_event(root_lv, "root_group_unread_count_updated", %{count: 2})

      {:ok, child_lv, _html} =
        build_conn()
        |> log_in_account(owner_account)
        |> live(~p"/groups/#{child_group.id}/values")

      assert has_element?(child_lv, "#group-sub-groups-unread-badge", "1")
      assert_push_event(child_lv, "root_group_unread_count_updated", %{count: 1})

      assert eventually(
               fn ->
                 has_element?(root_lv, "#group-unread-badge-#{child_group.id}", "1")
               end,
               80
             )

      assert_push_event(root_lv, "root_group_unread_count_updated", %{count: 1})
    end

    test "moves a sub-group with a new unread value to the top of the list", %{conn: conn} do
      owner_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "order-owner",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, writer_profile} =
        Social.create_profile_for_account(account_fixture(), %{
          username: "order-writer",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      older_group = create_child_group!(owner_profile, "order-older")
      newer_group = create_child_group!(owner_profile, "order-newer")

      {:ok, invitation} =
        Social.invite_profile_to_group(owner_profile, older_group, writer_profile)

      {:ok, _accepted} = Social.accept_group_invitation(invitation, writer_profile)

      {:ok, root_lv, _html} =
        conn
        |> log_in_account(Accounts.get_account!(owner_account.id))
        |> live(~p"/groups/#{Social.get_root_group!().id}")

      assert child_group_dom_ids(root_lv) ==
               ["child-group-#{newer_group.id}", "child-group-#{older_group.id}"]

      {:ok, _value} = Social.create_value(writer_profile, older_group, %{"content" => "news"})

      assert has_element?(root_lv, "#group-unread-badge-#{older_group.id}", "1")

      assert child_group_dom_ids(root_lv) ==
               ["child-group-#{older_group.id}", "child-group-#{newer_group.id}"]
    end

    test "allows the creator profile to delete a value", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "delv-live",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      group = create_child_group!(profile, "delete-value-group")

      {:ok, value} =
        Social.create_value(profile, group, %{
          "content" => "value to delete from liveview",
          "content_format" => :markdown
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/values")

      assert has_element?(lv, "#value-#{value.id}")

      assert has_element?(lv, value_action(value.id, "delete"))

      assert has_element?(
               lv,
               "#value-action-delete[data-confirm='Are you sure you want to delete this message?']"
             )

      click_value_action(lv, value.id, "delete")

      refute has_element?(lv, "#value-#{value.id}")
      assert render(lv) =~ "No messages yet. Start the conversation below."
    end

    test "allows the creator profile to edit a value", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "editv-live",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      group = create_child_group!(profile, "edit-value-group")

      {:ok, value} =
        Social.create_value(profile, group, %{
          "content" => "original liveview value",
          "content_format" => :markdown
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/values")

      assert has_element?(lv, value_action(value.id, "edit"))

      click_value_action(lv, value.id, "edit")

      assert has_element?(lv, "#edit-value-form-#{value.id}")
      refute has_element?(lv, "#group-value-form")

      lv
      |> form("#edit-value-form-#{value.id}", value: %{content: "edited liveview value"})
      |> render_submit()

      refute has_element?(lv, "#edit-value-form-#{value.id}")
      assert has_element?(lv, "#group-value-form")
      assert render(lv) =~ "edited liveview value"
      refute render(lv) =~ "original liveview value"
    end

    test "marks an edited value as edited, for everyone on the page", %{conn: conn} do
      {author_account, author} = account_with_profile!("edited-author")
      {reader_account, reader} = account_with_profile!("edited-reader")
      group = create_child_group!(author, "edited-mark-group")
      add_member!(author, group, reader)

      {:ok, edited} = Social.create_value(author, group, %{"content" => "before the edit"})
      {:ok, reacted} = Social.create_value(author, group, %{"content" => "only reacted to"})

      # Posted a minute ago: an edit in the second a value was posted leaves no mark.
      minute_ago = DateTime.utc_now() |> DateTime.add(-60) |> DateTime.truncate(:second)

      Repo.update_all(from(v in Value, where: v.id in ^[edited.id, reacted.id]),
        set: [inserted_at: minute_ago, updated_at: minute_ago]
      )

      {:ok, author_lv, _html} =
        conn |> log_in_account(author_account) |> live(~p"/groups/#{group.id}/values")

      {:ok, reader_lv, _html} =
        build_conn() |> log_in_account(reader_account) |> live(~p"/groups/#{group.id}/values")

      refute has_element?(reader_lv, "#value-edited-#{edited.id}")

      {:ok, _} = Social.toggle_value_reaction(reader, group, reacted, "👍")
      click_value_action(author_lv, edited.id, "edit")

      author_lv
      |> form("#edit-value-form-#{edited.id}", value: %{content: "after the edit"})
      |> render_submit()

      assert has_element?(author_lv, "#value-edited-#{edited.id}")
      assert has_element?(reader_lv, "#value-edited-#{edited.id}")
      refute has_element?(reader_lv, "#value-edited-#{reacted.id}")
    end

    test "edits a value in the composer, with its text and without new files", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "edit-composer",
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      group = create_child_group!(profile, "edit-composer-group")
      {:ok, value} = Social.create_value(profile, group, %{"content" => "the words so far"})
      account = Accounts.get_account!(account.id)

      {:ok, lv, _html} = conn |> log_in_account(account) |> live(~p"/groups/#{group.id}/values")

      click_value_action(lv, value.id, "edit")

      assert has_element?(lv, "#group-value-mentions #edit-value-form-#{value.id}")
      assert has_element?(lv, "#group-value-edit-bar", "the words so far")

      assert has_element?(
               lv,
               ~s(textarea#edit-value-content-#{value.id}[data-focus-on-mount="true"]),
               "the words so far"
             )

      assert has_element?(lv, "#edit-value-submit-#{value.id}[data-has-attachments=false]")
      refute has_element?(lv, "#group-value-attach")
    end

    test "a value carries what the feed and the menu of a value need", %{conn: conn} do
      account = account_fixture()
      other_account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "marks-mine",
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, other} =
        Social.create_profile_for_account(other_account, %{
          username: "marks-other",
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      group = create_child_group!(profile, "marks-group")
      {:ok, invitation} = Social.invite_profile_to_group(profile, group, other)
      {:ok, _member} = Social.accept_group_invitation(invitation, other)
      {:ok, mine} = Social.create_value(profile, group, %{"content" => "from me"})
      {:ok, theirs} = Social.create_value(other, group, %{"content" => "from them"})
      account = Accounts.get_account!(account.id)

      {:ok, lv, _html} = conn |> log_in_account(account) |> live(~p"/groups/#{group.id}/values")

      for value <- [mine, theirs] do
        assert has_element?(
                 lv,
                 "#value-#{value.id}[data-value-id='#{value.id}'][data-creator-id='#{value.creator_id}'][data-at]"
               )

        assert has_element?(lv, ~s(#value-#{value.id} time[data-format="time"]))
      end

      # One's own values need neither a face nor a name.
      refute has_element?(lv, "#value-#{mine.id} .chat-image")
      refute has_element?(lv, "#value-#{mine.id} .chat-header")
      assert has_element?(lv, "#value-#{theirs.id} .chat-image")
      assert has_element?(lv, "#value-#{theirs.id} .chat-header", "marks-other")

      # The menu of a value lists its buttons, so they decide what it offers:
      # those its actions name, copied in from the template.
      assert has_element?(lv, "#value-sheet[phx-hook=ValueSheet]")
      assert has_element?(lv, "#value-#{mine.id} #{value_action(mine.id, "edit")}")
      assert has_element?(lv, "#value-#{mine.id} #{value_action(mine.id, "delete")}")
      assert has_element?(lv, "#value-#{theirs.id} #{value_action(theirs.id, "reply")}")
      refute has_element?(lv, value_action(theirs.id, "edit"))

      for action <-
            ~w(reply thread react tags link edit block report block-profile delete delete-poll) do
        assert has_element?(
                 lv,
                 "#value-actions-template #value-action-#{action}[data-value-action]"
               )
      end
    end

    test "shows the new value composer again after cancelling an edit", %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "ceditv-live",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      group = create_child_group!(profile, "cancel-edit-value-group")

      {:ok, value} =
        Social.create_value(profile, group, %{
          "content" => "value to keep",
          "content_format" => :markdown
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/values")

      assert has_element?(lv, "#group-value-form")

      click_value_action(lv, value.id, "edit")

      assert has_element?(lv, "#edit-value-form-#{value.id}")
      refute has_element?(lv, "#group-value-form")

      lv
      |> element("#edit-value-form-#{value.id} button[phx-click='cancel_edit_value']")
      |> render_click()

      refute has_element?(lv, "#edit-value-form-#{value.id}")
      assert has_element?(lv, "#group-value-form")
      assert render(lv) =~ "value to keep"
    end

    test "redirects when current profile changes to one without access", %{conn: conn} do
      account = account_fixture()

      {:ok, first_profile} =
        Social.create_profile_for_account(account, %{
          username: "member-profile",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, second_profile} =
        Social.create_profile_for_account(account, %{
          username: "outsider-profile",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, account} = Accounts.set_current_profile(account, first_profile)
      account = Accounts.get_account!(account.id)
      root_group = Social.get_root_group!()

      {:ok, private_group} =
        Social.create_group(first_profile, root_group, %{
          "name" => "private-child",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{private_group.id}")

      {:ok, _updated_account} = Accounts.set_current_profile(account, second_profile)

      # The page hears of it by a broadcast, in its own time.
      assert_redirect(lv, ~p"/groups", 5_000)
    end

    test "paginates members with streams", %{conn: conn} do
      owner_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "member-00",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      owner_account = Accounts.get_account!(owner_account.id)
      group = create_child_group!(owner_profile, "member-pagination-group")

      Enum.each(1..20, fn idx ->
        add_group_member!(owner_profile, group, "member-#{pad_2(idx)}")
      end)

      {:ok, lv, _html} =
        conn
        |> log_in_account(owner_account)
        |> live(~p"/groups/#{group.id}/members")

      assert has_element?(lv, "#group-members-load-more")
      assert has_element?(lv, "#group-members-list", "member-19")
      refute has_element?(lv, "#group-members-list", "member-20")

      lv
      |> element("#group-members-load-more")
      |> render_click()

      assert has_element?(lv, "#group-members-list", "member-20")
      refute has_element?(lv, "#group-members-load-more")
    end
  end

  describe "value reactions" do
    # Pill ids carry the emoji as lowercase hex: "👍" is f09f918d.
    @thumbs_up_key "f09f918d"

    setup %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "react-live",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      group = create_child_group!(profile, "react-live-group")

      {:ok, value} =
        Social.create_value(profile, group, %{
          "content" => "react to this",
          "content_format" => :markdown
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/values")

      %{lv: lv, profile: profile, group: group, value: value}
    end

    test "members get the picker trigger and a single picker for the feed", %{
      lv: lv,
      value: value
    } do
      assert has_element?(lv, value_action(value.id, "react"))

      assert has_element?(
               lv,
               "#value-actions-template #value-action-react[data-reaction-trigger]"
             )

      assert has_element?(lv, "#reaction-picker[phx-hook='ReactionPicker'][data-i18n]")
      assert has_element?(lv, "#reaction-picker[data-data-source^='/emoji/en']")
      refute has_element?(lv, "#value-reactions-#{value.id}")
    end

    test "the composer's emoji button writes into its text, also in an edit", %{
      lv: lv,
      value: value
    } do
      assert has_element?(
               lv,
               "#group-value-form #group-value-emoji[data-emoji-insert='group-value-content'][aria-controls='reaction-picker']"
             )

      click_value_action(lv, value.id, "edit")

      assert has_element?(
               lv,
               "#edit-value-form-#{value.id} #edit-value-emoji-#{value.id}[data-emoji-insert='edit-value-content-#{value.id}']"
             )

      refute has_element?(lv, "#group-value-emoji")
    end

    test "the picker comes with the composer for a member who may write but not react", %{
      conn: conn,
      profile: owner,
      group: group,
      value: value
    } do
      {account, member} = account_with_profile!("emoji-writer")
      {:ok, invitation} = Social.invite_profile_to_group(owner, group, member)
      {:ok, _accepted} = Social.accept_group_invitation(invitation, member)

      {:ok, _manifest} = Social.create_own_group_manifest(owner, group)
      {:ok, role} = Social.create_group_role(owner, group, %{"name" => "bez-reakcija"})
      {:ok, _role} = Social.set_group_role_permission(owner, group, role.key, :react, :deny)
      {:ok, _} = Social.assign_group_member_role(owner, group, member.id, role.key)

      {:ok, lv, _html} = conn |> log_in_account(account) |> live(~p"/groups/#{group.id}/values")

      refute has_element?(lv, value_action(value.id, "react"))
      assert has_element?(lv, "#group-value-emoji[data-emoji-insert='group-value-content']")
      assert has_element?(lv, "#reaction-picker[phx-hook='ReactionPicker']")

      {:ok, _role} = Social.set_group_role_permission(owner, group, role.key, :post_values, :deny)
      {:ok, lv, _html} = conn |> log_in_account(account) |> live(~p"/groups/#{group.id}/values")

      refute has_element?(lv, "#group-value-emoji")
      refute has_element?(lv, "#reaction-picker")
    end

    test "the picker event adds a reaction and clicking the pill removes it", %{
      lv: lv,
      value: value
    } do
      render_hook(lv, "toggle_reaction", %{"id" => to_string(value.id), "emoji" => "👍"})

      pill = "#value-reaction-#{value.id}-#{@thumbs_up_key}"
      assert has_element?(lv, "#{pill}[aria-pressed='true']", "1")

      lv
      |> element(pill)
      |> render_click()

      refute has_element?(lv, pill)
      refute has_element?(lv, "#value-reactions-#{value.id}")
    end

    test "rejects an invalid emoji without adding a reaction", %{lv: lv, value: value} do
      render_hook(lv, "toggle_reaction", %{"id" => to_string(value.id), "emoji" => "nope"})

      refute has_element?(lv, "#value-reactions-#{value.id}")
      assert render(lv) =~ "Could not update reaction."
    end

    test "shows other members' reactions live and joins them on click", %{
      lv: lv,
      profile: profile,
      group: group,
      value: value
    } do
      other = add_group_member!(profile, group, "react-other")
      {:ok, _value} = Social.toggle_value_reaction(other, group, value, "👍")

      pill = "#value-reaction-#{value.id}-#{@thumbs_up_key}"
      assert has_element?(lv, "#{pill}[aria-pressed='false'][title='react-other']", "1")

      lv
      |> element(pill)
      |> render_click()

      assert has_element?(
               lv,
               "#{pill}[aria-pressed='true'][title='react-other, react-live']",
               "2"
             )
    end
  end

  describe "app api" do
    setup %{conn: conn} do
      owner_account = account_fixture()

      {:ok, owner_profile} =
        Social.create_profile_for_account(owner_account, %{
          username: "app-api-owner",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      group =
        create_child_group!(owner_profile, "app-api-group", %{
          "description" => "<p>app</p>",
          "description_format" => :html,
          "is_public" => true,
          "uses_api" => true
        })

      owner_account = Accounts.get_account!(owner_account.id)

      {:ok, lv, _html} =
        conn
        |> log_in_account(owner_account)
        |> live(~p"/groups/#{group.id}/group_home")

      %{lv: lv, group: group, owner_profile: owner_profile, owner_account: owner_account}
    end

    test "inserts and lists data values", %{lv: lv, group: group} do
      assert has_element?(lv, "#group-app-frame")

      render_hook(lv, "app_api", %{
        "method" => "insert_value",
        "params" => %{"data" => ~s({"score": 3})}
      })

      assert_reply(lv, %{ok: true, value: %{is_data: true, data: %{"score" => 3}} = value})
      assert value.group_id == group.id
      assert value.creator_username == "app-api-owner"

      render_hook(lv, "app_api", %{"method" => "list_values", "params" => %{"limit" => "500"}})
      assert_reply(lv, %{ok: true, values: [listed], has_more: false})
      assert listed.id == value.id

      render_hook(lv, "app_api", %{
        "method" => "list_values",
        "params" => %{"after_id" => value.id}
      })

      assert_reply(lv, %{ok: true, values: [], has_more: false})

      # Data values never show up in the chat stream.
      assert Social.count_group_values(group) == 0
    end

    test "updates the description for the creator only", %{lv: lv, group: group, conn: conn} do
      render_hook(lv, "app_api", %{
        "method" => "update_description",
        "params" => %{"description" => "<p>v2</p>"}
      })

      assert_reply(lv, %{ok: true, group: %{description: "<p>v2</p>"}})
      assert Social.get_group!(group.id).description == "<p>v2</p>"

      viewer_account = account_fixture()

      {:ok, _viewer_profile} =
        Social.create_profile_for_account(viewer_account, %{
          username: "app-api-viewer",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      {:ok, viewer_lv, _html} =
        conn
        |> log_in_account(Accounts.get_account!(viewer_account.id))
        |> live(~p"/groups/#{group.id}/group_home")

      render_hook(viewer_lv, "app_api", %{
        "method" => "update_description",
        "params" => %{"description" => "<p>hijack</p>"}
      })

      assert_reply(viewer_lv, %{ok: false, error: "forbidden"})

      render_hook(viewer_lv, "app_api", %{
        "method" => "insert_value",
        "params" => %{"data" => "{}"}
      })

      assert_reply(viewer_lv, %{ok: false, error: "not_a_member"})

      render_hook(viewer_lv, "app_api", %{"method" => "get_description", "params" => %{}})
      assert_reply(viewer_lv, %{ok: true, group: %{description: "<p>v2</p>"}})

      assert Social.get_group!(group.id).description == "<p>v2</p>"
    end

    test "rejects unknown methods and rate limits writes", %{lv: lv} do
      render_hook(lv, "app_api", %{"method" => "delete_group", "params" => %{}})
      assert_reply(lv, %{ok: false, error: "unknown_method"})

      for _ <- 1..30 do
        render_hook(lv, "app_api", %{"method" => "insert_value", "params" => %{"data" => "{}"}})
        assert_reply(lv, %{ok: true})
      end

      render_hook(lv, "app_api", %{"method" => "insert_value", "params" => %{"data" => "{}"}})
      assert_reply(lv, %{ok: false, error: "rate_limited"})
    end

    test "sanitizes html chat values in app groups", %{
      conn: conn,
      group: group,
      owner_profile: owner_profile,
      owner_account: owner_account
    } do
      {:ok, _value} =
        Social.create_value(owner_profile, group, %{
          "content" => ~s|<b>bold</b><img src="x" onerror="alert(1)"><script>alert(2)</script>|,
          "content_format" => :html
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(owner_account)
        |> live(~p"/groups/#{group.id}/values")

      rendered = lv |> element("#group-values-list") |> render()

      assert rendered =~ "<b>bold</b>"
      refute rendered =~ "onerror"
      refute rendered =~ "<script>"
    end
  end

  describe "value replies" do
    setup %{conn: conn} do
      account = account_fixture()

      {:ok, profile} =
        Social.create_profile_for_account(account, %{
          username: "reply-live",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      account = Accounts.get_account!(account.id)
      group = create_child_group!(profile, "reply-live-group")
      member = add_group_member!(profile, group, "reply-live-mate")

      {:ok, value} =
        Social.create_value(member, group, %{
          "content" => "**What** do you think?",
          "content_format" => :markdown
        })

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/values")

      %{
        conn: conn,
        account: account,
        lv: lv,
        profile: profile,
        member: member,
        group: group,
        value: value
      }
    end

    test "opening a thread takes a member of the group in, with it read", %{
      conn: conn,
      account: account,
      profile: profile,
      member: member,
      group: group,
      value: value
    } do
      {:ok, thread} = Social.get_or_create_value_thread(member, group, value, %{"name" => "t"})
      {:ok, _value} = Social.create_value(member, thread, %{"content" => "inside"})
      refute group.is_public
      refute Social.member_of_group?(profile, thread)

      {:ok, lv, _html} = conn |> log_in_account(account) |> live(~p"/groups/#{thread.id}/values")

      assert Social.member_of_group?(profile, thread)
      assert has_element?(lv, "#group-value-form")
      assert render(lv) =~ "inside"
      refute Map.has_key?(Social.unread_overview(profile).groups, thread.id)
    end

    test "a thread the viewer takes no part in counts nowhere", %{
      conn: conn,
      account: account,
      member: member,
      group: group,
      value: value
    } do
      {:ok, thread} = Social.get_or_create_value_thread(member, group, value, %{"name" => "t"})
      {:ok, _value} = Social.create_value(member, thread, %{"content" => "in the thread"})
      conn = log_in_account(conn, account)

      {:ok, root_lv, _html} = live(conn, ~p"/groups/#{Social.get_root_group!().id}")
      refute has_element?(root_lv, "#nav-root-group-unread-badge:not([hidden])")
      refute has_element?(root_lv, "#group-unread-badge-#{group.id}")

      {:ok, lv, _html} = live(conn, ~p"/groups/#{group.id}/values")
      refute thread_unread_shown?(lv, thread, 1)
    end

    test "the way down to a hidden thread shows what is unread in it", %{
      conn: conn,
      account: account,
      profile: profile,
      member: member,
      group: group,
      value: value
    } do
      {:ok, thread} = Social.get_or_create_value_thread(member, group, value, %{"name" => "t"})
      :ok = Social.join_thread(profile, thread)
      {:ok, _value} = Social.create_value(member, thread, %{"content" => "in the thread"})
      conn = log_in_account(conn, account)

      {:ok, root_lv, _html} = live(conn, ~p"/groups/#{Social.get_root_group!().id}")
      assert has_element?(root_lv, "#nav-root-group-unread-badge", "1")
      assert has_element?(root_lv, "#group-sub-groups-kind-other-unread-badge", "1")
      assert has_element?(root_lv, "#group-unread-badge-#{group.id}", "1")

      {:ok, lv, _html} = live(conn, ~p"/groups/#{group.id}/sub_groups")
      assert has_element?(lv, "#group-sub-groups-unread-badge", "1")

      assert has_element?(
               lv,
               "#group-children-threads-toggle #group-children-threads-unread-badge",
               "1"
             )

      assert has_element?(lv, "#group-children-filters-threads-unread", "1")
      refute has_element?(lv, "#child-group-#{thread.id}")

      # Once shown, the thread's own row carries it.
      lv |> element("#group-children-threads-toggle") |> render_click()
      assert has_element?(lv, "#group-unread-badge-#{thread.id}", "1")
      refute has_element?(lv, "#group-children-threads-unread-badge")
      refute has_element?(lv, "#group-children-filters-threads-unread")

      # A new value in a hidden thread adds to it, without a reload.
      lv |> element("#group-children-threads-toggle") |> render_click()
      {:ok, _value} = Social.create_value(member, thread, %{"content" => "more"})
      assert_push_event(lv, "root_group_unread_count_updated", %{count: 2})
      assert has_element?(lv, "#group-sub-groups-unread-badge", "2")
      assert has_element?(lv, "#group-children-threads-unread-badge", "2")
    end

    test "a thread link in the chat shows what is unread in the thread", %{
      lv: lv,
      profile: profile,
      member: member,
      group: group,
      value: value
    } do
      {:ok, thread} = Social.get_or_create_value_thread(member, group, value, %{"name" => "t"})
      :ok = Social.join_thread(profile, thread)

      assert has_element?(
               lv,
               "#value-thread-link-#{value.id} #value-thread-unread-#{thread.id}"
             )

      refute thread_unread_shown?(lv, thread, 1)

      {:ok, _value} = Social.create_value(member, thread, %{"content" => "one"})
      assert_push_event(lv, "root_group_unread_count_updated", %{count: 1})
      assert thread_unread_shown?(lv, thread, 1)

      {:ok, _value} = Social.create_value(member, thread, %{"content" => "two"})
      assert_push_event(lv, "root_group_unread_count_updated", %{count: 2})
      assert thread_unread_shown?(lv, thread, 2)

      # Read on another page, the count goes.
      :ok = Social.mark_group_values_read(profile, thread)
      assert_push_event(lv, "root_group_unread_count_updated", %{count: 0})
      refute thread_unread_shown?(lv, thread, 2)
    end

    test "the group's tabs share the page header", %{conn: conn, account: account, group: group} do
      conn = log_in_account(conn, account)

      for {tab, id, title} <- [
            {"files", "group-files-header", "Files"},
            {"calendar", "group-calendar-header", "Calendar"},
            {"invite_profile", "group-invite-header", "Invite to group"},
            {"members", "group-members-header", "Members"},
            {"roles", "group-roles-header", "Roles"},
            {"create_group", "group-create-header", "Create sub-group"}
          ] do
        {:ok, lv, _html} = live(conn, ~p"/groups/#{group.id}/#{tab}")
        assert has_element?(lv, "##{id} h1", title)
      end
    end

    test "an inline reply quotes the replied-to value", %{lv: lv, group: group, value: value} do
      click_value_action(lv, value.id, "reply")

      assert_push_event(lv, "value_composer_focus", %{})
      assert has_element?(lv, "#group-value-reply-preview", "reply-live-mate")
      assert has_element?(lv, "#group-value-reply-preview", "What do you think?")

      lv
      |> form("#group-value-form", value: %{content: "I agree"})
      |> render_submit()

      refute has_element?(lv, "#group-value-reply-preview")

      assert [reply] = Enum.filter(Social.list_group_values(group), &(&1.parent_id == value.id))
      assert reply.content == "I agree"
      assert has_element?(lv, "#value-reply-quote-#{reply.id}", "What do you think?")
      assert has_element?(lv, ~s(#value-reply-quote-#{reply.id}[phx-click*="potok:show-value"]))
      assert has_element?(lv, ~s(#value-reply-quote-#{reply.id}[phx-click*='"id":#{value.id}']))
    end

    test "cancelling the reply posts a plain value", %{lv: lv, group: group, value: value} do
      click_value_action(lv, value.id, "reply")

      lv
      |> element("#group-value-reply-cancel")
      |> render_click()

      refute has_element?(lv, "#group-value-reply-preview")

      lv
      |> form("#group-value-form", value: %{content: "unrelated"})
      |> render_submit()

      assert %{parent_id: nil} =
               Enum.find(Social.list_group_values(group), &(&1.content == "unrelated"))
    end

    test "ignores a parent_id sent by the client", %{lv: lv, group: group, value: value} do
      render_hook(lv, "create_value", %{
        "value" => %{"content" => "sneaky", "parent_id" => to_string(value.id)}
      })

      assert %{parent_id: nil} =
               Enum.find(Social.list_group_values(group), &(&1.content == "sneaky"))
    end

    test "reply in thread opens a new sub-group started from the value", %{
      conn: conn,
      account: account,
      lv: lv,
      group: group,
      value: value
    } do
      assert {:error, {:live_redirect, %{to: to}}} =
               click_value_action(lv, value.id, "thread")

      %{thread: thread} = Social.get_value_for_display(value.id)
      assert to == ~p"/groups/#{thread.id}/values"
      assert thread.parent_id == group.id

      {:ok, thread_lv, _html} =
        conn
        |> log_in_account(account)
        |> live(to)

      assert has_element?(thread_lv, "#group-thread-origin", "reply-live-mate")
      assert has_element?(thread_lv, "#group-thread-origin", "What do you think?")

      assert has_element?(
               thread_lv,
               "#group-thread-origin-link[href='/groups/#{group.id}/values?value=#{value.id}']"
             )

      assert has_element?(thread_lv, "#group-back-link[href='/groups/#{group.id}/values']")
      assert has_element?(thread_lv, "#group-value-form")
    end

    test "a value with a thread links to it instead of offering a new one", %{
      lv: lv,
      profile: profile,
      group: group,
      value: value
    } do
      {:ok, thread} = Social.get_or_create_value_thread(profile, group, value, %{"name" => "t"})

      assert has_element?(lv, "#value-thread-link-#{value.id}")
      refute has_element?(lv, value_action(value.id, "thread"))

      assert {:error, {:live_redirect, %{to: to}}} =
               lv
               |> element("#value-thread-link-#{value.id}")
               |> render_click()

      assert to == ~p"/groups/#{thread.id}/values"
    end

    test "the sub-groups list hides threads until shown, and marks them", %{
      conn: conn,
      account: account,
      profile: profile,
      group: group,
      value: value
    } do
      {:ok, thread} = Social.get_or_create_value_thread(profile, group, value, %{"name" => "t"})
      {:ok, plain} = Social.create_group(profile, group, %{"name" => "plain-sub"})

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/sub_groups")

      assert has_element?(lv, "#group-children-threads-toggle[aria-pressed='false']", "1")
      refute has_element?(lv, "#child-group-#{thread.id}")
      assert has_element?(lv, "#child-group-#{plain.id}")

      lv
      |> element("#group-children-threads-toggle")
      |> render_click()

      # The browser keeps the choice for the next pages.
      assert_push_event(lv, "sub_groups_threads", %{shown: true})
      assert has_element?(lv, "#group-children-threads-toggle[aria-pressed='true']", "1")
      assert has_element?(lv, "#child-group-#{thread.id} #group-thread-badge-#{thread.id}")
      refute has_element?(lv, "#group-thread-badge-#{plain.id}")

      lv
      |> element("#group-children-threads-toggle")
      |> render_click()

      assert_push_event(lv, "sub_groups_threads", %{shown: false})
      refute has_element?(lv, "#child-group-#{thread.id}")
    end

    test "the browser's last choice shows threads from the start", %{
      conn: conn,
      account: account,
      profile: profile,
      group: group,
      value: value
    } do
      {:ok, thread} = Social.get_or_create_value_thread(profile, group, value, %{"name" => "t"})

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> put_connect_params(%{"show_threads" => true})
        |> live(~p"/groups/#{group.id}/sub_groups")

      assert has_element?(lv, "#group-children-threads-toggle[aria-pressed='true']")
      assert has_element?(lv, "#child-group-#{thread.id}")
    end

    test "hidden threads as the only sub-groups explain the empty list", %{
      conn: conn,
      account: account,
      profile: profile,
      group: group,
      value: value
    } do
      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/sub_groups")

      refute has_element?(lv, "#group-children-threads-toggle")

      {:ok, thread} = Social.get_or_create_value_thread(profile, group, value, %{"name" => "t"})
      assert has_element?(lv, "#group-children-threads-toggle")
      refute has_element?(lv, "#child-group-#{thread.id}")
      assert has_element?(lv, "#group-children-empty", "hidden")
    end

    test "the sub-group filters fold into a button that marks an active filter", %{
      conn: conn,
      account: account,
      profile: profile,
      group: group,
      value: value
    } do
      {:ok, _thread} = Social.get_or_create_value_thread(profile, group, value, %{"name" => "t"})
      {:ok, _plain} = Social.create_group(profile, group, %{"name" => "plain-sub"})

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/sub_groups")

      # Folding happens in the browser (`.CollapsibleFilters`).
      assert has_element?(lv, "#group-children-filters[phx-hook]")

      assert has_element?(
               lv,
               "#group-children-filters-toggle[aria-controls='group-children-filters-body']"
             )

      assert has_element?(lv, "#group-children-filters-body #group-children-search-form")
      assert has_element?(lv, "#group-children-filters-body #group-children-threads-toggle")
      refute has_element?(lv, "#group-children-filters-active")

      lv
      |> form("#group-children-search-form", %{"children_search" => %{"q" => "plain"}})
      |> render_change()

      assert has_element?(lv, "#group-children-filters-active")

      lv |> element("#group-children-search-reset") |> render_click()
      refute has_element?(lv, "#group-children-filters-active")

      # Hidden threads are the default, so neither state counts as a filter.
      lv |> element("#group-children-threads-toggle") |> render_click()
      refute has_element?(lv, "#group-children-filters-active")
    end

    test "a thread's header carries the thread mark", %{
      conn: conn,
      account: account,
      profile: profile,
      group: group,
      value: value
    } do
      {:ok, thread} = Social.get_or_create_value_thread(profile, group, value, %{"name" => "t"})

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{thread.id}/values")

      assert has_element?(lv, "#group-thread-badge-#{thread.id}")
    end

    test "a link to a value loads the chat back to it", %{
      conn: conn,
      account: account,
      member: member,
      group: group,
      value: value
    } do
      for n <- 1..25 do
        {:ok, _later} = Social.create_value(member, group, %{"content" => "later #{n}"})
      end

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/values")

      refute has_element?(lv, "#value-#{value.id}")
      refute has_element?(lv, "#group-values-feed[data-focus-value-id]")

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/values?value=#{value.id}")

      assert has_element?(lv, "#value-#{value.id}")
      assert has_element?(lv, "#group-values-feed[data-focus-value-id='#{value.id}']")

      # Only a window of values after it loads; the rest comes page by page.
      assert has_element?(lv, "#group-values-feed[data-has-newer='true']")
      refute has_element?(lv, "#group-values-list", "later 25")

      lv
      |> element("#group-values-load-newer")
      |> render_click()

      assert has_element?(lv, "#group-values-list", "later 25")
      refute has_element?(lv, "#group-values-load-newer")
      assert has_element?(lv, "#group-values-feed[data-has-newer='false']")
    end

    test "a reply quote loads the chat around a value that is not in the feed", %{
      conn: conn,
      account: account,
      member: member,
      group: group,
      value: value
    } do
      for n <- 1..25 do
        {:ok, _later} = Social.create_value(member, group, %{"content" => "later #{n}"})
      end

      {:ok, reply} =
        Social.create_value(member, group, %{"content" => "late reply", "parent_id" => value.id})

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/values")

      assert has_element?(lv, ~s(#value-reply-quote-#{reply.id}[phx-click*="potok:show-value"]))
      refute has_element?(lv, "#value-#{value.id}")

      render_hook(lv, "show_value", %{"id" => value.id})

      assert_push_event(lv, "show_value", %{id: value_id})
      assert value_id == value.id
      assert has_element?(lv, "#value-#{value.id}")
      refute has_element?(lv, "#value-#{reply.id}")
      assert has_element?(lv, "#group-values-load-newer")

      # A value already in the feed is only scrolled to.
      render_hook(lv, "show_value", %{"id" => value.id})
      assert_push_event(lv, "show_value", %{id: ^value_id})

      render_hook(lv, "jump_to_latest_values", %{})

      assert_push_event(lv, "scroll_values_to_latest", %{force: true})
      assert has_element?(lv, "#value-#{reply.id}")
      refute has_element?(lv, "#group-values-load-newer")
    end

    test "a quote of a value that is gone explains it", %{lv: lv, value: value} do
      render_hook(lv, "show_value", %{"id" => value.id + 1_000_000})

      refute_push_event(lv, "show_value", %{})
      assert render(lv) =~ "The original message is no longer available."
    end

    test "a feed showing earlier values waits for others' values but not the viewer's", %{
      conn: conn,
      account: account,
      member: member,
      group: group,
      value: value
    } do
      for n <- 1..25 do
        {:ok, _later} = Social.create_value(member, group, %{"content" => "later #{n}"})
      end

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/values?value=#{value.id}")

      {:ok, theirs} = Social.create_value(member, group, %{"content" => "theirs"})

      assert_push_event(lv, "scroll_values_to_latest", %{force: false})
      refute has_element?(lv, "#value-#{theirs.id}")
      assert has_element?(lv, "#group-values-feed[data-has-newer='true']")

      lv
      |> form("#group-value-form", value: %{content: "mine"})
      |> render_submit()

      assert_push_event(lv, "scroll_values_to_latest", %{force: true})
      assert has_element?(lv, "#value-#{theirs.id}")
      assert has_element?(lv, "#group-values-list", "mine")
      refute has_element?(lv, "#value-#{value.id}")
      assert has_element?(lv, "#group-values-feed[data-has-newer='false']")
    end

    test "the feed keeps at most 200 values", %{
      conn: conn,
      account: account,
      profile: profile,
      member: member,
      group: group,
      value: value
    } do
      ids = [value.id | insert_values!(member, group, 229)]
      # Read, so the chat opens on the newest and not at the unread divider.
      :ok = Social.mark_group_values_read(profile, group)

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{group.id}/values")

      for _page <- 1..9, do: lv |> element("#group-values-load-more") |> render_click()

      assert feed_value_count(lv) == 200
      assert has_element?(lv, "#value-#{Enum.at(ids, 30)}")

      # A new value at the bottom drops the oldest one at the top.
      {:ok, theirs} = Social.create_value(member, group, %{"content" => "theirs"})

      assert feed_value_count(lv) == 200
      assert has_element?(lv, "#value-#{theirs.id}")
      refute has_element?(lv, "#value-#{Enum.at(ids, 30)}")

      # An earlier page at the top drops as many of the newest at the bottom.
      lv |> element("#group-values-load-more") |> render_click()

      assert feed_value_count(lv) == 200
      assert has_element?(lv, "#value-#{Enum.at(ids, 11)}")
      refute has_element?(lv, "#value-#{theirs.id}")
      assert has_element?(lv, "#group-values-feed[data-has-newer='true']")

      lv |> element("#group-values-load-newer") |> render_click()

      assert feed_value_count(lv) == 200
      assert has_element?(lv, "#value-#{theirs.id}")
      refute has_element?(lv, "#value-#{Enum.at(ids, 11)}")
      assert has_element?(lv, "#group-values-feed[data-has-newer='false']")
    end

    test "a link to a value outside the chat opens it at the newest", %{
      conn: conn,
      account: account,
      profile: profile,
      group: group,
      value: value
    } do
      other_group = create_child_group!(profile, "reply-live-other")
      {:ok, elsewhere} = Social.create_value(profile, other_group, %{"content" => "elsewhere"})

      for param <- ["abc", to_string(elsewhere.id)] do
        {:ok, lv, _html} =
          conn
          |> log_in_account(account)
          |> live(~p"/groups/#{group.id}/values?value=#{param}")

        assert has_element?(lv, "#value-#{value.id}")
        refute has_element?(lv, "#group-values-feed[data-focus-value-id]")
      end
    end

    test "the feed follows the viewer's own values, not others'", %{
      lv: lv,
      member: member,
      group: group
    } do
      assert has_element?(lv, "#group-values-jump-latest")

      lv
      |> form("#group-value-form", value: %{content: "mine"})
      |> render_submit()

      assert_push_event(lv, "scroll_values_to_latest", %{force: true})

      {:ok, _theirs} = Social.create_value(member, group, %{"content" => "theirs"})

      assert_push_event(lv, "scroll_values_to_latest", %{force: false})
    end

    test "direct conversations offer inline replies but no threads", %{
      conn: conn,
      account: account,
      profile: profile,
      member: member
    } do
      {:ok, direct} = Social.get_or_create_direct_group(profile, member)
      {:ok, direct_value} = Social.create_value(member, direct, %{"content" => "hi there"})

      {:ok, direct_lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{direct.id}/values")

      assert has_element?(direct_lv, value_action(direct_value.id, "reply"))
      refute has_element?(direct_lv, value_action(direct_value.id, "thread"))
    end
  end

  describe "member inheritance" do
    setup do
      account = account_fixture()

      {:ok, owner} =
        Social.create_profile_for_account(account, %{
          username: "inh-ui-owner",
          profile_picture_url: nil,
          description: "",
          description_format: :markdown,
          sharing: :unique
        })

      parent = create_child_group!(owner, "inh-ui-parent")
      member = add_group_member!(owner, parent, "inh-ui-member")

      %{account: Accounts.get_account!(account.id), owner: owner, parent: parent, member: member}
    end

    test "the create form offers inheritance in sub-groups, not in the root group", %{
      conn: conn,
      account: account,
      owner: owner,
      parent: parent,
      member: member
    } do
      conn = log_in_account(conn, account)

      {:ok, root_lv, _html} = live(conn, ~p"/groups/#{Social.get_root_group!().id}/create_group")
      refute has_element?(root_lv, "#group-create-inherits-members")

      {:ok, lv, _html} = live(conn, ~p"/groups/#{parent.id}/create_group")
      assert has_element?(lv, "#group-create-inherits-members input[type='checkbox']")

      lv
      |> form("#group-create-form", %{
        "group" => %{"name" => "inh-ui-child", "description" => "", "inherits_members" => "true"}
      })
      |> render_submit()

      child =
        parent
        |> Social.list_child_groups_for_profile(owner, limit: 20)
        |> Enum.find(&(&1.name == "inh-ui-child"))

      assert child.inherits_members
      assert Social.member_of_group?(member, child)
    end

    test "the edit form switches inheritance, locked on for threads", %{
      conn: conn,
      account: account,
      owner: owner,
      parent: parent,
      member: member
    } do
      conn = log_in_account(conn, account)
      child = create_sub_group!(owner, parent, "inh-ui-edit")

      {:ok, parent_lv, _html} = live(conn, ~p"/groups/#{parent.id}/edit_group")
      refute has_element?(parent_lv, "#group-edit-inherits-members")

      {:ok, lv, _html} = live(conn, ~p"/groups/#{child.id}/edit_group")

      lv
      |> form("#group-edit-form", %{"group" => %{"inherits_members" => "true"}})
      |> render_submit()

      assert Social.member_of_group?(member, child)

      {:ok, value} = Social.create_value(owner, parent, %{"content" => "thread me"})
      {:ok, thread} = Social.get_or_create_value_thread(owner, parent, value, %{"name" => "t"})

      {:ok, thread_lv, _html} = live(conn, ~p"/groups/#{thread.id}/edit_group")

      assert has_element?(
               thread_lv,
               "#group-edit-inherits-members input[type='checkbox'][disabled]"
             )
    end

    test "inherited members can be neither removed nor have parent roles taken", %{
      conn: conn,
      account: account,
      owner: owner,
      parent: parent,
      member: member
    } do
      {:ok, _manifest} = Social.create_own_group_manifest(owner, parent)
      {:ok, helpers} = Social.create_group_role(owner, parent, %{"name" => "helpers"})
      {:ok, _} = Social.assign_group_member_role(owner, parent, member.id, helpers.key)

      child = create_sub_group!(owner, parent, "inh-ui-members", %{"inherits_members" => "true"})
      direct = add_group_member!(owner, child, "inh-ui-direct")

      {:ok, lv, _html} =
        conn
        |> log_in_account(account)
        |> live(~p"/groups/#{child.id}/members")

      assert has_element?(lv, "#member-#{member.id}-inherited")
      refute has_element?(lv, "#group-remove-member-#{member.id}")
      assert has_element?(lv, "#member-#{member.id}-role-#{helpers.key}[disabled]")
      refute has_element?(lv, "#member-#{member.id}-role-admin[disabled]")

      refute has_element?(lv, "#member-#{direct.id}-inherited")
      assert has_element?(lv, "#group-remove-member-#{direct.id}")
    end

    test "the create form inherits members by the group's roles", %{
      conn: conn,
      account: account,
      owner: owner,
      parent: parent,
      member: member
    } do
      {:ok, _manifest} = Social.create_own_group_manifest(owner, parent)
      {:ok, council} = Social.create_group_role(owner, parent, %{"name" => "savet"})
      {:ok, _} = Social.assign_group_member_role(owner, parent, member.id, council.key)
      other = add_group_member!(owner, parent, "inh-ui-other")

      {:ok, lv, _html} =
        conn |> log_in_account(account) |> live(~p"/groups/#{parent.id}/create_group")

      lv
      |> form("#group-create-form", %{"group" => %{"inherits_members" => "true"}})
      |> render_change()

      assert has_element?(lv, "#group-create-inherit-roles-#{council.key}")
      assert has_element?(lv, "#group-create-inherit-roles-admin")
      refute has_element?(lv, "#group-create-inherit-roles-everyone")

      lv
      |> form("#group-create-form", %{
        "group" => %{
          "name" => "inh-ui-council",
          "description" => "",
          "inherits_members" => "true",
          "inherit_role_keys" => [council.key]
        }
      })
      |> render_submit()

      child =
        parent
        |> Social.list_child_groups_for_profile(owner, limit: 20)
        |> Enum.find(&(&1.name == "inh-ui-council"))

      assert child.inherit_role_keys == [council.key]
      assert Social.member_of_group?(member, child)
      refute Social.member_of_group?(other, child)
    end

    test "the edit form offers the parent's roles while inheriting, and narrowing sends away who does not fit",
         %{conn: conn, account: account, owner: owner, parent: parent, member: member} do
      {:ok, _manifest} = Social.create_own_group_manifest(owner, parent)
      {:ok, council} = Social.create_group_role(owner, parent, %{"name" => "savet"})
      {:ok, _} = Social.assign_group_member_role(owner, parent, member.id, council.key)
      other = add_group_member!(owner, parent, "inh-ui-other")

      child = create_sub_group!(owner, parent, "inh-ui-narrow", %{"inherits_members" => "true"})
      {:ok, _manifest} = Social.create_own_group_manifest(owner, child)
      {:ok, local} = Social.create_group_role(owner, child, %{"name" => "lokalni"})
      assert Social.member_of_group?(other, child)

      {:ok, lv, _html} =
        conn |> log_in_account(account) |> live(~p"/groups/#{child.id}/edit_group")

      assert has_element?(lv, "#group-edit-inherit-roles-#{council.key}")
      refute has_element?(lv, "#group-edit-inherit-roles-#{local.key}")
      refute has_element?(lv, "#group-edit-inherit-roles-everyone")

      lv
      |> form("#group-edit-form", %{"group" => %{"inherits_members" => "false"}})
      |> render_change()

      refute has_element?(lv, "#group-edit-inherit-roles")

      lv
      |> form("#group-edit-form", %{"group" => %{"inherits_members" => "true"}})
      |> render_change()

      lv
      |> form("#group-edit-form", %{
        "group" => %{"inherits_members" => "true", "inherit_role_keys" => [council.key]}
      })
      |> render_submit()

      assert Social.member_of_group?(member, child)
      refute Social.member_of_group?(other, child)

      # A parent member added here directly, without the role, is no inherited member.
      {:ok, invitation} = Social.invite_profile_to_group(owner, child, other)
      {:ok, _accepted} = Social.accept_group_invitation(invitation, other)

      {:ok, members_lv, _html} =
        conn |> log_in_account(account) |> live(~p"/groups/#{child.id}/members")

      assert has_element?(members_lv, "#member-#{member.id}-inherited")
      refute has_element?(members_lv, "#member-#{other.id}-inherited")
      assert has_element?(members_lv, "#group-remove-member-#{other.id}")
    end
  end

  defp create_sub_group!(profile, parent, name, attrs \\ %{}) do
    {:ok, group} =
      Social.create_group(
        profile,
        parent,
        Map.merge(
          %{"name" => name, "description" => "", "description_format" => :markdown},
          attrs
        )
      )

    group
  end

  defp create_child_group!(profile, name, attrs \\ %{}) do
    root_group = Social.get_root_group!()

    group_attrs =
      Map.merge(
        %{
          "name" => name,
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false
        },
        Map.new(attrs, fn {key, value} -> {to_string(key), value} end)
      )

    {:ok, group} =
      Social.create_group(profile, root_group, group_attrs)

    group
  end

  defp add_group_member!(owner_profile, group, username) do
    account = account_fixture()

    {:ok, profile} =
      Social.create_profile_for_account(account, %{
        username: username,
        profile_picture_url: nil,
        description: "",
        description_format: :markdown,
        sharing: :unique
      })

    {:ok, invitation} = Social.invite_profile_to_group(owner_profile, group, profile)
    {:ok, _accepted_invitation} = Social.accept_group_invitation(invitation, profile)

    profile
  end

  # Many chat values in one insert, without the broadcasts of `create_value`.
  # Returns their ids, oldest first.
  defp insert_values!(creator, group, count) do
    now = DateTime.utc_now(:second)

    rows =
      for n <- 1..count do
        %{
          content: "bulk #{n}",
          content_format: :markdown,
          is_data: false,
          mentions: %{},
          mentioned_profile_ids: [],
          creator_id: creator.id,
          group_id: group.id,
          inserted_at: now,
          updated_at: now
        }
      end

    {^count, values} = Repo.insert_all(Value, rows, returning: [:id])
    values |> Enum.map(& &1.id) |> Enum.sort()
  end

  defp feed_value_count(lv) do
    lv
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#group-values-list > [id^='value-']")
    |> Enum.count()
  end

  defp thread_unread_shown?(lv, thread, count) do
    lv
    |> element("#group-thread-unread-style")
    |> render() =~ ~s(#value-thread-unread-#{thread.id}::after{content:"#{count}"})
  end

  defp shown_online?(lv, profile_id) do
    lv
    |> element("#group-presence-style")
    |> render() =~ ".presence-p#{profile_id}{"
  end

  defp pad_2(value) do
    value
    |> Integer.to_string()
    |> String.pad_leading(2, "0")
  end

  defp child_group_dom_ids(lv) do
    lv
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#group-children-list > li")
    |> LazyHTML.attribute("id")
  end

  defp eventually(fun, attempts \\ 20)

  defp eventually(fun, attempts) when attempts <= 1, do: fun.()

  defp eventually(fun, attempts) do
    if fun.() do
      true
    else
      receive do
      after
        25 -> eventually(fun, attempts - 1)
      end
    end
  end
end
