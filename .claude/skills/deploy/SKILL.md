---
name: deploy
description: Ship a commit of Potok to production on Fly (app `potok-ide`, potok.rs) and check that it is live - what to look at first, testing and pushing, the exact deploy command from a clean worktree, reading the build log, confirming the release, running something inside it, when a change needs two deploys, and stepping back. Use for "cpd", before any claim about what is or is not live, when a deploy failed, or when a migration has to reach production. Triggers — "deploy", "fly deploy", "cpd", "release", "fly releases", "fly logs", "fly status", "rpc", "rollback", "VULNERABLE", "migracija na produkciji", "produkcija".
---

# Deploying Potok

Production is the Fly app `potok-ide` at potok.rs, deployed by hand.
[fly-deploy.yml](.github/workflows/fly-deploy.yml) fires only on a push to
`main`, which this repository does not have: pushing `dev` deploys nothing.
"cpd" means commit, push, deploy.

**Ask first.** A production deploy, a change to the app's secrets or the
database's extensions, any command on the machine (`fly ssh`, reads included)
and creating a repository need the owner's explicit go-ahead ("cpd" is one for
the deploy and the pushes it implies). Ask; never work around it.

## 1. Look at what is live

```sh
git fetch && git log --oneline origin/dev -5   # each repository touched
fly releases -a potok-ide            # newest first: version, status, time, who
```

Others push and deploy too. Compare commit times with release times: what you
came to ship may be live already, and commits on `dev` that are not live and
not yours ship with yours (say so and ask). The image holds only `mix.exs`,
`mix.lock`, `config/`, `priv/`, `lib/`, `assets/` and `rel/`
([Dockerfile](Dockerfile)): a change elsewhere is pushed, not deployed.

## 2. Test the tree you ship

`mix precommit` on exactly that tree, read in full (`| tail` hides which test
failed). A test that fails under load and passes alone (`mix test --failed`) is
a load flake: name it. Its `format` step rewrites files, so commit after it; if
anything else changed since, run it again.

## 3. Push, then take a clean worktree

The commit that ships raises `mix.exs`'s `version` by the patch number
(`0.1.0` → `0.1.1`): it is what Settings → Account and `/nadzor` show
(`PotokIde.Version.vsn/0`), and two releases must not carry the same number.

```sh
git push origin dev                  # what is live is always on GitHub
git -c core.autocrlf=false worktree add --detach <dir> <commit>
```

Push each other repository in a command of its own. `fly deploy` uploads the
directory as it is, minus [.dockerignore](.dockerignore): uncommitted edits,
untracked files, files written during the upload (an Android build writing into
`assets/` broke one). A worktree pins the commit while others keep working. To
test in it: `MIX_DEPS_PATH=<main checkout>/deps mix precommit` (no second deps
fetch), with `MIX_TEST_PARTITION=_deploy` if another run shares the test database.

## 4. Deploy

```sh
fly deploy --remote-only -a potok-ide <dir>
```

Bare, in exactly this shape: no `cd <dir> &&` before, no `| tail` or `2>&1`
after. Permission rules match the text, and a pipe hides fly's exit code and
cuts the log. Run it in the background and read the whole output file.

The remote builder builds the image. `release_command = '/app/bin/migrate'`
([fly.toml](fly.toml)) runs on a temporary machine of it while the old version
serves: [migrate](rel/overlays/bin/migrate) points `DATABASE_URL` past
PgBouncer (`DIRECT_DATABASE_URL`, else `@pgbouncer.` → `@direct.`) and runs
`bin/potok_ide eval PotokIde.Release.migrate`. If it fails, the deploy stops
and production stays as it was. Then the machine is replaced and Fly waits for
`/health`, which `PotokIdeWeb.Endpoint` answers first, without the database.

## 5. Read the log

- **`VULNERABLE`**: Hex advisories from `mix deps.get` in the build. If that
  step shows `CACHED` (`mix.exs`, `mix.lock`, `assets/package*.json`
  unchanged), nothing prints: an empty search proves nothing. A local
  `mix deps.get` lists fewer: trust the build. For a new one, take the fixed
  version from `https://api.osv.dev/v1/vulns/<id>` (`mix hex.outdated` may show
  only a newer major line), report it, update in a change of its own.
- **Migrations**: in the release machine's lines, or later
  `fly logs -a potok-ide --machine <release machine id> --no-tail`.
- **Restart**: on a single machine, seconds of "instance refused connection" and
  maybe one failed health check before "Running PotokIdeWeb.Endpoint": expected.

## 6. Confirm

`fly releases` shows the new version complete, `fly status -a potok-ide` that
version with checks passing. Then, as a guest, `https://potok.rs/health` and a
string the change put in a page, the digested `app.js` or the CSS (best: one
that failed before the deploy). The new `mix.exs` number is the string to look
for first: it shows on `/nadzor` (Health, per machine) and in
`/accounts/settings` under Account. Never write to production to test: it is
real data. Last, `git worktree remove --force <dir>` (`git worktree prune` if a
locked file stops it).

## Running something in the release

```sh
fly ssh console -a potok-ide -C "/app/bin/potok_ide rpc IO.puts(node())"
```

