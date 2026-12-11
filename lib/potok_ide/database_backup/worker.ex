defmodule PotokIde.DatabaseBackup.Worker do
  @moduledoc """
  The daily copy of the database (`PotokIde.DatabaseBackup`), an Oban job on
  the queue `backup` that the cron plugin runs at 03:00 UTC.

  Where there is no bucket (dev, test) there is nothing to write, and the job
  is done rather than tried again.
  """

  use Oban.Worker, queue: :backup, max_attempts: 3

  require Logger

  alias PotokIde.DatabaseBackup

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    case DatabaseBackup.run() do
      :ok ->
        :ok

      {:error, :storage_disabled} ->
        :ok

      {:error, reason} ->
        Logger.warning("Daily database backup failed: #{inspect(reason)}")
        {:error, reason}
    end
  end
end
