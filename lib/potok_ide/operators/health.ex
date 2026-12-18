defmodule PotokIde.Operators.Health do
  @moduledoc """
  How Potok is doing right now, for its system administrators' page
  (`/nadzor`, `PotokIde.Operators`): every machine of the cluster, the
  background work, push devices, emails, storage and what the month costs.

  Nothing here names a person or shows anything anyone wrote: only counts,
  sizes and times. Each part is read on its own, so one that fails (a machine
  that does not answer, a table not there yet) leaves the others standing as
  `nil`.
  """

  import Ecto.Query

  alias PotokIde.Accounts.PushSubscription
  alias PotokIde.{Cache, HostingCosts, Metrics, Repo, Version}
  alias PotokIde.Social.ValueAttachment

  require Logger

  # How long another machine has to answer.
  @node_timeout 2_000
  # How many kinds of push failure the page lists.
  @failure_kinds 5

  @email_sent {__MODULE__, :emails_sent}
  @email_failed {__MODULE__, :emails_failed}
  @email_last_failure {__MODULE__, :email_last_failure}

  @doc "Everything the health section shows, read now."
  def snapshot do
    nodes = nodes()

    %{
      nodes: nodes,
      emails: email_totals(nodes),
      jobs: part(:jobs, &jobs/0),
      process_lag: part(:process_lag, &Metrics.process_lag/0),
      push: part(:push, &push/0),
      storage: part(:storage, &storage/0),
      costs: part(:costs, &costs/0),
      taken_at: DateTime.utc_now(:second)
    }
  end

  @doc """
  This machine: since when it runs, its memory, processes and run queue,
  the profiles on group pages and the PubSub subscriptions it knows of, and
  the emails it sent since it started. Called on every machine by
  `snapshot/0`.
  """
  def node_info do
    {uptime_ms, _since_last} = :erlang.statistics(:wall_clock)
    memory = :erlang.memory()

    %{
      node: node(),
      version: Version.vsn(),
      deploy: Version.deploy(),
      uptime_seconds: div(uptime_ms, 1000),
      memory: Map.new([:total, :processes, :binary, :ets], &{&1, memory[&1]}),
      processes: :erlang.system_info(:process_count),
      run_queue: :erlang.statistics(:total_run_queue_lengths),
      schedulers: :erlang.system_info(:schedulers_online),
      online: ets_size(PotokIde.Presence.Online),
      subscriptions: Registry.count(PotokIde.PubSub),
      emails: emails()
    }
  end

  @doc """
  Counts an email this machine handed to the mailer (`:sent`) or could not
  (`:failed`), for the page (`PotokIde.Accounts.AccountNotifier`). The counts
  live as long as the machine runs.
  """
  def email_delivered(:sent) do
    Cache.bump(@email_sent)
    :ok
  end

  def email_delivered(:failed) do
    Cache.bump(@email_failed)
    Cache.put(@email_last_failure, DateTime.utc_now(:second))
    :ok
  end

  defp emails do
    %{
      sent: counter(@email_sent),
      failed: counter(@email_failed),
      last_failure_at:
        case Cache.get(@email_last_failure) do
          {:ok, at} -> at
          :error -> nil
        end
    }
  end

  # The emails of every machine that answered, together.
  defp email_totals(nodes) do
    emails = for %{emails: emails} <- nodes, do: emails

    %{
      sent: Enum.sum_by(emails, & &1.sent),
      failed: Enum.sum_by(emails, & &1.failed),
      last_failure_at:
        emails
        |> Enum.map(& &1.last_failure_at)
        |> Enum.reject(&is_nil/1)
        |> Enum.max(DateTime, fn -> nil end)
    }
  end

  defp counter(key) do
    case Cache.get(key) do
      {:ok, count} when is_integer(count) -> count
      _none -> 0
    end
  end

  # This machine first, then the others by name; one that does not answer
  # in time is listed as such.
  defp nodes do
    others = Enum.sort(Node.list())

    [node() | others]
    |> :erpc.multicall(__MODULE__, :node_info, [], @node_timeout)
    |> Enum.zip([node() | others])
    |> Enum.map(fn
      {{:ok, info}, _node} -> info
      {_error, node} -> %{node: node, unreachable?: true}
    end)
  end

  # The jobs in Oban's table by queue and state, and how long the oldest
  # one ready to run has waited.
  defp jobs do
    counts =
      from(j in Oban.Job,
        group_by: [j.queue, j.state],
        select: {j.queue, j.state, count(j.id)}
      )
      |> Repo.all()

    oldest =
      Repo.one(from(j in Oban.Job, where: j.state == "available", select: min(j.scheduled_at)))

    %{
      by_queue:
        counts
        |> Enum.group_by(&elem(&1, 0), fn {_queue, state, count} -> {state, count} end)
        |> Enum.map(fn {queue, states} -> {queue, Map.new(states)} end)
        |> Enum.sort(),
      oldest_waiting_seconds:
        oldest && max(DateTime.diff(DateTime.utc_now(), oldest_at(oldest), :second), 0)
    }
  end

  defp oldest_at(%DateTime{} = at), do: at
  defp oldest_at(%NaiveDateTime{} = at), do: DateTime.from_naive!(at, "Etc/UTC")

  # The devices that take pushes, by platform, and what went wrong in the
  # last day: how many devices failed, the most common reasons, and the last
  # push that arrived.
  defp push do
    since = DateTime.add(DateTime.utc_now(:second), -1, :day)

    by_platform =
      from(s in PushSubscription,
        group_by: s.device_platform,
        select: {s.device_platform, count(s.id)}
      )
      |> Repo.all()
      |> Enum.sort_by(fn {platform, _count} -> to_string(platform) end)

    failures =
      from(s in PushSubscription,
        where: s.last_failure_at >= ^since,
        group_by: s.failure_reason,
        select: {s.failure_reason, count(s.id)},
        order_by: [desc: count(s.id)],
        limit: @failure_kinds
      )
      |> Repo.all()

    %{
      devices: Enum.reduce(by_platform, 0, fn {_platform, count}, sum -> sum + count end),
      by_platform: by_platform,
      failed_today:
        Repo.one(
          from(s in PushSubscription, where: s.last_failure_at >= ^since, select: count(s.id))
        ),
      failures: Enum.map(failures, fn {reason, count} -> {short(reason), count} end),
      last_success_at: Repo.one(from(s in PushSubscription, select: max(s.last_success_at)))
    }
  end

  defp short(nil), do: nil
  defp short(reason), do: String.slice(reason, 0, 120)

  # Files people and apps keep, and the database.
  defp storage do
    {files, bytes} =
      Repo.one(
        from(a in ValueAttachment, select: {count(a.id), type(sum(a.byte_size), :integer)})
      )

    %{rows: [[database_bytes]]} = Repo.query!("SELECT pg_database_size(current_database())")

    %{files: files, file_bytes: bytes || 0, database_bytes: database_bytes}
  end

  # What the month cost so far and where it is heading, as `/troskovi` shows.
  defp costs do
    %{current: current, estimating?: estimating?} = HostingCosts.overview()

    %{
      so_far: current.estimate,
      projected: current.projected,
      estimating?: estimating?
    }
  end

  defp part(name, fun) do
    fun.()
  rescue
    error ->
      Logger.warning("Health #{name} unknown: #{Exception.message(error)}")
      nil
  end

  defp ets_size(table) do
    case :ets.info(table, :size) do
      :undefined -> 0
      size -> size
    end
  end
end
