defmodule Mix.Tasks.Potok.DepsAudit do
  @shortdoc "Audits mix.lock against OSV's advisories"

  @moduledoc """
  Asks [OSV](https://osv.dev) for every package in `mix.lock` and fails on an
  advisory that no version of the lock answers.

  The same advisories reach `mix deps.get` in the build, which prints them but
  exits zero; this task makes the check a gate. `mix_audit` is no use here: it
  reads `mirego/elixir-security-advisories`, a repository archived in 2023, and
  so it never sees an EEF advisory from 2026.

  An advisory without a fixed release is named in `@accepted`, with the reason,
  and printed as a note instead of failing the run. Anything else must be fixed
  in `mix.exs` and the lock.
  """

  use Mix.Task

  @osv "https://api.osv.dev/v1"

  # package => {an id of the advisory (CVE, GHSA or EEF), why no version
  # answers it}. Any of the advisory's ids counts, as OSV names one of them.
  @accepted %{
    "earmark" => {
      "CVE-2026-48591",
      "every 1.4 release is in the advisory's range and 1.5 is retired; what " <>
        "Earmark renders goes through RichContentScrubber, whose attributes are an allow-list"
    }
  }

  @impl true
  def run(_args) do
    # The task asks OSV without starting the application, so it starts the
    # pool `Req` looks for itself.
    case Finch.start_link(name: Req.Finch) do
      {:ok, _pid} -> :ok
      {:error, {:already_started, _pid}} -> :ok
    end

    packages = lock_packages(Mix.Dep.Lock.read())
    Mix.shell().info("Auditing #{length(packages)} packages of mix.lock against OSV…")

    results =
      packages
      |> Enum.chunk_every(200)
      |> Enum.flat_map(&query_batch/1)

    vulns =
      for {name, version, ids} <- results, id <- ids, do: {name, version, id}

    known =
      vulns
      |> Enum.map(&elem(&1, 2))
      |> Enum.uniq()
      |> Map.new(&{&1, advisory(&1)})

    # An advisory has several ids, and OSV answers with one of them.
    ids_of = fn id -> [id | Map.get(known[id] || %{}, "aliases", [])] end

    accepted? = fn name, id ->
      case @accepted[name] do
        {accepted_id, _reason} -> accepted_id in ids_of.(id)
        nil -> false
      end
    end

    for {name, version, id} <- vulns, not accepted?.(name, id) do
      Mix.shell().error("#{name} #{version}: #{describe(id, Map.get(known, id))}")
    end

    for {name, {id, reason}} <- @accepted,
        Enum.any?(vulns, fn {vuln_name, _version, vuln_id} ->
          vuln_name == name and accepted?.(name, vuln_id)
        end) do
      Mix.shell().info("Accepted: #{name} #{id} — #{reason}")
    end

    case Enum.reject(vulns, fn {name, _version, id} -> accepted?.(name, id) end) do
      [] -> Mix.shell().info("No unaccepted vulnerabilities found.")
      found -> Mix.raise("#{length(found)} advisories are not answered by mix.lock")
    end
  end

  defp lock_packages(lock) do
    for {name, value} <- lock,
        is_tuple(value) and tuple_size(value) >= 3 and elem(value, 0) == :hex,
        do: {Atom.to_string(name), elem(value, 2)}
  end

  defp query_batch(packages) do
    queries =
      for {name, version} <- packages do
        %{package: %{name: name, ecosystem: "Hex"}, version: version}
      end

    case Req.post("#{@osv}/querybatch",
           json: %{queries: queries},
           retry: :transient,
           receive_timeout: 30_000
         ) do
      {:ok, %Req.Response{status: 200, body: %{"results" => results}}} ->
        packages
        |> Enum.zip(results)
        |> Enum.map(fn {{name, version}, result} ->
          ids = for %{"id" => id} <- result["vulns"] || [], do: id
          {name, version, ids}
        end)

      other ->
        Mix.raise("OSV did not answer: #{inspect(other)}")
    end
  end

  defp advisory(id) do
    case Req.get("#{@osv}/vulns/#{id}", retry: :transient, receive_timeout: 30_000) do
      {:ok, %Req.Response{status: 200, body: body}} -> body
      _other -> %{}
    end
  end

  defp describe(id, body) do
    summary = body["summary"] || ""
    cve = body |> Map.get("aliases", []) |> Enum.find(&String.starts_with?(&1, "CVE-"))
    fixed = fixed_versions(body)

    [id, cve, summary, fixed, "https://osv.dev/vulnerability/#{id}"]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
  end

  defp fixed_versions(body) do
    fixed =
      for %{"ranges" => ranges} <- body["affected"] || [],
          %{"events" => events} <- ranges,
          %{"fixed" => version} <- events,
          do: version

    case Enum.uniq(fixed) do
      [] -> nil
      versions -> "fixed in " <> Enum.join(versions, ", ")
    end
  end
end