`rpc` runs in the live node; `eval` starts a separate one with nothing started,
as `bin/migrate` and `PotokIde.Release.history_triggers(:off | :on)` do (the
latter for a history trigger that blocks writes; what changes meanwhile is lost
from the history). `-C` runs no shell: `sh -c '...'` for `$VARS`. Keep the
expression free of spaces and quotes; send anything longer as base64, which
survives PowerShell too: `rpc Code.eval_string(Base.decode64!(~s(<base64>)))`.
Each needs the go-ahead; often the owner runs it. Prefer checks from outside.

## Two deploys for a value the old code cannot read

The old code serves while the migration runs, after a rollback, and (with more
machines) beside the new code. It raises `ArgumentError` on loading a value its
`Ecto.Enum` does not know: a new permission in `GroupRole.allowed`/`denied`, a
new `Group.preset`, any enum value a migration or the new code writes.

1. **Deploy 1**: the schema accepts the value and nothing writes it, e.g. the
   fields take `values: @permissions ++ [:new_one]` while `@permissions` stays.
2. **Deploy 2**: the migration that writes it and the feature that offers it;
   fold the lists into one.

`AddLocationToGroups` says the same for a preset. A new `Phoenix.PubSub`
`pool_size` on a running cluster also takes two
([application.ex](lib/potok_ide/application.ex)).

## Before the deploy: what a migration needs

- **A new Postgres extension**: enable it on the Managed Postgres cluster first,
  in schema `public` with the others (`fly mpg databases extensions enable
  <extension> -c <cluster id> -d <database>`); the migration then finds it.
- **Database settings**: the app's role does not own the database, so
  `ALTER DATABASE ... SET` fails; `ALTER ROLE CURRENT_USER SET` works
  (`TurnOffJitForRole`).
- **A new secret the code reads** (names in [runtime.exs](config/runtime.exs),
  `RELEASE_COOKIE` in [env.sh.eex](rel/env.sh.eex)): `fly secrets set --stage`
  before the deploy, so the machine restarts once.

## Rollback

Prefer a fix going forward. `fly releases -a potok-ide --image` lists the
images; `fly deploy -a potok-ide --image <ref>` from a checkout of that commit
puts one back. Newer migrations stay, so the old code must read what they
wrote. `PotokIde.Release.rollback(PotokIde.Repo, <version>)` through `eval`,
with `DATABASE_URL` set as `bin/migrate` sets it, undoes migrations.

## Traps

- **Which database.** `fly mpg attach <cluster> -a potok-ide` sets `DATABASE_URL`
  to the cluster's default database, `fly-db`. A cluster whose data was copied
  into another database comes up empty: check `fly mpg connect <id> -d <db> -c
  'select count(*) from groups'` before attaching, and set `DATABASE_URL` by
  hand if the data is elsewhere.
- **The Developer plan's ceiling.** Production's cluster is on it: 20
  connections (`POOL_SIZE` 8, which the pool and a release machine share), no
  PgBouncer, a pause after 15 minutes with no client and a wake of 15 to 25
  seconds (`connect_timeout` 30 s), 5 GB of storage for data and WAL together,
  and one backup a day kept a day — the app keeps its own, see
  [docs/notes/backup.md](docs/notes/backup.md). `ALTER ROLE`/`ALTER DATABASE`
  are refused there ("MPG system roles cannot be modified").
- **Line endings.** With `core.autocrlf=true`, a CRLF `rel/overlays/bin/migrate`
  has a `#!/bin/sh\r` shebang: "/app/bin/migrate: No such file or directory",
  deploy aborted. [.gitattributes](.gitattributes) (`* text=auto eol=lf`)
  prevents it, keep it; `-c core.autocrlf=false` is the second guard.
- **Never `--skip-release-command`** past a release error: `/health` does not
  touch the database, so a machine without one still passes.
- **Failures before the app is touched**: run the same command again. "server
  login has been failing, cached error: server DNS lookup failed" at the release
  command is the pooler: retry in a few minutes. "failed_precondition: machine
  still active, refusing to start": at once. The builder timing out on the build
  context (`wsarecv ... failed to respond`): retry (`--depot=false` may be
  refused). "your flyctl session has expired": the owner runs `fly auth login`.
- **PowerShell**: `fly releases | Select-Object -First N` exits 255, output fine.
- **Memory graphs lag** after a resize; `/proc/meminfo` on the machine is right.
- **Minified bundles**: `app.js` keeps property, method and event-name strings,
  not local names; a colocated hook's constants are inlined (search the
  expression); server events (`phx-click`) are only in the HTML. The CSS drops
  spaces in media queries (`pointer:coarse`), rewrites ranges (`width < 40rem`
  → `not all and (min-width:40rem)`), keeps escapes (`grep -F '.max-sm\:pt-5{'`).
- **Languages**: English only with `?locale=en` (`PotokIdeWeb.Locale` ignores an
  English `Accept-Language`); Cyrillic with `?locale=sr_Cyrl`.
- **From Windows**: fetch with curl, not Python's `urllib` (certificate store);
  a Git Bash `mktemp -d` path is invisible to Windows curl.
