defmodule PotokIde.Social.GroupDeletionTest do
  @moduledoc """
  Deleting a group with what hangs below it: its parts go with it, its
  sub-groups only when asked for and only where the admin is one, the deepest
  first, with every group's files.
  """

  use PotokIde.DataCase

  import PotokIde.EventsFixtures

  alias PotokIde.History
  alias PotokIde.History.GroupChange
  alias PotokIde.Repo
  alias PotokIde.Social
  alias PotokIde.Social.{AppData, AppFiles, Group, GroupDeletion, GroupRole, GroupShortcut}
  alias PotokIde.Storage

  defp unique, do: System.unique_integer([:positive])

  setup do
    {_owner_account, owner} = account_with_profile!("gdo#{unique()}")
    {_ana_account, ana} = account_with_profile!("gda#{unique()}")

    # A public place above, so that its history hears of the top going.
    place = child!(owner, Social.get_root_group!(), "Mesto", %{"is_public" => true})
    top = child!(owner, place, "Vrh", %{"is_public" => true})
    add_member!(owner, top, ana)
    mid = child!(owner, top, "Sredina")
    leaf = child!(owner, mid, "List")

    %{owner: owner, ana: ana, place: place, top: top, mid: mid, leaf: leaf}
  end

  defp child!(owner, parent, name, attrs \\ %{}) do
    group_with_members!(owner, [], Map.merge(%{:parent => parent, "name" => name}, attrs))
  end

  defp thread!(profile, group, text \\ "tema") do
    {:ok, value} = Social.create_value(profile, group, %{"content" => text})
    {:ok, thread} = Social.get_or_create_value_thread(profile, group, value, %{"name" => text})
    thread
  end

  defp record!(owner, parent) do
    record = child!(owner, parent, "Zapis #{unique()}")
    # An app's own key, which only an app's call sets; straight in, unsigned.
    History.off(fn ->
      Repo.update_all(from(g in Group, where: g.id == ^record.id),
        set: [external_key: "r#{unique()}"]
      )
    end)

    Repo.get!(Group, record.id)
  end

  defp file!(profile, group, content \\ "hello") do
    key = Storage.new_key(group.id)
    path = Path.join(System.tmp_dir!(), "potok-upload-#{unique()}")
    File.write!(path, content)
    :ok = Storage.put_file(key, path)
    File.rm!(path)

    file = %{
      storage_key: key,
      filename: "a.txt",
      content_type: "text/plain",
      byte_size: byte_size(content)
    }

    {:ok, _value} = Social.create_value(profile, group, %{"content" => "fajl"}, [file])
    key
  end

  defp gone?(group), do: is_nil(Repo.get(Group, group.id))

  defp event_at!(owner, group, place) do
    History.off(fn ->
      Repo.update_all(from(g in Group, where: g.id == ^place.id),
        set: [latitude: 45.25, longitude: 19.85]
      )
    end)

    create_event!(owner, group, event_attrs(today(), %{"place_group_id" => "#{place.id}"}))
  end

  describe "tree/1" do
    test "tells the parts of a group from its sub-groups", ctx do
      app = child!(ctx.owner, ctx.top, "Aplikacija", %{"uses_api" => true})
      {:ok, _config} = AppData.save_config(ctx.owner, app, nil, %{}, 0)

      {:ok, %{"public" => public, "private" => private}} =
        AppFiles.ensure_groups(ctx.owner, app, nil)

      thread = thread!(ctx.owner, ctx.top)
      record = record!(ctx.owner, ctx.mid)

      kinds = Map.new(GroupDeletion.tree(ctx.top), &{&1.group.id, {&1.kind, &1.depth}})

      assert kinds[ctx.top.id] == {:top, 0}
      assert kinds[ctx.mid.id] == {:subgroup, 1}
      assert kinds[app.id] == {:subgroup, 1}
      assert kinds[thread.id] == {:thread, 1}
      assert kinds[ctx.leaf.id] == {:subgroup, 2}
      assert kinds[record.id] == {:record, 2}
      assert kinds[public] == {:files, 2}
      assert kinds[private] == {:files, 2}
      assert map_size(kinds) == 8
    end
  end

  describe "preview/2" do
    test "names the sub-groups below their parents and counts what goes", ctx do
      file!(ctx.owner, ctx.leaf, "12345")
      thread!(ctx.owner, ctx.top)
      side = child!(ctx.owner, ctx.top, "Strana")
      {:ok, _shortcut} = Social.create_group_shortcut(ctx.owner, ctx.place, ctx.leaf.id)

      _event = event_at!(ctx.owner, ctx.place, ctx.mid)

      preview = GroupDeletion.preview(ctx.owner, ctx.top)

      assert Enum.map(preview.subgroups, &{&1.group.id, &1.depth}) ==
               [{ctx.mid.id, 1}, {ctx.leaf.id, 2}, {side.id, 1}]

      assert preview.parts == %{threads: 1, records: 0, files: 0}
      assert preview.blocking == []
      assert preview.hidden_blocking == 0
      # Two messages: the file's and the one the thread hangs from.
      assert %{messages: 2, data: 0, files: 1, bytes: 5, people: 1} = preview.counts
      assert preview.outside == %{shortcuts: 1, event_places: 1, public_processes: 0}
    end

    test "names only the sub-groups it sees among those where it is no admin", ctx do
      seen = child!(ctx.ana, ctx.top, "Anina javna", %{"is_public" => true})
      _unseen = child!(ctx.ana, ctx.top, "Anina tajna")

      preview = GroupDeletion.preview(ctx.owner, ctx.top)

      assert Enum.map(preview.blocking, & &1.id) == [seen.id]
      assert preview.hidden_blocking == 1
    end
  end

  describe "delete/3" do
    test "takes a group's parts without asking for its sub-groups", ctx do
      app = child!(ctx.owner, ctx.leaf, "Aplikacija", %{"uses_api" => true})
      {:ok, _config} = AppData.save_config(ctx.owner, app, nil, %{}, 0)
      {:ok, %{"public" => public}} = AppFiles.ensure_groups(ctx.owner, app, nil)
      thread = thread!(ctx.owner, app)
      record = record!(ctx.owner, app)
      key = file!(ctx.owner, thread)

      assert {:ok, %{deleted: 5, group: %Group{id: id}}} = GroupDeletion.delete(ctx.owner, app)
      assert id == app.id

      for group <- [app, thread, record, %Group{id: public}], do: assert(gone?(group))
      assert {:error, :not_found} = Storage.stat(key)
      refute gone?(ctx.leaf)
    end

    test "keeps a group with sub-groups unless they are asked for", ctx do
      assert {:error, :group_has_children} = GroupDeletion.delete(ctx.owner, ctx.top)
      assert {:error, :group_has_children} = Social.delete_group(ctx.owner, ctx.top)
      refute gone?(ctx.top) or gone?(ctx.mid) or gone?(ctx.leaf)
    end

    test "takes the whole tree, the deepest first, with every group's files", ctx do
      keys = [file!(ctx.owner, ctx.top), file!(ctx.owner, ctx.leaf)]
      thread = thread!(ctx.owner, ctx.mid)
      {:ok, _shortcut} = Social.create_group_shortcut(ctx.owner, ctx.place, ctx.leaf.id)

      event = event_at!(ctx.owner, ctx.place, ctx.mid)

      place_id = ctx.place.id
      leaf_id = ctx.leaf.id
      top_id = ctx.top.id
      Phoenix.PubSub.subscribe(PotokIde.PubSub, "groups:#{leaf_id}")
      Phoenix.PubSub.subscribe(PotokIde.PubSub, "groups:#{place_id}")
      me = self()

      assert {:ok, %{deleted: 4}} =
               GroupDeletion.delete(ctx.owner, ctx.top,
                 with_subgroups: true,
                 on_progress: &send(me, {:progress, &1, &2})
               )

      for group <- [ctx.top, ctx.mid, ctx.leaf, thread], do: assert(gone?(group))
      for key <- keys, do: assert({:error, :not_found} = Storage.stat(key))

      # The deepest first, and every page goes to the group that stays.
      assert_received {:progress, 1, 4}
      assert_received {:progress, 4, 4}
      assert_received {:group_deleted, ^leaf_id, ^place_id}
      assert_received {:child_group_changed, ^place_id, %{id: ^top_id, change: :deleted}}

      # Outside the tree, a shortcut goes and an event keeps its words.
      refute Repo.exists?(from(s in GroupShortcut, where: s.target_id == ^leaf_id))
      assert %{place_group_id: nil} = Repo.reload!(event)

      # The place above keeps one line of it in its history.
      assert [%{op: :deleted, actor_id: actor_id}] =
               Repo.all(
                 from(c in GroupChange,
                   where: c.group_id == ^place_id and c.subject_type == "sub_group",
                   where: c.op == :deleted
                 )
               )

      assert actor_id == ctx.owner.id
    end

    test "keeps the whole tree when a sub-group has other admins", ctx do
      add_member!(ctx.owner, ctx.mid, ctx.ana)
      other = child!(ctx.ana, ctx.mid, "Anina")

      assert {:error, {:blocked, [%Group{id: id}]}} =
               GroupDeletion.delete(ctx.owner, ctx.top, with_subgroups: true)

      assert id == other.id
      refute gone?(ctx.top) or gone?(ctx.mid) or gone?(ctx.leaf) or gone?(other)
    end

    test "a sub-group made on the way goes too", ctx do
      me = self()

      on_progress = fn done, _total ->
        if done == 1, do: send(me, {:made, child!(ctx.owner, ctx.top, "Nova")})
      end

      assert {:ok, %{deleted: 4}} =
               GroupDeletion.delete(ctx.owner, ctx.top,
                 with_subgroups: true,
                 on_progress: on_progress
               )

      assert_received {:made, made}
      assert gone?(made) and gone?(ctx.top)
    end

    test "a group someone else took away on the way is passed over", ctx do
      other_leaf = child!(ctx.owner, ctx.mid, "Drugi list")

      on_progress = fn done, _total ->
        if done == 1, do: {:ok, _} = Social.remove_group(other_leaf, actor: ctx.owner)
      end

      assert {:ok, %{deleted: 4}} =
               GroupDeletion.delete(ctx.owner, ctx.top,
                 with_subgroups: true,
                 on_progress: on_progress
               )

      assert gone?(ctx.top) and gone?(other_leaf)
    end

    test "rights changed on the way stop it there, and what is left is whole", ctx do
      add_member!(ctx.owner, ctx.mid, ctx.ana)

      {:ok, _} =
        Social.assign_group_member_role(ctx.owner, ctx.mid, ctx.ana.id, GroupRole.admin_key())

      on_progress = fn done, _total ->
        if done == 1 do
          mid = Repo.get!(Group, ctx.mid.id)

          :ok =
            Social.unassign_group_member_role(ctx.ana, mid, ctx.owner.id, GroupRole.admin_key())

          PotokIde.Social.Access.forget([mid.id])
        end
      end

      assert {:error, {:blocked, [%Group{id: id}]}} =
               GroupDeletion.delete(ctx.owner, ctx.top,
                 with_subgroups: true,
                 on_progress: on_progress
               )

      assert id == ctx.mid.id
      assert gone?(ctx.leaf)
      refute gone?(ctx.mid) or gone?(ctx.top)
    end

    test "never the root, and only as an admin of the group", ctx do
      assert {:error, :cannot_delete_root_group} =
               GroupDeletion.delete(ctx.owner, Social.get_root_group!(), with_subgroups: true)

      assert {:error, :not_permitted} =
               GroupDeletion.delete(ctx.ana, ctx.top, with_subgroups: true)

      {_account, stranger} = account_with_profile!("gds#{unique()}")

      assert {:error, :not_a_group_member} =
               GroupDeletion.delete(stranger, ctx.top, with_subgroups: true)
    end
  end
end
