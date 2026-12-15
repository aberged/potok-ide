defmodule PotokIdeWeb.GroupLive.AppGroupInputTest do
  @moduledoc """
  What a page of a group with an app takes from a browser that does not keep to
  its forms or to the SDK: a chat message is cleaned as anywhere else, and a
  call of an odd shape or size is refused without harm to the page.
  """

  use PotokIdeWeb.ConnCase, async: true

  import Ecto.Query
  import Phoenix.LiveViewTest
  import PotokIde.EventsFixtures

  alias PotokIde.RateLimit
  alias PotokIde.Repo
  alias PotokIde.Social
  alias PotokIde.Social.{AppData, Group, GroupAltDescription, Value}

  @html ~s(<b>bold</b><div class="fixed inset-0" id="fake" data-phx-link="redirect">x</div>) <>
          ~s(<iframe src="https://example.com/login" class="fixed inset-0"></iframe>) <>
          ~s(<input type="password" name="password">)

  defp unique, do: System.unique_integer([:positive])

  setup do
    {_owner_account, owner} = account_with_profile!("gi#{unique()}")
    {member_account, member} = account_with_profile!("gi#{unique()}")

    group =
      group_with_members!(owner, [member], %{
        "uses_api" => true,
        "description" => "<p>app</p>",
        "description_format" => :html,
        "home_page" => :description
      })

    %{owner: owner, member: member, member_account: member_account, group: group}
  end

  defp open(account, path) do
    {:ok, lv, _html} = build_conn() |> log_in_account(account) |> live(path)
    lv
  end

  defp call(lv, method, params) do
    render_hook(lv, "app_api", %{method: method, params: params, app_id: ""})
    assert_reply(lv, reply)
    reply
  end

  defp assert_clean(lv) do
    list = "#group-values-list"
    assert has_element?(lv, "#{list} .rich-content b", "bold")

    for bad <- ["iframe", ".rich-content input", "#fake", "[data-phx-link]", ".fixed.inset-0"] do
      refute has_element?(lv, "#{list} #{bad}"), bad
    end
  end

  describe "a chat message" do
    test "that is html is cleaned as in any other group", ctx do
      {:ok, _value} =
        Social.create_value(ctx.owner, ctx.group, %{
          "content" => @html,
          "content_format" => :html
        })

      ctx.member_account |> open(~p"/groups/#{ctx.group.id}/values") |> assert_clean()
    end

    test "never chooses its format, new or edited", ctx do
      lv = open(ctx.member_account, ~p"/groups/#{ctx.group.id}/values")

      render_submit(lv, "create_value", %{
        "value" => %{"content" => "<b>new</b>", "content_format" => "html"}
      })

      value = Repo.one!(from v in Value, where: v.group_id == ^ctx.group.id and not v.is_data)
      assert value.content_format == :markdown

      render_click(lv, "start_edit_value", %{"id" => to_string(value.id)})

      render_submit(lv, "save_edit_value", %{
        "value" => %{"content" => "<b>edited</b>", "content_format" => "html"}
      })

      assert %{content: "<b>edited</b>", content_format: :markdown} = Repo.reload!(value)
    end

    test "holds only so much text", ctx do
      long = String.duplicate("a", Value.max_content_bytes())

      assert {:ok, value} = Social.create_value(ctx.member, ctx.group, %{"content" => long})

      assert {:error, %Ecto.Changeset{errors: [content: _]}} =
               Social.create_value(ctx.member, ctx.group, %{"content" => long <> "a"})

      assert {:error, %Ecto.Changeset{errors: [content: _]}} =
               Social.update_value(ctx.member, value, %{"content" => long <> "a"})
    end
  end

  describe "a call of the app" do
    test "whose parameters are no object is refused, and the page goes on", ctx do
      lv = open(ctx.member_account, ~p"/groups/#{ctx.group.id}/group_home")

      for params <- [[1, 2], "text", 5, true] do
        assert %{ok: false, error: "invalid_params"} = call(lv, "list_values", params)
      end

      assert %{ok: true, values: []} = call(lv, "list_values", nil)
    end

    test "writes a plain value of the size a collection takes, and no bigger", ctx do
      lv = open(ctx.member_account, ~p"/groups/#{ctx.group.id}/group_home")
      room = AppData.max_value_bytes() - byte_size(~s({"t":""}))

      fits = %{"t" => String.duplicate("a", room)}
      too_much = %{"t" => String.duplicate("a", room + 1)}

      assert %{ok: true} = call(lv, "insert_value", %{data: fits})
      assert %{ok: false, error: "too_large"} = call(lv, "insert_value", %{data: too_much})

      assert %{ok: false, error: "too_large"} =
               call(lv, "insert_value", %{data: Jason.encode!(too_much)})

      assert Repo.aggregate(from(v in Value, where: v.group_id == ^ctx.group.id), :count) == 1
    end

    test "still reads a bigger value that was there before", ctx do
      data = %{"t" => String.duplicate("a", AppData.max_value_bytes() * 2)}

      Repo.insert!(%Value{
        group_id: ctx.group.id,
        creator_id: ctx.member.id,
        is_data: true,
        content: "data:",
        data: data
      })

      lv = open(ctx.member_account, ~p"/groups/#{ctx.group.id}/group_home")
      assert %{ok: true, values: [%{data: ^data}]} = call(lv, "list_values", %{})
    end
  end

  describe "a viewer's calls" do
    defp use_up(limit, profile) do
      {max, _window} = RateLimit.limit(limit)
      for _ <- 1..max, do: RateLimit.hit(limit, profile.id)
    end

    test "are counted on all their pages together", ctx do
      use_up(:app_call, ctx.member)

      for _page <- 1..2 do
        lv = open(ctx.member_account, ~p"/groups/#{ctx.group.id}/group_home")
        assert %{ok: false, error: "rate_limited"} = call(lv, "list_values", %{})
        assert %{ok: false, error: "rate_limited"} = call(lv, "get_group", %{})
      end
    end

    test "that write have a limit of their own, and reading goes on", ctx do
      use_up(:app_write, ctx.member)

      for _page <- 1..2 do
        lv = open(ctx.member_account, ~p"/groups/#{ctx.group.id}/group_home")
        assert %{ok: false, error: "rate_limited"} = call(lv, "insert_value", %{data: "{}"})
        assert %{ok: true, values: []} = call(lv, "list_values", %{})
      end
    end
  end

  describe "a description" do
    test "holds only so much text, and an app more" do
      text = String.duplicate("a", Group.max_description_bytes() + 1)
      app = String.duplicate("a", Group.max_app_bytes() + 1)

      errors = fn changeset -> Keyword.has_key?(changeset.errors, :description) end
      plain = %{"description" => text, "uses_api" => false}

      for changeset <- [&Group.changeset/2, &Group.update_changeset/2] do
        assert errors.(changeset.(%Group{}, plain))
        refute errors.(changeset.(%Group{}, %{plain | "uses_api" => true}))
        assert errors.(changeset.(%Group{}, %{"description" => app, "uses_api" => true}))
        refute errors.(changeset.(%Group{description: text, uses_api: false}, %{"name" => "n"}))
      end

      alt = %GroupAltDescription{}
      assert errors.(GroupAltDescription.changeset(alt, plain))
      refute errors.(GroupAltDescription.changeset(alt, %{plain | "uses_api" => true}))
    end
  end
end
