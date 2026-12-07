defmodule PotokIde.Operators.Stats do
  @moduledoc """
  How many people, groups and messages Potok holds and how that grows, for
  its system administrators' page (`/nadzor`, `PotokIde.Operators`). Only
  sums: no name, no group and no text is read.

  What counts:

    * accounts: confirmed ones, as an invited address nobody claimed is no
      one yet;
    * people: profiles of persons, not processes' or deleted ones;
    * groups: what people make and see as groups, without threads, an app's
      records and direct conversations, which are counted apart;
    * messages: chat values, not an app's data;
    * active: the profiles that wrote a message in the last day, week and
      30 days.

  The overview is kept for ten minutes, and its reads stop after a few
  seconds instead of holding a connection (`Repo.with_statement_timeout/3`).
  """

  import Ecto.Query

  alias PotokIde.Accounts.Account
  alias PotokIde.Events.Event
  alias PotokIde.Polls.Poll
  alias PotokIde.{Cache, Repo}
  alias PotokIde.Social.{Group, Profile, Value, ValueAttachment}

  @days 30
  @ttl :timer.minutes(10)
  @timeout 8_000

  def days, do: @days

  @doc """
  The overview, kept for ten minutes: `{:ok, overview}`, or `{:error,
  :timeout}` when the database took too long (and nothing is kept).
  """
  def overview do
    Cache.fetch_with_ttl({__MODULE__, :overview}, fn ->
      case read() do
        {:ok, overview} -> {:ok, overview, @ttl}
        error -> error
      end
    end)
  end

  @doc """
  The overview read now: the totals, the active profiles and, for each of
  the last #{@days} days up to `today` (UTC), the accounts, groups and
  messages that day brought.
  """
  def read(today \\ Date.utc_today()) do
    since = DateTime.new!(Date.add(today, 1 - @days), ~T[00:00:00], "Etc/UTC")

    Repo.with_statement_timeout(@timeout, fn ->
      %{
        totals: totals(),
        active: active(),
        days: days(today, since),
        read_at: DateTime.utc_now(:second)
      }
    end)
  end

  defp totals do
    groups =
      from(g in groups(),
        group_by: g.is_public,
        select: {g.is_public, count(g.id)}
      )
      |> Repo.all()
      |> Map.new()

    %{
      accounts: count(from(a in Account, where: not is_nil(a.confirmed_at))),
      people: count(from(p in Profile, where: p.kind == :person)),
      public_groups: Map.get(groups, true, 0),
      private_groups: Map.get(groups, false, 0),
      direct: count(from(g in Group, where: g.is_direct)),
      messages: count(messages()),
      files: count(ValueAttachment),
      polls: count(Poll),
      events: count(Event)
    }
  end

  # The profiles that wrote in the last day, week and month, in one pass.
  defp active do
    now = DateTime.utc_now(:second)
    day = DateTime.add(now, -1, :day)
    week = DateTime.add(now, -7, :day)
    month = DateTime.add(now, -@days, :day)

    from(v in messages(),
      join: p in Profile,
      on: p.id == v.creator_id and p.kind == :person,
      where: v.inserted_at >= ^month,
      select: %{
        day:
          fragment(
            "count(DISTINCT ?) FILTER (WHERE ? >= ?)",
            v.creator_id,
            v.inserted_at,
            type(^day, :utc_datetime)
          ),
        week:
          fragment(
            "count(DISTINCT ?) FILTER (WHERE ? >= ?)",
            v.creator_id,
            v.inserted_at,
            type(^week, :utc_datetime)
          ),
        month: fragment("count(DISTINCT ?)", v.creator_id)
      }
    )
    |> Repo.one()
  end

  # Each day of the window, the oldest first, with zeros where nothing came.
  defp days(today, since) do
    accounts = per_day(from(a in Account, where: not is_nil(a.confirmed_at)), since)
    groups = per_day(groups(), since)
    messages = per_day(messages(), since)

    for offset <- (@days - 1)..0//-1 do
      date = Date.add(today, -offset)

      %{
        date: date,
        accounts: Map.get(accounts, date, 0),
        groups: Map.get(groups, date, 0),
        messages: Map.get(messages, date, 0)
      }
    end
  end

  defp per_day(query, since) do
    from(r in query,
      where: r.inserted_at >= ^since,
      group_by: fragment("?::date", r.inserted_at),
      select: {fragment("?::date", r.inserted_at), count(r.id)}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp groups do
    from(g in Group,
      where:
        not g.is_root and not g.is_direct and is_nil(g.parent_value_id) and
          is_nil(g.external_key)
    )
  end

  defp messages, do: from(v in Value, where: not v.is_data)

  defp count(query), do: Repo.aggregate(query, :count)
end
