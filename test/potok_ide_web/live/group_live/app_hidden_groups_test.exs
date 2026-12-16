defmodule PotokIdeWeb.GroupLive.AppHiddenGroupsTest do
  @moduledoc """
  An app that is not one of Potok's builds gets a closed sub-group only when
  everyone who may edit the app sees that sub-group too, whoever looks at the
  app (`PotokIde.Social.AppViewer`). Potok's own builds get what their viewer
  sees.

  Not async: the threshold of a big map is lowered for the whole app
  (`:app_max_places`).
  """
  use PotokIdeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import PotokIde.EventsFixtures, only: [account_with_profile!: 1, add_member!: 3]

  alias PotokIde.Repo
  alias PotokIde.Social
  alias PotokIde.Social.{AppBuilds, Group}

  @serbia [18.8, 41.8, 23.1, 46.2]
  @belgrade {44.80, 20.40}
  @nis {43.32, 21.90}

  # The owner and the editor may edit the app. Both see `open` and `shared`,
  # only the owner sees `hidden` and what is in it.
  setup do
    {owner_account, owner} = account_with_profile!("hid-owner")
    {editor_account, editor} = account_with_profile!("hid-editor")
    {_member_account, member} = account_with_profile!("hid-member")

    app =
      group!(owner, Social.get_root_group!(), "hid-app", %{
        "description" => "<p>someone's own</p>",
        "description_format" => :html,
        "uses_api" => true,
        "is_public" => true
      })

    for profile <- [editor, member], do: add_member!(owner, app, profile)
    role = editors_role!(owner, app, [editor])

    open = group!(owner, app, "open", place(@belgrade, %{"is_public" => true}))
    shared = group!(owner, app, "shared", place(@belgrade))
    add_member!(owner, shared, editor)
    hidden = group!(owner, app, "hidden", place(@nis, %{"pin_icon" => "warning"}))

    %{
      owner_account: owner_account,
      owner: owner,
      editor_account: editor_account,
      editor: editor,
      role: role,
      app: app,
      open: open,
      shared: shared,
      hidden: hidden
    }
  end

  defp group!(owner, parent, name, attrs) do
    {:ok, group} =
      Social.create_group(
        owner,
        parent,
        Map.merge(
          %{"name" => name, "description" => "about", "description_format" => :markdown},
          attrs
        )
      )

    group
  end

  defp place({lat, lng}, attrs \\ %{}),
    do: Map.merge(%{"latitude" => lat, "longitude" => lng}, attrs)

  defp editors_role!(owner, group, profiles) do
    {:ok, _manifest} = Social.create_own_group_manifest(owner, group)
    {:ok, role} = Social.create_group_role(owner, group, %{"name" => "urednik"})

    for permission <- [:edit_group, :create_subgroups] do
      {:ok, _role} =
        Social.set_group_role_permission(owner, group, role.key, permission, :allow)
    end

    for profile <- profiles do
      {:ok, _assignment} = Social.assign_group_member_role(owner, group, profile.id, role.key)
    end

    role
  end

  # Puts `html` in place of the app's, past the form.
  defp run_html!(group, html) do
    group |> Ecto.Changeset.change(description: html) |> Repo.update!()
  end

  defp open_app(ctx, account \\ nil) do
    {:ok, view, _html} =
      ctx.conn
      |> log_in_account(account || ctx.owner_account)
      |> live(~p"/groups/#{ctx.app.id}/group_home")

    view
  end

  defp call(view, method, params \\ %{}) do
    render_hook(view, "app_api", %{"method" => method, "params" => params})
    assert_reply(view, reply)
    reply
  end

  defp frame_key(view) do
    [key] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#group-app-frame")
      |> LazyHTML.attribute("data-frame-key")

    key
  end

  defp names(%{ok: true, groups: groups}), do: groups |> Enum.map(& &1.name) |> Enum.sort()
  defp names(%{ok: true, places: places}), do: places |> Enum.map(& &1.name) |> Enum.sort()

  describe "an app of someone's own" do
    test "lists the sub-groups every editor sees, and tells nothing of the others", ctx do
      view = open_app(ctx)

      assert names(call(view, "list_children")) == ~w(open shared)

      for method <- ~w(get_subgroup get_child) do
        assert %{ok: true} = call(view, method, %{"id" => ctx.shared.id})
        assert %{ok: false, error: "not_found"} = call(view, method, %{"id" => ctx.hidden.id})
      end

      # Around a group it does not get, the list is its first page.
      reply = call(view, "list_children", %{"around_id" => ctx.hidden.id})
      assert names(reply) == ~w(open shared)
      refute reply.has_newer
    end

    test "gets nothing from under such a group, by its id, its name or a search", ctx do
      inside = group!(ctx.owner, ctx.hidden, "inside words", %{"is_public" => true})
      seen = group!(ctx.owner, ctx.shared, "seen words", %{"is_public" => true})
      view = open_app(ctx)

      for params <- [%{"id" => ctx.hidden.id}, %{"name" => "hidden"}] do
        assert %{ok: false, error: "not_found"} = call(view, "list_subgroups", params)
      end

      assert names(call(view, "list_subgroups", %{"name" => "shared"})) == ["seen words"]

      # It is public itself, but the way to it is not.
      assert %{ok: false, error: "not_found"} =
               call(view, "get_subgroup", %{"id" => inside.id})

      assert %{ok: true} = call(view, "get_subgroup", %{"id" => seen.id})
      assert names(call(view, "search_subgroups", %{"q" => "words"})) == ["seen words"]

      for key <- ~w(under root) do
        params = %{"q" => "words", key => ctx.hidden.id}
        assert %{ok: false, error: "not_found"} = call(view, "search_subgroups", params)
      end

      assert %{ok: false, error: "not_found"} =
               call(view, "list_children", %{"under" => ctx.hidden.id})
    end

    test "changes none of them and reacts to none", ctx do
      inside = group!(ctx.owner, ctx.shared, "article", %{})
      add_member!(ctx.owner, inside, ctx.editor)
      view = open_app(ctx)
      id = ctx.hidden.id

      for {method, params} <- [
            {"update_child", %{"id" => id, "name" => "renamed"}},
            {"withdraw_child", %{"id" => id}},
            {"create_child", %{"under" => id, "name" => "new"}},
            {"move_child", %{"under" => ctx.shared.id, "id" => inside.id, "to" => id}},
            {"apply_access_to_children", %{"root" => id}},
            {"toggle_group_reaction", %{"id" => id, "emoji" => "👍"}}
          ] do
        assert %{ok: false, error: "not_found"} = call(view, method, params), method
      end

      assert Repo.get!(Group, id).name == "hidden"
      assert %{ok: true} = call(view, "update_child", %{"id" => ctx.shared.id, "name" => "ours"})
    end

    test "leaves them out of what it gives all its sub-groups", ctx do
      {:ok, _app} = Social.update_group(ctx.owner, ctx.app, %{"has_public_chat" => true})
      view = open_app(ctx)

      assert %{ok: true, updated: 2, skipped: 0} = call(view, "apply_access_to_children")
      refute Repo.get!(Group, ctx.hidden.id).has_public_chat
      assert Repo.get!(Group, ctx.shared.id).has_public_chat
    end

    test "has no pin, count or border of them on its map", ctx do
      view = open_app(ctx)
      assert names(call(view, "list_places")) == ~w(open shared)

      assert %{ok: true, places: []} =
               call(view, "list_places_at", %{"bounds" => [[43.0, 21.5], [43.5, 22.0]]})

      area =
        group!(ctx.owner, ctx.app, "hidden area", %{
          "area" => %{
            "type" => "Polygon",
            "coordinates" => [
              [[20.0, 44.0], [21.0, 44.0], [21.0, 45.0], [20.0, 45.0], [20.0, 44.0]]
            ]
          }
        })

      assert %{ok: true, shapes: []} =
               call(view, "place_shapes", %{"ids" => [area.id], "zoom" => 9})

      # Nor is a place said to lie in it.
      assert Enum.all?(call(view, "list_places").places, &(&1.areas == []))
    end

    test "has none of them in the view of a big map either", ctx do
      Application.put_env(:potok_ide, :app_max_places, 1)
      on_exit(fn -> Application.delete_env(:potok_ide, :app_max_places) end)
      view = open_app(ctx)

      reply =
        call(view, "list_places", %{
          "bbox" => @serbia,
          "zoom" => 7,
          "extent" => true,
          "counts" => true
        })

      assert %{ok: true, mode: "view", total: 2, extent: %{count: 2}} = reply
      refute Enum.any?(reply.pins, &(&1.pin == "warning"))

      # With one it gets, a hidden one does not make the map a big one.
      Application.put_env(:potok_ide, :app_max_places, 2)
      assert %{mode: "all"} = call(view, "list_places", %{"bbox" => @serbia, "zoom" => 7})
    end

    test "does not learn of a closed group above that an editor does not see", ctx do
      above = group!(ctx.owner, Social.get_root_group!(), "above", %{})

      below =
        group!(ctx.owner, above, "below", %{
          "description" => "<p>own</p>",
          "description_format" => :html,
          "uses_api" => true,
          "is_public" => true
        })

      view = open_app(%{ctx | app: below})
      assert %{group: %{parent: %{name: "above"}}} = call(view, "get_group")

      add_member!(ctx.owner, below, ctx.editor)
      editors_role!(ctx.owner, below, [ctx.editor])
      assert %{group: %{parent: nil}} = call(view, "get_group")
    end

    test "still sends its viewer where the viewer may go", ctx do
      view = open_app(ctx)
      assert %{ok: true} = call(view, "show_group", %{"id" => ctx.hidden.id})
      assert %{ok: true} = call(view, "share_group", %{"id" => ctx.hidden.id})
    end

    test "keeps what it made itself while the page is open", ctx do
      view = open_app(ctx)

      assert %{ok: true, group: %{id: id}} = call(view, "create_child", %{"name" => "draft"})
      assert %{ok: true} = call(view, "update_child", %{"id" => id, "name" => "draft two"})
      assert "draft two" in names(call(view, "list_children"))

      # One it took back from its readers stays at hand too.
      assert %{ok: true} = call(view, "withdraw_child", %{"id" => ctx.open.id})
      assert %{ok: true} = call(view, "get_child", %{"id" => ctx.open.id})

      assert %{ok: true, groups: [%{id: record}]} =
               call(view, "create_children", %{"children" => [%{"name" => "r", "key" => "k:1"}]})

      assert %{ok: true} = call(view, "get_child", %{"id" => record})

      # A page opened anew starts without it, until the other editor is let in.
      refute "draft two" in names(call(open_app(ctx), "list_children"))
      add_member!(ctx.owner, Repo.get!(Group, id), ctx.editor)
      assert "draft two" in names(call(open_app(ctx), "list_children"))
    end

    test "a draft is there for every editor when its roles take them all in", ctx do
      view = open_app(ctx, ctx.editor_account)

      # The owner, an admin, may edit the app as well, and the role is not theirs.
      for {name, keys} <- [{"for all", ["admin", ctx.role.key]}, {"for some", [ctx.role.key]}] do
        params = %{"name" => name, "inherits_members" => true, "inherit_role_keys" => keys}
        assert %{ok: true} = call(view, "create_child", params)
      end

      for account <- [ctx.owner_account, ctx.editor_account] do
        seen = names(call(open_app(ctx, account), "list_children"))
        assert "for all" in seen
        refute "for some" in seen
      end
    end
  end

  describe "who decides" do
    test "the only editor of an app gets all of theirs", ctx do
      :ok =
        Social.unassign_group_member_role(ctx.owner, ctx.app, ctx.editor.id, ctx.role.key)

      assert names(call(open_app(ctx), "list_children")) == ~w(hidden open shared)
    end

    test "one who becomes an editor counts from then on", ctx do
      view = open_app(ctx)
      add_member!(ctx.owner, ctx.hidden, ctx.editor)
      assert names(call(view, "list_children")) == ~w(hidden open shared)

      {_account, third} = account_with_profile!("hid-third")
      add_member!(ctx.owner, ctx.app, third)

      {:ok, _assignment} =
        Social.assign_group_member_role(ctx.owner, ctx.app, third.id, ctx.role.key)

      assert names(call(view, "list_children")) == ~w(open)
    end

    test "Potok's own build gets what its viewer sees", ctx do
      run_html!(ctx.app, AppBuilds.current_html("potok-feed"))
      view = open_app(ctx)

      assert names(call(view, "list_children")) == ~w(hidden open shared)
      assert %{ok: true} = call(view, "get_subgroup", %{"id" => ctx.hidden.id})
      assert names(call(view, "list_places")) == ~w(hidden open shared)
    end

    # LiveView leaves a frame alone while a call of it is on its way, so the
    # document of before may go on calling after its code was replaced.
    test "a document of before is not trusted by the Potok's build that came after it", ctx do
      view = open_app(ctx)
      before = frame_key(view)
      feed = %{"description" => AppBuilds.current_html("potok-feed")}
      {:ok, _group} = Social.update_group_description(ctx.owner, ctx.app, feed)
      now = frame_key(view)
      assert now != before

      ask = fn key ->
        params = %{"method" => "get_subgroup", "params" => %{"id" => ctx.hidden.id}}
        render_hook(view, "app_api", Map.put(params, "frame_key", key))
        assert_reply(view, reply)
        reply
      end

      assert %{ok: true} = ask.(now)

      for key <- [before, "", 1, %{}] do
        assert %{ok: false, error: "not_found"} = ask.(key), inspect(key)
      end
    end

    test "an app that only calls itself one of Potok's does not", ctx do
      tag = ~s(<meta name="potok-app" content="potok-feed">)
      changed = AppBuilds.current_html("potok-feed") <> "<script>1</script>"

      for html <- [tag <> "<p>own</p>", changed] do
        run_html!(ctx.app, html)
        assert names(call(open_app(ctx), "list_children")) == ~w(open shared)
      end
    end
  end
end
