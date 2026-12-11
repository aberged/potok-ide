# Database backups

A copy of the database in the files' bucket, once a day, kept for two weeks:
[lib/potok_ide/database_backup.ex](/lib/potok_ide/database_backup.ex), its
[worker](/lib/potok_ide/database_backup/worker.ex) on Oban's queue `backup`,
run by the cron plugin at 03:00 UTC ([config.exs](/config/config.exs)).

## Why Potok keeps its own

Production's database is a Managed Postgres **Developer** cluster. Fly keeps
one full backup a day for one day there, and no point-in-time restore; the
Basic plan it replaced kept ten days. Fly's copies are on the cluster's own
machines, under the same organization: they recover a mistake in the data, not
a lost cluster, a wrong drop or a billing mistake. Two weeks of copies in the
files' bucket (Tigris) are what covers those.

## How a copy is made

- `pg_dump` runs inside the app's own machine, so the image needs the client:
  `postgresql-client` in the [Dockerfile](/Dockerfile). The client must be at
  least the server's major version; on Debian trixie it is newer than the
  server (16), which `pg_dump` allows.
- It goes to Postgres directly, never through a pooler: `DIRECT_DATABASE_URL`
  when set, else `DATABASE_URL` with `@pgbouncer.` turned into `@direct.`, the
  same rule [bin/migrate](/rel/overlays/bin/migrate) follows.
- The password goes through the environment (`PGPASSWORD`), not the command
  line, which every process of the machine can read.
- `--no-owner --no-acl`: a copy restored by another role still works.
  `--no-comments`: a comment on an extension needs its owner
  (`COMMENT ON EXTENSION`), and the app's role is not the extensions' owner on
  Managed Postgres — without this the restore stops on the first extension.
- `--compress=9` writes the gzipped plain SQL to a temporary file, which is
  read into memory for the upload and deleted. A database of a few gigabytes
  would want a streaming upload instead.
- The key is `backups/potok-<YYYY-MM-DD>.sql.gz`, and each run deletes the key
  of `keep_days/0` before its own date: no listing is asked for, and a day
  that failed simply leaves no copy behind.

## Putting one back

The database must be empty and of the same major version, with the extensions
the migrations ask for already installed (`postgis`, `citext`, `pg_trgm`): on
Managed Postgres, `fly mpg databases extensions enable <extension> -c <cluster>
-d <database>`.

A dump is **not** `psql < file`. `pg_dump` 16 starts with

```sql
SELECT pg_catalog.set_config('search_path', '', false);
```

and with an empty `search_path` the triggers that compare a group's `area`
(`geometry`) find no `=` operator for it: Postgres reports `operator is not
unique: public.geometry = public.geometry`, because only the two polymorphic
candidates in `pg_catalog` are visible. Restore with that one line filtered
out, in a single transaction so a failure leaves nothing behind, and with the
geometry operators in reach:

```sh
gunzip -c potok-2026-12-11.sql.gz \
  | grep -v search_path \
  | psql -1 -v ON_ERROR_STOP=1 "postgresql://..."
```

(`grep -v search_path` is safe: the dump mentions `search_path` only in that
line. `psql -1` rolls the whole copy back if anything fails.)

Restore as the app's role (`fly-user`), so the objects belong to the role the
migrations later alter: on Managed Postgres `fly-user` runs as `schema_admin`,
and that is who owned them.

## Traps

- **JIT is not in the copy.** `TurnOffJit`/`TurnOffJitForRole` set the cluster,
  not the data, and `schema_migrations` says they already ran. After a restore
  JIT is back on; the app asks for it off on every connection
  (`parameters: [jit: "off"]` in [runtime.exs](/config/runtime.exs)), so only
  direct `psql` work is affected.
- **The plan's ceiling is 5 GB** for data and WAL together, and the bucket's
  copies are billed as stored gigabytes ($0.02/GB a month).
- A copy older than `keep_days/0` is gone: the run deletes it before writing
  today's, so a run that fails twice in a row leaves a two-day hole.
- Nothing here streams WAL, so the newest copy is up to a day old.
