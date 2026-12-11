defmodule PotokIde.DatabaseBackup do
  @moduledoc """
  A copy of the database in the files' bucket, once a day
  (`PotokIde.DatabaseBackup.Worker`): a Managed Postgres Developer cluster
  keeps one full backup for a day and no point in time, so Potok keeps its own
  two weeks.

  `pg_dump` writes the database to a temporary file, compressed, and that file
  goes to the bucket as `backups/potok-<date>.sql.gz`; the copy `@keep_days`
  older is deleted in the same run, so no listing is asked for and the bucket
  never holds more than those. The file is read into memory for the upload,
  which suits a database of the size Potok keeps (tens of megabytes); a much
  larger one would want a streaming upload.

  The dump goes straight to Postgres, not through a pooler:
  `DIRECT_DATABASE_URL` when it is set, else `DATABASE_URL` with `@pgbouncer.`
  turned into `@direct.`, as [rel/overlays/bin/migrate](/rel/overlays/bin/migrate)
  does. Without a bucket there is nowhere to write and `run/2` says so.

  Restoring one of these (see [docs/notes/backup.md](/docs/notes/backup.md)) is
  not `psql < file`: the dump sets an empty `search_path`, and the triggers
  that compare a group's area then find no operator for `geometry`.
  """

  require Logger

  alias PotokIde.Storage

  @keep_days 14

  @doc "How many days of copies the bucket keeps."
  def keep_days, do: @keep_days

  @doc "The key of `date`'s copy: `backups/potok-2026-12-11.sql.gz`."
  def key(%Date{} = date), do: "backups/potok-#{Date.to_iso8601(date)}.sql.gz"

  @doc "The key of the copy `keep_days/0` before `date`, which `run/2` deletes."
  def old_key(%Date{} = date), do: key(Date.add(date, -@keep_days))

  @doc """
  Writes the copy of the day of `now` and deletes the one it replaces.

  `opts[:dump]` (`fn -> {:ok, body} | {:error, reason}`) stands in for
  `pg_dump`, which tests do not have: the daily copy of a test database would
  prove nothing about the one in production.
  """
  def run(now \\ DateTime.utc_now(), opts \\ []) do
    date = DateTime.to_date(now)
    dump = Keyword.get(opts, :dump, &dump/0)

    if shared?() do
      result =
        with {:ok, body} <- dump.(),
             :ok <- upload(key(date), body) do
          :ok
        end

      forget(old_key(date))
      result
    else
      {:error, :storage_disabled}
    end
  end

  defp shared?, do: Storage.adapter() == Storage.S3

  defp upload(key, body) do
    meta = %{"created-at" => Integer.to_string(System.system_time(:millisecond))}

    case Storage.S3.put_object(key, body, "application/gzip", meta) do
      :ok ->
        :ok

      {:error, reason} ->
        {:error, {:upload, reason}}
    end
  end

  # A copy that is not there any more is a key that was not written (a failed
  # day), which is not worth a warning.
  defp forget(key) do
    case Storage.S3.delete(key) do
      :ok ->
        :ok

      {:error, reason} ->
        Logger.warning("Old database backup #{key} not deleted: #{inspect(reason)}")
    end
  end

  defp dump do
    path = Path.join(System.tmp_dir!(), "potok-backup.sql.gz")

    with {:ok, connection} <- connection() do
      {output, status} =
        System.cmd("pg_dump", args(connection) ++ ["--file", path],
          env: env(connection),
          stderr_to_stdout: true
        )

      result =
        if status == 0 do
          case File.read(path) do
            {:ok, body} -> {:ok, body}
            {:error, reason} -> {:error, reason}
          end
        else
          Logger.error("pg_dump failed (#{status}): #{String.slice(output, 0, 500)}")
          {:error, {:pg_dump, status}}
        end

      File.rm(path)
      result
    end
  end

  defp args(connection) do
    [
      "--host",
      connection.host,
      "--port",
      Integer.to_string(connection.port),
      "--username",
      connection.user,
      "--dbname",
      connection.database,
      # A backup put back by another role keeps working: the objects belong to
      # the role that restores it, and a comment on an extension needs its
      # owner (`COMMENT ON EXTENSION`), which the app's role is not.
      "--no-owner",
      "--no-acl",
      "--no-comments",
      "--compress=9"
    ]
  end

  # The password goes through the environment, not the command line, where
  # every process of the machine could read it.
  defp env(connection) do
    if connection.password, do: [{"PGPASSWORD", connection.password}], else: []
  end

  defp connection do
    url =
      System.get_env("DIRECT_DATABASE_URL") ||
        case System.get_env("DATABASE_URL") do
          nil -> nil
          url -> String.replace(url, "@pgbouncer.", "@direct.")
        end

    case url && URI.parse(url) do
      %URI{host: host, userinfo: userinfo} = uri when is_binary(host) and is_binary(userinfo) ->
        {user, password} =
          case String.split(userinfo, ":", parts: 2) do
            [user, password] -> {URI.decode_www_form(user), URI.decode_www_form(password)}
            [user] -> {URI.decode_www_form(user), nil}
          end

        {:ok,
         %{
           host: host,
           port: uri.port || 5432,
           user: user,
           password: password,
           database: String.trim_leading(uri.path || "", "/")
         }}

      _none ->
        {:error, :no_database_url}
    end
  end
end
