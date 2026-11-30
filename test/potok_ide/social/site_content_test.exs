defmodule PotokIde.Social.SiteContentTest do
  @moduledoc """
  A site made before `.site` keeps its sections and its file groups right
  under its group; `SiteContent.nest/1` moves them into a `.site` and nothing
  else changes: members and roles, drafts only its editors see, who opens
  its files, the config and its ids.
  """

  use PotokIde.DataCase, async: true

  import Ecto.Query, only: [from: 2]
  import PotokIde.EventsFixtures, only: [account_with_profile!: 1, add_member!: 3]

  alias PotokIde.History.GroupChange
  alias PotokIde.Repo
  alias PotokIde.Social
  alias PotokIde.Social.{Access, AppData, AppFiles, Group, GroupDeletion, SiteContent}

  setup do
    {_account, owner} = account_with_profile!("nest-owner")
    {_account, editor} = account_with_profile!("nest-editor")
    {_account, member} = account_with_profile!("nest-member")

    {:ok, %{group: site, site: preset_site}} =
      Social.create_group_from_preset(owner, Social.get_root_group!(), "site", %{
        "name" => "Stari sajt",
        "is_public" => true,
        "inherits_members" => false
      })

    # Sites made before `.site` had none.
    {:ok, _deleted} = Social.delete_group(owner, preset_site)
    site = Repo.get!(Group, site.id)

    for profile <- [editor, member], do: add_member!(owner, site, profile)

    {:ok, _manifest} = Social.create_own_group_manifest(owner, site)
    {:ok, role} = Social.create_group_role(owner, site, %{"name" => "urednik"})
    {:ok, _role} = Social.set_group_role_permission(owner, site, role.key, :edit_group, :allow)
    {:ok, _assignment} = Social.assign_group_member_role(owner, site, editor.id, role.key)

    # As the app made them: sections right under the site, editors only.
    section = fn name ->
      {:ok, section} =
        Social.create_editors_only_group(owner, site, %{
          "name" => name,
          "is_public" => true,
          "inherits_members" => true
        })

      section
    end

    news = section.("Vesti")
    pages = section.("Stranice")

    {:ok, article} =
      Social.create_group(owner, news, %{
        "name" => "Članak",
        "description" => "",
        "description_format" => :markdown,
        "is_public" => true,
        "inherits_members" => true
      })

    {:ok, draft} =
      Social.create_group(owner, news, %{
        "name" => "Nacrt",
        "description" => "",
        "description_format" => :markdown,
        "is_public" => false,
        "inherits_members" => true,
        "inherit_role_keys" => [role.key, "admin"]
      })

    data = %{
      "v" => 1,
      "public" => true,
      "sections" => [
        %{"id" => news.id, "kind" => "articles"},
        %{"id" => pages.id, "kind" => "pages"}
      ],
      "menus" => %{"main" => [%{"target" => %{"type" => "item", "id" => article.id}}]}
    }

    {:ok, _config} = AppData.save_config(owner, site, nil, data, 0)

    # The editor sent the first picture, so the private group is theirs alone.
    {:ok, files} = AppFiles.ensure_groups(editor, site, nil)

    %{
      owner: owner,
      editor: editor,
      member: member,
      site: site,
      news: news,
      pages: pages,
      article: article,
      draft: draft,
      data: data,
      files: files
    }
  end

  test "moves the sections into a new .site, and the site stays as it was", ctx do
    assert Social.get_site_group(ctx.site) == nil
    config = AppData.get_config(ctx.site, nil)

    assert {:ok, %{created: true, moved: 2, files: 2, kept: [], app: :current} = report} =
             SiteContent.nest(ctx.site)

    dot_site = Social.get_site_group(ctx.site)
    assert report.site == ctx.site.id
    assert report.site_group == dot_site.id
    assert dot_site.is_public and dot_site.inherits_members

    for section <- [ctx.news, ctx.pages],
        do: assert(Repo.get!(Group, section.id).parent_id == dot_site.id)

    assert Repo.get!(Group, ctx.article.id).parent_id == ctx.news.id
    assert AppData.get_config(ctx.site, nil) == config

    # The editor who is no admin still writes there, the member only reads,
    # and the draft is still the editors' alone.
    news = Repo.get!(Group, ctx.news.id)
    assert Access.can?(ctx.editor, news, :create_subgroups)
    refute Access.can?(ctx.member, news, :create_subgroups)
    assert Social.get_visible_group(ctx.member, ctx.article.id)
    assert Social.get_visible_group(ctx.editor, ctx.draft.id)
    refute Social.get_visible_group(ctx.member, ctx.draft.id)

    # History says who moved them, in the site and in `.site`.
    moved_in =
      from(c in GroupChange,
        where:
          c.subject_type == "sub_group" and c.subject_id == ^ctx.news.id and c.op == :changed,
        select: {c.group_id, c.actor_id}
      )
      |> Repo.all()

    assert {ctx.site.id, ctx.owner.id} in moved_in
    assert {dot_site.id, ctx.owner.id} in moved_in
  end

  test "moves the file groups too, and their files open for whom they did", ctx do
    %{"public" => public_id, "private" => private_id} = ctx.files
    members = fn id -> id |> Social.get_group!() |> member_ids() end
    private_before = members.(private_id)
    assert private_before == [ctx.editor.id]

    assert {:ok, %{files: 2, kept: []}} = SiteContent.nest(ctx.site)
    dot_site = Social.get_site_group(ctx.site)

    for id <- [public_id, private_id],
        do: assert(Repo.get!(Group, id).parent_id == dot_site.id)

    # The owner moved the private group without being in it, and nobody came in.
    assert members.(private_id) == private_before

    assert Enum.sort(members.(public_id)) ==
             Enum.sort([ctx.owner.id, ctx.editor.id, ctx.member.id])

    # The app still finds them where they stand now, and sends its pictures there.
    assert {:ok, %{id: ^public_id}} = AppFiles.file_group(ctx.files, ctx.site, "public")
    assert {:ok, %{id: ^private_id}} = AppFiles.file_group(ctx.files, ctx.site, "private")

    assert {:ok, %{file_group_id: ^public_id}} =
             AppFiles.prepare_image(ctx.owner, ctx.site, nil, %{
               name: "a.png",
               size: 100,
               type: "image/png"
             })

    # The site's group holds only `.site`, and the file groups stay out of
    # its lists there as they did beside it.
    assert [%{id: id}] = Social.list_child_groups(Repo.get!(Group, ctx.site.id))
    assert id == dot_site.id
    refute public_id in Social.visible_section_ids(dot_site, ctx.owner)
    assert public_id in Social.app_file_group_ids(dot_site)

    # They are parts of `.site`, which go with it.
    kinds = Map.new(GroupDeletion.tree(ctx.site), &{&1.group.id, &1.kind})
    assert kinds[public_id] == :files and kinds[private_id] == :files
    assert kinds[dot_site.id] == :subgroup
  end

  test "a new site makes its file groups in its .site", ctx do
    {:ok, %{group: site, site: dot_site}} =
      Social.create_group_from_preset(ctx.owner, Social.get_root_group!(), "site", %{
        "name" => "Novi sajt",
        "is_public" => true,
        "inherits_members" => false
      })

    {:ok, _config} = AppData.save_config(ctx.owner, site, nil, %{}, 0)
    {:ok, files} = AppFiles.ensure_groups(ctx.owner, site, nil)

    for id <- Map.values(files), do: assert(Repo.get!(Group, id).parent_id == dot_site.id)
    assert {:ok, %{files: 0, moved: 0}} = SiteContent.nest(site)
  end

  test "only one of the app's own file groups moves, and only into a sub-group of the app",
       ctx do
    {:ok, dot_site} = SiteContent.ensure_group(ctx.owner, ctx.site)
    public = Social.get_group!(ctx.files["public"])
    site = Repo.get!(Group, ctx.site.id)

    assert {:error, :not_permitted} =
             Social.move_app_file_group(ctx.owner, site, Social.get_group!(ctx.news.id), dot_site)

    assert {:error, :not_sibling} =
             Social.move_app_file_group(
               ctx.owner,
               site,
               public,
               Social.get_group!(ctx.article.id)
             )

    assert {:error, :not_permitted} =
             Social.move_app_file_group(ctx.member, site, public, dot_site)

    assert {:ok, _moved} = Social.move_app_file_group(ctx.owner, site, public, dot_site)
  end

  test "a second time, or with a .site there already, it moves only what is still outside",
       ctx do
    {:ok, dot_site} = SiteContent.ensure_group(ctx.owner, ctx.site)
    assert {:ok, same} = SiteContent.ensure_group(ctx.owner, ctx.site)
    assert same.id == dot_site.id

    assert {:ok, %{created: false, moved: 2, site_group: id}} = SiteContent.nest(ctx.site)
    assert id == dot_site.id

    assert {:ok, %{created: false, moved: 0, files: 0, kept: []}} = SiteContent.nest(ctx.site.id)
    assert [%{id: ^id}] = Social.list_child_groups(Repo.get!(Group, ctx.site.id))
  end

  test "every site at once, and nothing that is no site", ctx do
    assert [{site_id, {:ok, %{moved: 2}}}] =
             Enum.filter(SiteContent.nest_all(), fn {id, _result} -> id == ctx.site.id end)

    assert site_id == ctx.site.id
    assert SiteContent.nest(ctx.news.id) == {:error, :not_a_site}
    assert SiteContent.nest(-1) == {:error, :not_found}
  end

  defp member_ids(group) do
    group |> Social.list_group_members() |> Enum.map(& &1.id)
  end
end
