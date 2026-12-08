defmodule PotokIde.Operators.MeasuresTest do
  @moduledoc """
  The system administrators' measures: each one only for them, in the log,
  in the group's history with who did it, told by email, and the log as
  every account reads it, which names no private group, note or suspended
  person.
  """

  use PotokIde.DataCase, async: true

  import Ecto.Query
  import PotokIde.EventsFixtures

  alias PotokIde.Accounts
  alias PotokIde.Accounts.{AccountToken, PushSubscription, Scope}
  alias PotokIde.History.{Feed, GroupChange, Reader}
  alias PotokIde.Operators.{Measure, Measures}
  alias PotokIde.{Repo, Social}
  alias PotokIde.Social.{Access, Group, Value, ValueReports}
  alias PotokIdeWeb.GroupLive.Show.HistoryWords

  setup do
    {admin_account, admin} = account_with_profile!("mt-admin")
    {author_account, author} = account_with_profile!("mt-author")
    public = group_with_members!(admin, [author], %{"is_public" => true, "name" => "Javna"})
    private = group_with_members!(admin, [author], %{"name" => "Tajna"})

    {operator_account, operator} = account_with_profile!("mt-operator")

    {:ok, operator_account} =
      operator_account
      |> Ecto.Changeset.change(email: "operator@example.com")
      |> Repo.update()

    %{
      admin: admin,
      admin_account: admin_account,
      author: author,
      author_account: author_account,
      public: public,
      private: private,
      operator: operator,
      scope: Scope.for_account(operator_account)
    }
  end

  defp say(profile, group, text) do
    {:ok, value} =
      Social.create_value(profile, group, %{"content" => text, "content_format" => "markdown"})

    value
  end

  defp history(group, type) do
    Repo.all(
      from(c in GroupChange,
        where: c.group_id == ^group.id and c.subject_type == ^type,
        order_by: c.id
      )
    )
  end

  describe "remove_value/5" do
    test "only a system administrator removes, as their own profile", ctx do
      value = say(ctx.author, ctx.public, "uvreda")
      {account, profile} = account_with_profile!("mt-someone")

      assert {:error, :not_permitted} =
               Measures.remove_value(Scope.for_account(account), profile, value.id, "hate", nil)

      # Another account's profile is not theirs to act as.
      assert {:error, :not_permitted} =
               Measures.remove_value(ctx.scope, ctx.author, value.id, "hate", nil)

      assert Repo.get(Value, value.id)
      assert Repo.all(Measure) == []
    end

    test "removes the message, logs it, signs the history and tells the author", ctx do
      value = say(ctx.author, ctx.public, "uvreda")
      # The email speaks the language of the author's device.
      push_device!(ctx.author_account, "en")
      Phoenix.PubSub.subscribe(PotokIde.PubSub, Measures.topic())

      assert {:ok, measure} =
               Measures.remove_value(ctx.scope, ctx.operator, value.id, "hate", "  Ne vređaj.  ")

      refute Repo.get(Value, value.id)
      assert_receive :operator_measures_changed

      assert %Measure{
               kind: "remove_value",
               rule: "hate",
               note: "Ne vređaj.",
               value_id: value_id,
               group_name: "Javna",
               group_public: true,
               target_profile_id: target_id
             } = measure

      assert value_id == value.id
      assert target_id == ctx.author.id
      assert measure.actor_profile_id == ctx.operator.id

      assert [change] = history(ctx.public, "message")
      assert change.op == :deleted
      assert change.actor_id == ctx.operator.id
      assert change.cause["via"] == "operator"

      # The group's history says who did it, and as what.
      group = Repo.get!(Group, ctx.public.id)
      reader = Reader.new(group, Access.for_profile(ctx.admin, group), ctx.admin)
      entries = Feed.page(reader, filter: :all).entries
      entry = Enum.find(entries, &match?(%{source: :change, row: %{subject_type: "message"}}, &1))

      assert HistoryWords.text(entry, Feed.names(reader, entries), nil) ==
               "mt-operator, a system administrator, removes a message by mt-author."

      author_email = ctx.author_account.email

      assert_received {:email,
                       %Swoosh.Email{
                         to: [{"", ^author_email}],
                         subject: "Your message is removed"
                       } =
                         email}

      assert email.text_body =~ "Ne vređaj."
      assert email.text_body =~ "uvreda"
    end

    test "needs a rule of the Terms", ctx do
      value = say(ctx.author, ctx.public, "uvreda")

      assert {:error, :rule} = Measures.remove_value(ctx.scope, ctx.operator, value.id, "", nil)
      assert {:error, :rule} = Measures.remove_value(ctx.scope, ctx.operator, value.id, "x", nil)
      assert Repo.get(Value, value.id)
    end

    test "reaches a private group only through a report sent to them", ctx do
      value = say(ctx.author, ctx.private, "pretnja")

      assert {:error, :not_reachable} =
               Measures.remove_value(ctx.scope, ctx.operator, value.id, "harassment", nil)

      {:ok, _report} =
        ValueReports.report(ctx.admin, value, %{"reason" => "abuse", "to_operators" => "true"})

      assert {:ok, measure} =
               Measures.remove_value(ctx.scope, ctx.operator, value.id, "harassment", nil)

      assert measure.group_public == false
      refute Repo.get(Value, value.id)
    end
  end

  describe "remove_group/5" do
    test "removes a public group with the groups below it and tells its admins", ctx do
      target =
        group_with_members!(ctx.admin, [], %{
          :parent => ctx.public,
          "name" => "Sporna",
          "is_public" => true
        })

      below = group_with_members!(ctx.admin, [], %{:parent => target, "name" => "Ispod"})
      push_device!(ctx.admin_account, "en")

      assert {:ok, measure} =
               Measures.remove_group(ctx.scope, ctx.operator, target.id, "illegal", "Ugašeno.")

      refute Repo.get(Group, target.id)
      refute Repo.get(Group, below.id)
      assert Repo.get(Group, ctx.public.id)
      assert %Measure{kind: "remove_group", group_name: "Sporna", group_public: true} = measure

      assert [_made, change] = history(ctx.public, "sub_group")
      assert change.op == :deleted
      assert change.actor_id == ctx.operator.id
      assert change.cause["via"] == "operator"

      admin_email = ctx.admin_account.email

      assert_received {:email,
                       %Swoosh.Email{
                         to: [{"", ^admin_email}],
                         subject: "The group “Sporna” is removed"
                       } = email}

      assert email.text_body =~ "Ugašeno."
    end

    test "never removes root, a private group without a report, or a direct conversation", ctx do
      root = Social.get_root_group!()

      assert {:error, :cannot_delete_root_group} =
               Measures.remove_group(ctx.scope, ctx.operator, root.id, "illegal", nil)

      assert {:error, :not_reachable} =
               Measures.remove_group(ctx.scope, ctx.operator, ctx.private.id, "illegal", nil)

      {:ok, direct} = Social.get_or_create_direct_group(ctx.admin, ctx.author)

      assert {:error, :not_removable} =
               Measures.remove_group(ctx.scope, ctx.operator, direct.id, "illegal", nil)

      assert Repo.get(Group, ctx.private.id)
      assert Repo.get(Group, direct.id)
    end
  end

  describe "suspend/6 and lift/4" do
    test "a suspended account loses its sessions and devices, and cannot get them back", ctx do
      token = Accounts.generate_account_session_token(ctx.author_account)
      push_device!(ctx.author_account, "en")
      assert Accounts.get_account_by_session_token(token)
      # The live pages of the session hear it and close.
      socket_id = "accounts_sessions:#{Base.url_encode64(token)}"
      PotokIdeWeb.Endpoint.subscribe(socket_id)

      assert {:ok, measure} =
               Measures.suspend(
                 ctx.scope,
                 ctx.operator,
                 ctx.author.id,
                 "7",
                 "spam_fraud",
                 "Spam."
               )

      assert %Measure{kind: "suspend", accounts_count: 1, target_profile_id: target_id} = measure
      assert target_id == ctx.author.id
      assert DateTime.diff(measure.suspended_until, DateTime.utc_now(), :day) in 6..7

      assert_receive %Phoenix.Socket.Broadcast{event: "disconnect", topic: ^socket_id}

      account = Accounts.get_account!(ctx.author_account.id)
      assert Accounts.suspended?(account)
      refute Accounts.get_account_by_session_token(token)
      assert Repo.all(from(t in AccountToken, where: t.account_id == ^account.id)) == []
      assert Repo.all(from(s in PushSubscription, where: s.account_id == ^account.id)) == []

      # The email speaks the language of the device it had, read before it went.
      author_email = account.email

      assert_received {:email,
                       %Swoosh.Email{
                         to: [{"", ^author_email}],
                         subject: "Your Potok account is suspended"
                       } = email}

      assert email.text_body =~ "Spam."

      assert [%Measure{id: id}] = Measures.suspensions()
      assert id == measure.id
    end

    test "a suspension that ran out holds no more", ctx do
      past = DateTime.add(DateTime.utc_now(:second), -60)

      account =
        ctx.author_account
        |> Ecto.Changeset.change(suspended_at: past, suspended_until: past)
        |> Repo.update!()

      refute Accounts.suspended?(account)
      token = Accounts.generate_account_session_token(account)
      assert Accounts.get_account_by_session_token(token)
    end

    test "for good, and lifted again", ctx do
      assert {:ok, %Measure{suspended_until: nil}} =
               Measures.suspend(ctx.scope, ctx.operator, ctx.author.id, :permanent, "hate", nil)

      assert Accounts.suspended?(Accounts.get_account!(ctx.author_account.id))

      assert {:ok, %Measure{kind: "lift", rule: nil}} =
               Measures.lift(ctx.scope, ctx.operator, ctx.author.id, "Vraćeno.")

      refute Accounts.suspended?(Accounts.get_account!(ctx.author_account.id))
      assert Measures.suspensions() == []

      assert {:error, :not_suspended} = Measures.lift(ctx.scope, ctx.operator, ctx.author.id, nil)
    end

    test "never a system administrator's account, nor for an odd time", ctx do
      assert {:error, :operator} =
               Measures.suspend(ctx.scope, ctx.operator, ctx.operator.id, "7", "hate", nil)

      assert {:error, :duration} =
               Measures.suspend(ctx.scope, ctx.operator, ctx.author.id, "3", "hate", nil)

      refute Accounts.suspended?(Accounts.get_account!(ctx.author_account.id))
    end
  end

  describe "the public log" do
    test "names no private group, note, message or suspended person", ctx do
      private_value = say(ctx.author, ctx.private, "tajna poruka")

      {:ok, _report} =
        ValueReports.report(ctx.admin, private_value, %{
          "reason" => "abuse",
          "to_operators" => "true"
        })

      public_value = say(ctx.author, ctx.public, "javna poruka")

      {:ok, _} =
        Measures.remove_value(ctx.scope, ctx.operator, private_value.id, "hate", "beleška-1")

      {:ok, _} =
        Measures.remove_value(ctx.scope, ctx.operator, public_value.id, "spam_fraud", "beleška-2")

      {:ok, _} =
        Measures.suspend(ctx.scope, ctx.operator, ctx.author.id, "1", "hate", "beleška-3")

      {rows, false} = Measures.public_log()
      assert [suspend, public, private] = rows

      assert private.group_name == nil
      assert public.group_name == "Javna"
      assert suspend.kind == "suspend" and suspend.suspended_until
      assert Enum.all?(rows, &(&1.actor.id == ctx.operator.id))

      dump = inspect(rows)

      for secret <- ["Tajna", "beleška", "tajna poruka", "javna poruka", ctx.author.username] do
        refute dump =~ secret
      end
    end
  end

  describe "find/1" do
    test "finds a public group by its link or id and a person by username", ctx do
      assert {:ok, %{group: %Group{id: id}}} =
               Measures.find("https://potok.app/groups/#{ctx.public.id}/values")

      assert id == ctx.public.id
      assert {:ok, %{group: _}} = Measures.find(" #{ctx.public.id} ")

      assert {:ok, %{profile: profile, accounts: 1, suspended?: false}} =
               Measures.find("@mt-author")

      assert profile.id == ctx.author.id
      assert {:ok, %{profile: _}} = Measures.find("https://potok.app/u/mt-author")
    end

    test "never a private group or a guess", ctx do
      assert {:error, :not_found} = Measures.find("/groups/#{ctx.private.id}")
      assert {:error, :not_found} = Measures.find("mt-auth")
      assert {:error, :not_found} = Measures.find("")
    end
  end
end
