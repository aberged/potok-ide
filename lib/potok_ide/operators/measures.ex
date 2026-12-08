defmodule PotokIde.Operators.Measures do
  @moduledoc """
  The measures of the system administrators (TERMS §7), each one a row of
  the public log (`PotokIde.Operators.Measure`, `/mere`) and an email to the
  people it concerns, with the rule it names and a note they may answer:

    * `remove_value/5` - a message goes, as when a group admin deletes it,
      and one that carries a decision stays;
    * `remove_group/5` - a group goes with every group below it, but never
      root, a direct conversation, a thread or an app's record;
    * `suspend/6` - the accounts that hold a profile neither keep a session
      nor sign in, for a number of days or for good; their devices go;
    * `lift/4` - they sign in again.

  Each asks `PotokIde.Operators.operator?/1` first and acts as the
  operator's own profile, which the group's history then names, with how
  (`via: :operator`). A private group they reach only through a report of a
  message in it (`ValueReports`), never by its link: a measure on one with
  no such report is `{:error, :not_reachable}`.
  """

  import Ecto.Query

  alias PotokIde.Accounts.{Account, AccountNotifier, AccountToken, PushSubscription, Scope}
  alias PotokIde.Operators
  alias PotokIde.Operators.Measure
  alias PotokIde.PushNotifications.Dispatch
  alias PotokIde.Repo
  alias PotokIde.Social

  alias PotokIde.Social.{
    AccountProfile,
    Group,
    GroupDeletion,
    GroupMemberRole,
    GroupRole,
    Profile,
    Value,
    ValueReport
  }

  @topic "operators:measures"
  @days [1, 7, 30]
  @note_max 2000
  @per_page 50

  @type reason ::
          :not_permitted
          | :not_found
          | :not_reachable
          | :rule
          | :duration
          | :decision
          | :cannot_delete_root_group
          | :not_removable
          | :no_accounts
          | :operator
          | :not_suspended

  @doc "Where the pages of the system administrators hear of a new measure."
  def topic, do: @topic

  @doc "The days a suspension may last; anything else is for good."
  def days, do: @days

  # ---------
  # Measures
  # ---------

  @doc """
  Removes the message `value_id` under `rule` (`Measure.rules/0`), with a
  `note` for its author, who gets it by email.
  """
  @spec remove_value(Scope.t(), Profile.t(), integer(), String.t(), String.t() | nil) ::
          {:ok, Measure.t()} | {:error, reason()}
  def remove_value(%Scope{} = scope, %Profile{} = actor, value_id, rule, note)
      when is_integer(value_id) do
    with {:ok, actor} <- operator_profile(scope, actor),
         {:ok, rule} <- rule(rule),
         %Value{} = value <- get_value(value_id) || {:error, :not_found},
         true <- reachable_value?(value) || {:error, :not_reachable},
         excerpt = Value.excerpt(value, 280),
         {:ok, _deleted} <- Social.moderate_value(value, actor: actor, via: :operator) do
      note = note(note)

      action =
        log!(scope, actor, %{
          kind: "remove_value",
          rule: rule,
          note: note,
          value_id: value.id,
          target_profile_id: value.creator_id,
          group: value.group
        })

      tell([value.creator_id], %{
        kind: "remove_value",
        rule: rule,
        note: note,
        group_name: value.group.name,
        excerpt: excerpt
      })

      broadcast()
      {:ok, action}
    end
  end

  @doc """
  Removes the group `group_id` with everything below it, under `rule`, with
  a `note` for its admins, who get it by email.
  """
  @spec remove_group(Scope.t(), Profile.t(), integer(), String.t(), String.t() | nil) ::
          {:ok, Measure.t()} | {:error, reason()}
  def remove_group(%Scope{} = scope, %Profile{} = actor, group_id, rule, note)
      when is_integer(group_id) do
    with {:ok, actor} <- operator_profile(scope, actor),
         {:ok, rule} <- rule(rule),
         %Group{} = group <- Repo.get(Group, group_id) || {:error, :not_found},
         :ok <- removable(group),
         true <- reachable_group?(group) || {:error, :not_reachable},
         admin_ids = admin_profile_ids(group),
         {:ok, %{deleted: count}} <- GroupDeletion.delete_by_operator(actor, group) do
      note = note(note)
      action = log!(scope, actor, %{kind: "remove_group", rule: rule, note: note, group: group})

      tell(admin_ids, %{
        kind: "remove_group",
        rule: rule,
        note: note,
        group_name: group.name,
        count: count
      })

      broadcast()
      {:ok, action}
    end
  end

  @doc """
  Suspends every account that holds the profile `profile_id`, for `days`
  (`days/0`) or for good (`:permanent`), under `rule`: their sessions end at
  once, their devices are forgotten, and each gets the `note` by email. A
  system administrator's own account is never suspended:
  `{:error, :operator}`.
  """
  @spec suspend(
          Scope.t(),
          Profile.t(),
          integer(),
          pos_integer() | :permanent,
          String.t(),
          String.t() | nil
        ) :: {:ok, Measure.t()} | {:error, reason()}
  def suspend(%Scope{} = scope, %Profile{} = actor, profile_id, duration, rule, note)
      when is_integer(profile_id) do
    with {:ok, actor} <- operator_profile(scope, actor),
         {:ok, rule} <- rule(rule),
         {:ok, until} <- until(duration),
         {:ok, target} <- person(profile_id),
         {:ok, accounts} <- suspendable(holders([target.id])) do
      note = note(note)
      ids = Enum.map(accounts, & &1.id)
      # Read before the devices go: the email speaks the language of the newest.
      locales = locales(ids)

      {:ok, {action, tokens}} =
        Repo.transact(fn ->
          now = DateTime.utc_now(:second)

          Repo.update_all(from(a in Account, where: a.id in ^ids),
            set: [suspended_at: now, suspended_until: until]
          )

          tokens =
            Repo.all(
              from(t in AccountToken, where: t.account_id in ^ids and t.context == "session")
            )

          Repo.delete_all(from(t in AccountToken, where: t.account_id in ^ids))
          Repo.delete_all(from(s in PushSubscription, where: s.account_id in ^ids))

          action =
            log!(scope, actor, %{
              kind: "suspend",
              rule: rule,
              note: note,
              target_profile_id: target.id,
              accounts_count: length(ids),
              suspended_until: until
            })

          {:ok, {action, tokens}}
        end)

      PotokIdeWeb.AccountAuth.disconnect_sessions(tokens)

      tell_accounts(accounts, locales, %{kind: "suspend", rule: rule, note: note, until: until})
      broadcast()
      {:ok, action}
    end
  end

  @doc """
  Lifts the suspension of the accounts that hold the profile `profile_id`,
  each told by email, with the `note`.
  """
  @spec lift(Scope.t(), Profile.t(), integer(), String.t() | nil) ::
          {:ok, Measure.t()} | {:error, reason()}
  def lift(%Scope{} = scope, %Profile{} = actor, profile_id, note) when is_integer(profile_id) do
    with {:ok, actor} <- operator_profile(scope, actor),
         %Profile{} = target <- Repo.get(Profile, profile_id) || {:error, :not_found},
         {:ok, accounts} <- suspended(target.id) do
      note = note(note)
      ids = Enum.map(accounts, & &1.id)

      {:ok, action} =
        Repo.transact(fn ->
          Repo.update_all(from(a in Account, where: a.id in ^ids),
            set: [suspended_at: nil, suspended_until: nil]
          )

          {:ok,
           log!(scope, actor, %{
             kind: "lift",
             note: note,
             target_profile_id: target.id,
             accounts_count: length(ids)
           })}
        end)

      tell_accounts(accounts, locales(ids), %{kind: "lift", note: note})
      broadcast()
      {:ok, action}
    end
  end

  # ---------
  # Reading
  # ---------

  @doc """
  The public log, the newest first, `#{@per_page}` a page: `{rows, more?}`.
  A row says when, what, under which rule and who took it, and names a group
  only if it was public; never the note, a message or a suspended person.
  """
  def public_log(page \\ 1) when is_integer(page) and page >= 1 do
    rows =
      from(a in Measure,
        order_by: [desc: a.id],
        limit: ^(@per_page + 1),
        offset: ^((page - 1) * @per_page),
        preload: [:actor_profile]
      )
      |> Repo.all()

    {rows |> Enum.take(@per_page) |> Enum.map(&public_row/1), length(rows) > @per_page}
  end

  defp public_row(%Measure{} = action) do
    %{
      id: action.id,
      at: action.inserted_at,
      kind: action.kind,
      rule: action.rule,
      actor: action.actor_profile,
      group_name: if(action.group_public, do: action.group_name),
      suspended_until: action.suspended_until
    }
  end

  @doc "The whole log for the system administrators, notes and people included."
  def log(limit \\ 100) do
    from(a in Measure,
      order_by: [desc: a.id],
      limit: ^limit,
      preload: [:actor_profile, :target_profile]
    )
    |> Repo.all()
  end

  @doc """
  The profiles whose accounts are suspended now, each with the measure that
  did it, the newest first.
  """
  def suspensions do
    from(a in Measure,
      where: a.kind == "suspend" and a.target_profile_id in subquery(suspended_profile_ids()),
      distinct: a.target_profile_id,
      order_by: [asc: a.target_profile_id, desc: a.id],
      preload: [:target_profile, :actor_profile]
    )
    |> Repo.all()
    |> Enum.sort_by(& &1.id, :desc)
  end

  @doc """
  What a system administrator typed to find a target: a public group by its
  link or id, or a person by a link to their page or their exact username.
  `{:ok, %{group: group}}`, `{:ok, %{profile: profile, accounts: count,
  suspended?: boolean}}` or `{:error, :not_found}`.
  """
  def find(text) when is_binary(text) do
    text = String.trim(text)

    case {Regex.run(~r{/u/([^/?#\s]+)}, text, capture: :all_but_first),
          Regex.run(~r"(?:/groups/|^)(\d{1,18})(?:[/?#]|$)", text, capture: :all_but_first)} do
      {[username], _} -> find_profile(username)
      {nil, [id]} -> find_group(String.to_integer(id))
      {nil, nil} -> find_profile(String.trim_leading(text, "@"))
    end
  end

  defp find_group(id) do
    with %Group{is_public: true} = group <- Repo.get(Group, id),
         :ok <- removable(group) do
      {:ok, %{group: group}}
    else
      _ -> {:error, :not_found}
    end
  end

  defp find_profile(""), do: {:error, :not_found}

  defp find_profile(username) do
    case Social.get_profile_by_username(username) do
      %Profile{kind: :person} = profile -> {:ok, profile_target(profile)}
      _ -> {:error, :not_found}
    end
  end

  @doc """
  A person as the measure dialog shows them: how many accounts hold the
  profile and whether they are suspended, never which.
  """
  def profile_target(%Profile{} = profile) do
    accounts = holders([profile.id])

    %{
      profile: profile,
      accounts: length(accounts),
      suspended?: Enum.any?(accounts, &PotokIde.Accounts.suspended?/1)
    }
  end

  @doc """
  What the measure dialog shows of the target of a measure `kind`:
  `%{value: value}` with its author, files and group, `%{group: group,
  subgroups: count}`, or a person as `profile_target/1` gives them.
  `{:error, :not_found}` when it is gone, or is not one the measure takes.
  """
  def target("remove_value", value_id) when is_integer(value_id) do
    case Value |> Repo.get(value_id) |> Repo.preload([:creator, :attachments, :group]) do
      %Value{} = value -> {:ok, %{value: value}}
      nil -> {:error, :not_found}
    end
  end

  def target("remove_group", group_id) when is_integer(group_id) do
    with %Group{} = group <- Repo.get(Group, group_id),
         :ok <- removable(group) do
      subgroups = Enum.count(GroupDeletion.tree(group), &(&1.kind == :subgroup))
      {:ok, %{group: group, subgroups: subgroups}}
    else
      _ -> {:error, :not_found}
    end
  end

  def target(kind, profile_id) when kind in ["suspend", "lift"] and is_integer(profile_id) do
    case person(profile_id) do
      {:ok, profile} -> {:ok, profile_target(profile)}
      error -> error
    end
  end

  def target(_kind, _id), do: {:error, :not_found}

  @doc "Whether `group` is one a measure may remove (`remove_group/5`)."
  def group_removable?(%Group{} = group), do: removable(group) == :ok

  # ---------
  # Helpers
  # ---------

  defp operator_profile(%Scope{account: %Account{} = account} = scope, %Profile{id: id}) do
    with true <- Operators.operator?(scope),
         %Profile{} = profile <- Social.get_profile_for_account(account, id) do
      {:ok, profile}
    else
      _ -> {:error, :not_permitted}
    end
  end

  defp operator_profile(_scope, _actor), do: {:error, :not_permitted}

  defp rule(rule) do
    if rule in Measure.rules(), do: {:ok, rule}, else: {:error, :rule}
  end

  defp until(:permanent), do: {:ok, nil}
  defp until("permanent"), do: {:ok, nil}

  defp until(days) when days in @days,
    do: {:ok, DateTime.add(DateTime.utc_now(:second), days, :day)}

  defp until(days) when is_binary(days) do
    case Integer.parse(days) do
      {days, ""} when days in @days -> until(days)
      _other -> {:error, :duration}
    end
  end

  defp until(_duration), do: {:error, :duration}

  defp note(note) when is_binary(note) do
    case note |> String.trim() |> String.slice(0, @note_max) do
      "" -> nil
      note -> note
    end
  end

  defp note(_note), do: nil

  defp person(profile_id) do
    case Repo.get(Profile, profile_id) do
      %Profile{kind: :person} = profile -> {:ok, profile}
      _ -> {:error, :not_found}
    end
  end

  defp get_value(value_id) do
    Value
    |> Repo.get(value_id)
    |> Repo.preload([:attachments, :group])
  end

  defp removable(%Group{is_root: true}), do: {:error, :cannot_delete_root_group}
  defp removable(%Group{is_direct: true}), do: {:error, :not_removable}
  defp removable(%Group{parent_value_id: id}) when not is_nil(id), do: {:error, :not_removable}
  defp removable(%Group{external_key: key}) when not is_nil(key), do: {:error, :not_removable}
  defp removable(%Group{}), do: :ok

  # A private group only through a report sent to the system administrators.
  defp reachable_value?(%Value{group: %Group{is_public: true}}), do: true

  defp reachable_value?(%Value{id: id}),
    do: Repo.exists?(from(r in ValueReport, where: r.value_id == ^id and r.to_operators))

  defp reachable_group?(%Group{is_public: true}), do: true

  defp reachable_group?(%Group{id: id}) do
    Repo.exists?(
      from(r in ValueReport,
        join: v in Value,
        on: v.id == r.value_id,
        where: v.group_id == ^id and r.to_operators
      )
    )
  end

  defp suspendable([]), do: {:error, :no_accounts}

  defp suspendable(accounts) do
    if Enum.any?(accounts, &Operators.account?/1),
      do: {:error, :operator},
      else: {:ok, accounts}
  end

  defp suspended(profile_id) do
    case Enum.filter(holders([profile_id]), &PotokIde.Accounts.suspended?/1) do
      [] -> {:error, :not_suspended}
      accounts -> {:ok, accounts}
    end
  end

  # The accounts that hold any of the profiles.
  defp holders([]), do: []

  defp holders(profile_ids) do
    from(a in Account,
      where:
        a.id in subquery(
          from(ap in AccountProfile, where: ap.profile_id in ^profile_ids, select: ap.account_id)
        ),
      order_by: a.id
    )
    |> Repo.all()
  end

  defp suspended_profile_ids do
    now = DateTime.utc_now(:second)

    from(ap in AccountProfile,
      join: a in Account,
      on: a.id == ap.account_id,
      where:
        not is_nil(a.suspended_at) and (is_nil(a.suspended_until) or a.suspended_until > ^now),
      select: ap.profile_id
    )
  end

  defp admin_profile_ids(%Group{id: group_id}) do
    admin_key = GroupRole.admin_key()

    from(r in GroupMemberRole,
      join: p in Profile,
      on: p.id == r.profile_id,
      where: r.group_id == ^group_id and r.role_key == ^admin_key and p.kind == :person,
      select: r.profile_id
    )
    |> Repo.all()
  end

  defp log!(%Scope{account: account}, %Profile{} = actor, attrs) do
    {group, attrs} = Map.pop(attrs, :group)

    snapshot =
      case group do
        %Group{} ->
          %{
            group_id: group.id,
            group_name: String.slice(group.name || "", 0, 255),
            group_public: group.is_public
          }

        nil ->
          %{}
      end

    Measure
    |> struct!(
      attrs
      |> Map.merge(snapshot)
      |> Map.merge(%{actor_profile_id: actor.id, actor_account_id: account.id})
    )
    |> Repo.insert!()
  end

  defp tell(profile_ids, measure) do
    accounts = Enum.filter(holders(Enum.reject(profile_ids, &is_nil/1)), & &1.confirmed_at)
    tell_accounts(accounts, locales(Enum.map(accounts, & &1.id)), measure)
  end

  defp tell_accounts(accounts, locales, measure) do
    default = PotokIdeWeb.Locale.default_locale()

    Dispatch.run(fn ->
      Enum.each(accounts, fn account ->
        Gettext.with_locale(PotokIdeWeb.Gettext, Map.get(locales, account.id, default), fn ->
          AccountNotifier.deliver_measure(account, measure)
        end)
      end)
    end)
  end

  # The language of each account's newest device, among those Potok speaks.
  defp locales([]), do: %{}

  defp locales(account_ids) do
    supported = PotokIdeWeb.Locale.supported_locales()

    from(s in PushSubscription,
      where: s.account_id in ^account_ids and s.locale in ^supported,
      order_by: [asc: s.updated_at],
      select: {s.account_id, s.locale}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp broadcast,
    do: Phoenix.PubSub.broadcast(PotokIde.PubSub, @topic, :operator_measures_changed)
end
