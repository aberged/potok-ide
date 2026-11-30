defmodule PotokIde.Social.SiteContentTest do
  @moduledoc """
  A site made before `.site` keeps its sections right under its group;
  `SiteContent.nest/1` moves them into a `.site` and nothing else changes:
  members and roles, drafts only its editors see, the config and its ids.
  """

  use PotokIde.DataCase, async: true

  import Ecto.Query, only: [from: 2]
  import PotokIde.EventsFixtures, only: [account_with_profile!: 1, add_member!: 3]

  alias PotokIde.History.GroupChange
  alias PotokIde.Repo
  alias PotokIde.Social
  alias PotokIde.Social.{Access, AppData, Group, SiteContent}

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

    %{
      owner: owner,
      editor: editor,
      member: member,
      site: site,
      news: news,
      pages: pages,
      article: article,
      draft: draft,
      data: data
    }
  end

  test "moves the sections into a new .site, and the site stays as it was", ctx do
    assert Social.get_site_group(ctx.site) == nil
    config = AppData.get_config(ctx.site, nil)

    assert {:ok, %{created: true, moved: 2, kept: [], app: :current} = report} =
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

  test "a second time, or with a .site there already, it moves only what is still outside",
       ctx do
    {:ok, dot_site} = SiteContent.ensure_group(ctx.owner, ctx.site)
    assert {:ok, same} = SiteContent.ensure_group(ctx.owner, ctx.site)
    assert same.id == dot_site.id

    assert {:ok, %{created: false, moved: 2, site_group: id}} = SiteContent.nest(ctx.site)
    assert id == dot_site.id

    assert {:ok, %{created: false, moved: 0, kept: []}} = SiteContent.nest(ctx.site.id)
    assert [%{id: ^id}] = Social.list_child_groups(Repo.get!(Group, ctx.site.id))
  end

  test "every site at once, and nothing that is no site", ctx do
    assert [{site_id, {:ok, %{moved: 2}}}] =
             Enum.filter(SiteContent.nest_all(), fn {id, _result} -> id == ctx.site.id end)

    assert site_id == ctx.site.id
    assert SiteContent.nest(ctx.news.id) == {:error, :not_a_site}
    assert SiteContent.nest(-1) == {:error, :not_found}
  end
end
