---
name: opterecenje
description: Measure how many users a build holds with the stress test in load_test/ (the production release in Docker at Fly's machine size, virtual users over the real LiveView websocket), and compare two builds fairly. Use when a change may cost memory or CPU per user, when asked how many users a machine holds, or before and after a performance fix. Triggers — "opterećenje", "load test", "stress test", "koliko korisnika", "kapacitet", "A/B", "run.sh", "loadgen", "--dump-joins", "--queue".
---

# Measuring load

Everything about running it is in [load_test/README.md](load_test/README.md):
the files, the profiles (`fly`, `throttled`, `fly4`, `throttled4`, `big`,
`cluster`), the scenarios, the options, A/B of two builds, an old build on an
older schema, and seeds older than 14 days. Read it first. This is the order of
work and what earlier runs taught about measuring. What they taught about the
app itself is in [docs/notes/performance.md](docs/notes/performance.md).

## 1. Before a run

- Ask before heavy runs while the machine is in use. Check free memory first: a
  run of several thousand users, or five cluster runs in a row, has taken Docker
  down mid-run, and with it every other container on the machine.
- `run.sh` does not build. Run `docker compose build app` after code changes.
- Run from Git Bash with `MSYS_NO_PATHCONV=1` where the README says so, because
  Git Bash rewrites `/app/...` paths.

## 2. A/B two builds

- **Only back to back.** The same build held 284 users one night and 111 the
  next morning on the same laptop. Numbers from different sessions do not
  compare. Build the old commit from a worktree, tag the images, and run them
  in pairs (ABAB when it matters), with the same options.
- Prefer loads below the breaking point. Past saturation a Fly-size run is
  chaotic and the first burst decides it. Below it, latency and CPU compare
  cleanly.
- A failure wave in only one run of a pair, with the database stalling on IO,
  usually means the laptop was paging. Look at free memory and rerun the pair.

## 3. Reading a run

- `server.jsonl` (sampler), `loadgen.jsonl` and `summary.json` per run in
  `results/<run>/`. Line them up by the number of users online.
- The laptop is 1.1-1.4× faster than Fly's CPU, so CPU numbers read low for
  production.
- `--dump-joins` saves each page's first join reply. Split it by element id and
  attribute to see what a page sends on every join.

Traps in measuring:

- An `rpc` into the container adds 30-40 MB to its cgroup. Near the memory
  limit it can cause the OOM it is measuring.
- `profile_requests.exs` distorts a run heavily (12 errors became 637 under
  profiling). Use it to see where time goes, never for before/after numbers.
- `msacc` of the normal schedulers barely moves between builds that differ by a
  few CPU points, so it cannot find such costs. Compare the app's average CPU in
  back-to-back holds.
- A BEAM in a 1-CPU container sees all host CPUs. The profiles pin schedulers
  (`+S 1:1 +SDcpu 1:1`), and utilization is averaged over online schedulers only.
- The load is far from linear when everyone is in one group: renders per post
  times posts grow with the square of the users. Scenario `biggroup` measures
  that; `mix` does not.
- The release has no `:tools` (no tprof, eprof). Use the scripts in `load_test/`.
- The app migrates only the database it runs on. The first run on the other
  scale applies new migrations, and an old build may then refuse the schema
  (see the README's copy of the database for old builds).
- `check_origin` compares the page's host with `PHX_HOST` (`localhost` in the
  compose file). A browser check of the release must open it on that host.
