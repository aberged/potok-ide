defmodule PotokIde.Social.GroupPresetsTest do
  # The test of the failed second step locks the groups table with a trigger.
  use PotokIde.DataCase, async: false

  import Ecto.Query, only: [from: 2]
  import PotokIde.EventsFixtures

  alias PotokIde.Repo
  alias PotokIde.Social
  alias PotokIde.Social.{Access, Group, GroupManifest, GroupPresets}

  @feed_build "priv/apps/feed.html"
  @feed_creator_build "priv/apps/feed_creator.html"
  @polls_build "priv/apps/glasanje.html"
  @forms_build "priv/apps/forme.html"
  @map_build "priv/apps/mapa.html"
  @orders_build "priv/apps/narucivanje.html"
  @budget_build "priv/apps/budzet.html"
  @projects_build "priv/apps/projekti.html"
  @site_build "priv/apps/sajt.html"
  @flyers_build "priv/apps/flajeri.html"

  setup do
    {_account, owner} = account_with_profile!("preset-owner")
    {_account, member} = account_with_profile!("preset-member")
    {_account, outsider} = account_with_profile!("preset-outsider")

    root = Social.get_root_group!()
    parent = group_with_members!(owner, [member], %{"is_public" => true})

    %{owner: owner, member: member, outsider: outsider, root: root, parent: parent}
  end

  defp create(ctx, preset, choices \\ %{}, parent \\ nil) do
    parent = parent || ctx.parent

    Social.create_group_from_preset(
      ctx.owner,
      parent,
      preset,
      Map.merge(
        Map.merge(GroupPresets.defaults(preset, parent), %{"name" => "Nova grupa"}),
        choices
      )
    )
  end

  defp group_named?(name), do: Repo.exists?(from(g in Group, where: g.name == ^name))

  describe "a preset" do
    test "chat opens on the messages, for the members of the parent", ctx do
      assert {:ok, %{group: group, feed: nil}} = create(ctx, "chat")

      assert group.home_page == :chat
      assert group.inherits_members
      refute group.is_public
      refute group.uses_api
      assert Access.can?(ctx.member, group, :post_values)
    end

    test "folder opens on its sub-groups", ctx do
      assert {:ok, %{group: group}} = create(ctx, "folder")

      assert group.home_page == :subgroups
      assert group.inherits_members
      refute group.is_public
    end

    test "page opens on its description", ctx do
      assert {:ok, %{group: group}} = create(ctx, "page")

      assert group.home_page == :description
      refute group.uses_api
    end

    test "polls open on the app, for members who start polls in it", ctx do
      assert {:ok, %{group: group} = created} = create(ctx, "polls")

      assert group.uses_api
      assert group.home_page == :description
      assert group.description_format == :html
      assert group.description == File.read!(@polls_build)
      refute group.is_public
      refute Map.has_key?(created, :feed) and created.feed

      assert Access.can?(ctx.member, group, :create_polls)
    end

    test "a form opens on its app, closed, with no file groups until it needs them", ctx do
      assert {:ok, %{group: group}} = create(ctx, "questionnaire")

      assert group.uses_api
      assert group.home_page == :description
      assert group.description_format == :html
      assert group.description == File.read!(@forms_build)
      refute group.is_public
      assert Social.list_child_groups(group) == []
    end

    test "a map opens on its app, closed, and its places are its sub-groups", ctx do
      assert {:ok, %{group: group, feed: nil}} = create(ctx, "map")

      assert group.uses_api
      assert group.preset == :map
      assert group.home_page == :description
      assert group.description == File.read!(@map_build)
      refute group.is_public
      assert GroupPresets.shown(group) == :map
      assert Access.can?(ctx.member, group, :create_subgroups)
    end

    test "ordering opens on its app, closed, for the members of the parent", ctx do
      assert {:ok, %{group: group, feed: nil}} = create(ctx, "orders")

      assert group.uses_api
      assert group.preset == :orders
      assert group.home_page == :description
      assert group.description_format == :html
      assert group.description == File.read!(@orders_build)
      assert group.inherits_members
      refute group.is_public
      assert GroupPresets.shown(group) == :orders
      assert Social.list_child_groups(group) == []
    end

    test "a budget opens on its app, closed, for the members of the parent", ctx do
      assert {:ok, %{group: group, feed: nil}} = create(ctx, "budget")

      assert group.uses_api
      assert group.preset == :budget
      assert group.home_page == :description
      assert group.description_format == :html
      assert group.description == File.read!(@budget_build)
      assert group.description =~ ~s(<meta name="potok-app" content="potok-budzet">)
      assert group.inherits_members
      refute group.is_public
      assert GroupPresets.shown(group) == :budget
      assert Social.list_child_groups(group) == []
    end

    test "a site opens on its app, public under a public parent, with a `.site` for its sections",
         ctx do
      assert GroupPresets.defaults("site", ctx.parent)["is_public"]

      assert {:ok, %{group: group, feed: nil, site: %Group{} = dot_site}} =
               create(ctx, "site", GroupPresets.defaults("site", ctx.parent))

      assert group.uses_api
      assert group.preset == :site
      assert group.home_page == :description
      assert group.description_format == :html
      assert group.description == File.read!(@site_build)
      assert group.description =~ ~s(<meta name="potok-app" content="potok-sajt">)
      assert group.is_public
      refute group.description_for_guests
      assert GroupPresets.shown(group) == :site
      assert [%{id: id}] = Social.list_child_groups(group)
      assert id == dot_site.id

      # A plain folder, public with the site, that takes its members and uses
      # its manifest as it is, so a role made in the site later counts there.
      assert dot_site.name == ".site"
      assert dot_site.parent_id == group.id
      assert dot_site.home_page == :subgroups
      refute dot_site.uses_api
      assert dot_site.is_public
      assert dot_site.inherits_members
      assert is_nil(dot_site.preset)
      refute Repo.exists?(from(m in GroupManifest, where: m.group_id == ^dot_site.id))
      assert Social.member_of_group?(ctx.member, dot_site)

      {:ok, _manifest} = Social.create_own_group_manifest(ctx.owner, group)
      {:ok, role} = Social.create_group_role(ctx.owner, group, %{"name" => "urednik"})

      {:ok, _role} =
        Social.set_group_role_permission(ctx.owner, group, role.key, :edit_group, :allow)

      {:ok, _} = Social.assign_group_member_role(ctx.owner, group, ctx.member.id, role.key)
      assert Access.can?(ctx.member, Social.get_group!(dot_site.id), :edit_group)

      closed = group_with_members!(ctx.owner, [], %{"is_public" => false})
      refute GroupPresets.defaults("site", closed)["is_public"]
    end

    test "a board of projects opens on its app, closed, for the members of the parent", ctx do
      assert {:ok, %{group: group, feed: nil}} = create(ctx, "projekti")

      assert group.uses_api
      assert group.preset == :projekti
      assert group.home_page == :description
      assert group.description_format == :html
      assert group.description == File.read!(@projects_build)
      assert group.description =~ ~s(<meta name="potok-app" content="potok-projekti">)
      assert group.inherits_members
      refute group.is_public
      assert GroupPresets.shown(group) == :projekti
      assert Social.list_child_groups(group) == []
    end

    test "flyers open on their app, closed, for the members of the parent", ctx do
      assert {:ok, %{group: group, feed: nil}} = create(ctx, "flajeri")

      assert group.uses_api
      assert group.preset == :flajeri
      assert group.home_page == :description
      assert group.description_format == :html
      assert group.description == File.read!(@flyers_build)
      assert group.description =~ ~s(<meta name="potok-app" content="potok-flajeri">)
      assert group.inherits_members
      refute group.is_public
      assert GroupPresets.shown(group) == :flajeri
      assert Social.list_child_groups(group) == []
    end

    test "takes from the viewer only what is theirs to pick", ctx do
      assert {:ok, %{group: group}} =
               create(ctx, "chat", %{
                 "uses_api" => "true",
                 "description" => "<script></script>",
                 "home_page" => "description",
                 "parent_id" => ctx.root.id
               })

      refute group.uses_api
      assert group.home_page == :chat
      assert group.parent_id == ctx.parent.id
    end

    test "keeps a description of the viewer's own, but never as an app's code", ctx do
      written = %{"description" => "<p>Rupa</p>", "description_format" => "html"}

      assert {:ok, %{group: page}} = create(ctx, "page", Map.put(written, "uses_api", "true"))
      assert page.description == "<p>Rupa</p>"
      assert page.description_format == :html
      refute page.uses_api

      assert {:ok, %{group: map}} = create(ctx, "map", written)
      assert map.uses_api
      assert map.description == File.read!(@map_build)
    end
  end

  describe "the picture a group starts with" do
    defp picture_of(%Group{id: id}),
      do: Repo.one(from(g in Group, where: g.id == ^id, select: g.group_picture_url))

    test "is its kind's icon, a PNG of its own for each kind", ctx do
      pictures =
        for key <- GroupPresets.keys() do
          assert {:ok, %{group: group}} = create(ctx, key, %{"name" => "Slika #{key}"})
          assert "data:image/png;base64," <> base64 = picture = picture_of(group)
          assert <<0x89, "PNG", _rest::binary>> = Base.decode64!(base64)
          assert picture == GroupPresets.picture(key)
          picture
        end

      assert length(Enum.uniq(pictures)) == length(GroupPresets.keys())
    end

    test "is none for what comes with a feed, for a group made by hand, or when asked", ctx do
      assert {:ok, %{feed: feed}} = create(ctx, "feed", %{"name" => "Vesti sa slikom"})
      assert picture_of(feed) == nil

      {:ok, by_hand} = Social.create_group(ctx.owner, ctx.parent, %{"name" => "Rukom"})
      assert picture_of(by_hand) == nil

      assert {:ok, %{group: imported}} =
               Social.create_group_from_preset(
                 ctx.owner,
                 ctx.parent,
                 "page",
                 %{"name" => "Uvezena"},
                 %{},
                 picture: false
               )

      assert picture_of(imported) == nil
    end

    test "is the group's own: the viewer cannot send one in its place", ctx do
      assert {:ok, %{group: group}} =
               create(ctx, "chat", %{"group_picture_url" => "https://example.com/x.png"})

      assert picture_of(group) == GroupPresets.picture("chat")
    end
  end

  describe "the preset a group keeps" do
    test "is the one it was made from, and what comes with a feed keeps none", ctx do
      for key <- GroupPresets.keys() do
        assert {:ok, %{group: group}} = create(ctx, key, %{"name" => "Iz #{key}"})

        assert Repo.get!(Group, group.id).preset == String.to_existing_atom(key)
      end

      assert {:ok, %{feed: feed}} = create(ctx, "feed", %{"name" => "Drugi feed"})
      assert Repo.get!(Group, feed.id).preset == nil
    end

    test "is nobody's to set by hand", ctx do
      assert {:ok, group} =
               Social.create_group(ctx.owner, ctx.parent, %{
                 "name" => "Ručno",
                 "preset" => "feed"
               })

      assert group.preset == nil

      assert {:ok, %{group: chat}} = create(ctx, "chat")

      assert {:ok, chat} =
               Social.update_group(ctx.owner, chat, %{"name" => "Chat", "preset" => "feed"})

      assert Repo.get!(Group, chat.id).preset == :chat
    end

    test "shows while the group still fits it" do
      assert GroupPresets.shown(%Group{preset: :feed, uses_api: true}) == :feed
      assert GroupPresets.shown(%Group{preset: :polls, uses_api: true}) == :polls
      assert GroupPresets.shown(%Group{preset: :questionnaire, uses_api: true}) == :questionnaire
      assert GroupPresets.shown(%Group{preset: :chat, uses_api: false}) == :chat
      assert GroupPresets.shown(%Group{preset: :page, uses_api: false}) == :page

      # An app turned off, or one pasted into a chat.
      assert GroupPresets.shown(%Group{preset: :feed, uses_api: false}) == nil
      assert GroupPresets.shown(%Group{preset: :chat, uses_api: true}) == nil

      assert GroupPresets.shown(%Group{preset: nil, uses_api: true}) == nil
      assert GroupPresets.shown(%{name: "no preset loaded"}) == nil
    end

    test "is one the column takes" do
      assert GroupPresets.keys() == Enum.map(Ecto.Enum.values(Group, :preset), &Atom.to_string/1)
    end
  end

  describe "a feed" do
    test "is a group with Feed and a .feed with FeedCreator", ctx do
      assert {:ok, %{group: group, feed: feed}} = create(ctx, "feed")

      assert group.uses_api
      assert group.home_page == :description
      assert group.description == File.read!(@feed_build)

      assert feed.name == ".feed"
      assert feed.parent_id == group.id
      assert feed.uses_api
      assert feed.description_format == :html
      assert feed.description == File.read!(@feed_creator_build)
    end

    # What `audience.ts` of FeedCreator checks, and warns about when it fails.
    test "leaves FeedCreator nothing to warn about", ctx do
      assert {:ok, %{group: group, feed: feed}} = create(ctx, "feed")

      assert group.is_public
      assert feed.is_public
      assert feed.inherits_members
      assert Social.member_of_group?(ctx.member, feed)

      refute Access.can?(ctx.member, feed, :create_subgroups)
      assert Access.can?(ctx.owner, feed, :create_subgroups)
      assert Access.can?(ctx.owner, feed, :edit_group)
      assert Access.can?(ctx.member, group, :create_subgroups)
    end

    test "a closed one has a closed .feed", ctx do
      assert {:ok, %{group: group, feed: feed}} = create(ctx, "feed", %{"is_public" => "false"})

      refute group.is_public
      refute feed.is_public
    end

    test "works at the top, where the group itself cannot inherit", ctx do
      assert {:ok, %{group: group, feed: feed}} = create(ctx, "feed", %{}, ctx.root)

      assert group.is_public
      refute group.inherits_members
      assert feed.inherits_members
    end

    test "stands whole or not at all, and nobody hears of it before", ctx do
      Repo.query!("""
      CREATE FUNCTION refuse_dot_feed() RETURNS trigger AS $$
      BEGIN
        IF NEW.name = '.feed' THEN RAISE EXCEPTION 'no feed'; END IF;
        RETURN NEW;
      END
      $$ LANGUAGE plpgsql
      """)

      Repo.query!("""
      CREATE TRIGGER refuse_dot_feed BEFORE INSERT ON groups
      FOR EACH ROW EXECUTE FUNCTION refuse_dot_feed()
      """)

      Social.subscribe_group(ctx.parent)

      assert_raise Postgrex.Error, fn -> create(ctx, "feed", %{"name" => "Pola feeda"}) end

      refute group_named?("Pola feeda")
      refute_received {:group_updated, _group_id}
      refute_received {:child_group_changed, _group_id, _child}
    end
  end

  describe "who starts from what" do
    test "only a feed and a site are public", ctx do
      for preset <- GroupPresets.keys() -- ["feed", "site"] do
        refute GroupPresets.defaults(preset, ctx.parent)["is_public"]
      end

      for preset <- ["feed", "site"] do
        assert GroupPresets.defaults(preset, ctx.parent)["is_public"]
        assert GroupPresets.defaults(preset, ctx.root)["is_public"]
      end
    end

    test "a feed under a closed group stays closed", ctx do
      closed = group_with_members!(ctx.owner, [], %{"is_public" => false})

      refute GroupPresets.defaults("feed", closed)["is_public"]
    end

    test "nothing inherits at the top", ctx do
      for preset <- GroupPresets.keys() do
        refute GroupPresets.defaults(preset, ctx.root)["inherits_members"]
        assert GroupPresets.defaults(preset, ctx.parent)["inherits_members"]
      end
    end
  end

  describe "what stands in the way" do
    test "no group without a name", ctx do
      assert {:error, %Ecto.Changeset{} = changeset} = create(ctx, "feed", %{"name" => ""})

      assert Keyword.has_key?(changeset.errors, :name)
      refute group_named?(".feed")
    end

    test "only members of the parent create in it", ctx do
      assert {:error, :not_a_member_of_parent_group} =
               Social.create_group_from_preset(ctx.outsider, ctx.parent, "feed", %{
                 "name" => "Tuđ feed"
               })

      refute group_named?("Tuđ feed")
    end

    test "no map in the root, which has a map of its own", ctx do
      refute "map" in GroupPresets.keys_for(ctx.root)
      assert "map" in GroupPresets.keys_for(ctx.parent)

      assert {:error, :preset_not_allowed} = create(ctx, "map", %{"name" => "Mapa"}, ctx.root)
      refute group_named?("Mapa")

      assert {:ok, %{group: %Group{preset: :map}}} = create(ctx, "map", %{"name" => "Mapa"})
    end

    test "ordering in the root too, where it inherits no one", ctx do
      assert "orders" in GroupPresets.keys_for(ctx.root)

      assert {:ok, %{group: %Group{preset: :orders} = group}} =
               create(ctx, "orders", %{"name" => "Zajednička nabavka"}, ctx.root)

      refute group.inherits_members
    end

    test "a site in the root too", ctx do
      assert "site" in GroupPresets.keys_for(ctx.root)

      assert {:ok, %{group: %Group{preset: :site} = group}} =
               create(ctx, "site", %{"name" => "Sajt MZ"}, ctx.root)

      refute group.inherits_members
    end

    # A group sends notices to its followers instead (`PotokIde.Notices`).
    test "no announcements any more", ctx do
      refute "announcements" in GroupPresets.keys()
      refute "announcements" in GroupPresets.filter_keys()

      assert {:error, :preset_not_allowed} =
               Social.create_group_from_preset(ctx.owner, ctx.parent, "announcements", %{
                 "name" => "Oglasna tabla"
               })

      refute group_named?("Oglasna tabla")
    end

    test "nor those who lost the right to", ctx do
      {:ok, _manifest} = Social.create_own_group_manifest(ctx.owner, ctx.parent)

      {:ok, _role} =
        Social.set_group_role_permission(
          ctx.owner,
          ctx.parent,
          "everyone",
          :create_subgroups,
          :neutral
        )

      assert {:error, :not_permitted} =
               Social.create_group_from_preset(ctx.member, ctx.parent, "chat", %{
                 "name" => "Bez prava"
               })
    end
  end

  test "the news of a new group goes out", ctx do
    Social.subscribe_group(ctx.parent)
    parent_id = ctx.parent.id

    assert {:ok, %{group: created}} = create(ctx, "chat")
    created_id = created.id

    assert_received {:child_group_changed, ^parent_id, %{id: ^created_id, change: :created}}
  end

  test "the builds of both apps are in place" do
    assert File.read!(@feed_build) =~ "potok"
    assert File.read!(@feed_creator_build) =~ "potok"
  end
end
