defmodule PotokIde.DatabaseBackupTest do
  use ExUnit.Case, async: true

  alias PotokIde.DatabaseBackup

  test "a copy is named by its date, and the one it replaces two weeks older" do
    assert DatabaseBackup.key(~D[2026-12-11]) == "backups/potok-2026-12-11.sql.gz"
    assert DatabaseBackup.old_key(~D[2026-12-11]) == "backups/potok-2026-11-27.sql.gz"
    assert DatabaseBackup.keep_days() == 14
  end

  test "the bucket holds a month's worth across a year's end" do
    assert DatabaseBackup.old_key(~D[2027-01-04]) == "backups/potok-2026-12-21.sql.gz"
  end

  # The tests keep their files on disk (`PotokIde.Storage.Local`), so there is
  # no bucket to write a copy to, and `pg_dump` is not asked for one.
  test "without a bucket there is nothing to write" do
    assert DatabaseBackup.run(~U[2026-12-11 03:00:00Z], dump: fn -> flunk("no dump expected") end) ==
             {:error, :storage_disabled}
  end
end
