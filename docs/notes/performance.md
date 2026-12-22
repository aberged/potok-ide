# Performance

What the production machine gives the app, where memory and CPU go, the rules that keep one event from becoming work for every viewer, the database behind a pooler, caches, indexes and the cost of app data queries. Numbers come from the load test (the `opterecenje` skill) or a dev database, as said at each.

## The machine

[fly.toml](/fly.toml): one `shared-cpu-1x` machine with 1 GB and 512 MB of swap
(`swap_size_mb`), so past its memory the app slows down instead of being killed
and dropping everyone at once. One vCPU is about 110 active users; production
used under 2% of one core at its busiest minute, with 12 to 69 websocket
sessions a day. The memory stays at 1 GB: the machine sits near 478 MB of the
964 MB the VM sees and peaks at 542 MB, and 512 MB held 300 users only after
the memory work below.

- **A shared CPU is a quota, not a core.** Each shared vCPU gets 5 ms per 80 ms (1/16 of a core) once its burst balance is spent; Fly's `fly_instance_cpu_baseline` (0.25 here) is in CPUs for the whole machine, not per vCPU. The balance (`fly_instance_cpu_balance`, unit 10 ms) holds up to 500 s per vCPU and a deploy drains much of it; it refills over hours. CPU, not memory, decides how many people a machine holds.
- **Capacity:** one shared vCPU held ~110 active users for good; 512 MB held ~300, and 420 once pages hibernate and sweep their transports. A page costs roughly 0.45 MB.
- **Idle footprint** (measured on a 1x/512 MB machine, which shows the VM ~460 MB): an idle BEAM uses ~200 MB physical, `:erlang.memory` ~117 MB of it (code ~53 MB). JIT code is mapped twice, so `VmRSS` counts its ~46 MB twice.
- **Proxy limits:** `hard_limit` 300 / `soft_limit` 250 connections (one websocket per user), under what a vCPU holds, so the proxy sheds load rather than the machine falling behind.
- **`/health`** is answered first in [endpoint.ex](/lib/potok_ide_web/endpoint.ex), with no database; a deploy waits for it and a machine that stops answering gets no traffic. In [prod.exs](/config/prod.exs) `exclude` sits inside `force_ssl` (Plug.SSL's option): next to it, Phoenix never read it.
- `kill_timeout = 20` leaves time for a push job to finish (Oban waits 15 s; Lifeline takes up one that was cut off).
- When reading Fly's machine metrics, filter by `instance`: release-command machines add dozens of series. A single missing sample reads as 0 in `min_over_time`, not as a drained balance.

## Memory per connection

- **Hibernation:** `live_view: [hibernate_after: 2_000]` in [config.exs](/config/config.exs).
- **Transport garbage** ([profile_auth.ex](/lib/potok_ide_web/profile_auth.ex)): the first render passes through the websocket's transport process, whose heap keeps ~1 MB of garbage per connection while idle (~12 KB once collected). Phoenix collects on `:garbage_collect`, sent 2 s after the join (`transport_gc_delay_ms`); the LiveView collects once by a hook. Every later update leaves its encoded frame in the transport too (~110 KB per connection under load), and that process never hibernates, so the page that owns the websocket (not a nested one) checks it every 20 s and collects above 4,096 words (`transport_gc_interval_ms`, `transport_gc_threshold_words`). Off in test.
- **Forms per tab:** Show builds each form when its tab opens and drops it when the viewer leaves without typing (`assign_tab_forms/2`); the edit form is built by `maybe_reload_edit_group_form`. Every page used to keep all of them from mount.
- Bookkeeping that does not change the page (refresh queues, pending unread) lives in `put_private`, so it causes no render.

Measured together (load test, 512 MB → same image with these changes): 420 users held for 5 minutes in 425 MB where the old image ran out of memory in 50 s; at 1 GB the peak went 522 → 379 MB, a websocket 112 → 37 KB, a LiveView 166 → 59 KB.

## No waves

A wave is one event making every viewer reload or recount at once. In a big group, per-viewer work multiplies by everyone online, so events carry what changed and pages update in place.

- `{:child_group_changed, parent_id, %{id, change, public?, inherits?, creator_id}}` (change `:created`, `:updated`, `:deleted`) replaces "the parent changed" for sub-groups; a page reloads only its list, and only when `child_on_list?/2` says the child is on it. A new direct conversation tells only its two members (through membership news), not every page on the root. Test: [child_group_broadcast_test.exs](/test/potok_ide/social/child_group_broadcast_test.exs).
- `{:group_members_changed, group_id, %{changed: [...]}}`, `{:value_reacted, ...}` (carrying the reaction change; a page keeps its viewer's own reactions apart) and `{:group_value_removed, ...}` (pages lower their unread counts in place) replace whole reloads.
- Refreshes that remain are debounced (`live_refresh_debounce_ms`) and spread at random per page: unread 1 s, unread values 5 s, children 1 s, group 2 s, members 1 s.
- **Rule:** every new PubSub message ships with its receiver before (or with) its sender, and every LiveView has a catch-all `handle_info`. An unknown message used to crash the page.
- [query_count_test.exs](/test/potok_ide_web/live/group_live/query_count_test.exs) bounds the queries of a first render (7), the root page (11), a chat page (25) and the access page (26), and proves that a post, a vote, a join request, a new member, a deletion and a reaction reach open pages with no query.

## Read markers

A chat page marks what it shows at most once per 5 s (`read_marker_delay_ms`, 0 in test) and in `terminate/2`; the profile's other pages see the read up to that late. Pages hand markers to [read_markers.ex](/lib/potok_ide/social/read_markers.ex): a `PartitionSupervisor` by profile (so a profile's markers keep their order), flushing every 1 s with one `unnest` upsert and telling the profile's other pages with `broadcast_from` the origin. It stops after the endpoint, so markers pages held at shutdown are written. 300 viewers of one busy group were 60 upserts a second before.

Measured (load test, big group): the 5 s debounce, shipped with the memory and broadcast changes above, took read-marker upserts from 7,353 to 2,390; in the same run app CPU went 17.2 → 11.5% and delivery p95 352 → 149 ms. The batching came in one round with the app-file filter and indexes, the shared action bar and lighter icons; together, on a 4-vCPU profile with 400 users in one group: app-side DB time ~470 → ~100 s, an average app query 22 → 3.7 ms, memory peak ~600 → 549 MiB, joining a group 164 → 112 KB, frames to clients −37%, the database's own CPU unchanged.

Not done on purpose: recounting unread in memory on the profile's other tabs. It must tell reading from joining and leaving across four receivers, and a wrong count costs more than the queries saved.

## Background work and outside limits

What runs outside the BEAM or talks to the outside world is bounded ([application.ex](/lib/potok_ide/application.ex)):

- `PotokIde.Renderers` (one child): ImageMagick drawings (link cards, PNG avatars) one at a time. Its memory, up to 150 MB for a big card, is not the VM's to count or limit. Results are files in `PotokIde.RenderCache` (tmp disk, a week; `dir: false` in test).
- `PotokIde.LinkPreviews.Fetchers` (max 3): a preview reads up to 1 MB of a page; when full, the value goes without its card rather than wait.
- `PotokIde.PushNotifications.Fanout` (max 8): who gets a push is worked out off the caller; when full, the caller runs it, which slows a burst instead of piling it up. Sending is the Oban queue `push` (10 at once): jobs of up to 500 accounts (`DeliverWorker`), which outlive a deploy. Oban runs `testing: :inline` in test. See [native push](native-push.md).
- Request limits: `Plug.Parsers` `length: 100_000` (multipart: headers and in-memory parts 100 kB, each file 8 MB), websocket `max_frame_size: 4_000_000`.
- Passwords: [password.ex](/lib/potok_ide/accounts/password.ex) hashes with `:crypto.pbkdf2_hmac` in the same `$pbkdf2-sha512$` format as pbkdf2_elixir. The library ran every round as an Elixir call, 0.6–1.3 s of CPU per log-in against ~135 ms natively: on a 1/16-core quota, ~20 s against ~2 s.
- The socket falls back to long polling after 10 s (`longPollFallbackMs`) and reconnects with jitter (`reconnectAfterMs`), so a restart does not bring everyone back in the same instant.
- Drawn processes run due steps 4 at a time and park a rate-limited one until it may go (`wake_at`) instead of retrying; see [processes](processes.md).

## Big groups and members

- **Unread is capped** at 100 per group (`Social.unread_cap/0`), shown as "99+": a member who never opens a busy group costs every count at most 100 rows. On dev, a member with 100k unread went 38.6 → 0.17 ms.
- **Joining reads the history:** a member who joins by request or invitation starts with the read marker at the newest chat value, like inherited members.
- **`groups.member_count`** is kept by statement-level triggers on memberships (transition tables), so a header never counts memberships (a group of 10,000 counted 10,000 rows per view), and a thread or inheriting group taking in thousands updates its row once. People only, as the members list shows them; the root keeps 0, so signing up never waits on its row. The sub-groups list fills the virtual `listed_member_count` from it.
- **Threads inherit lazily:** a parent member becomes a thread member (inherited roles plus a read marker) only on opening it, writing in it, having written the root value, or being mentioned (`MemberInheritance.join/3`, `Social.join_thread/2`, `Mentions.reach/1`). Copying every member into every thread multiplied rows and pushes. See [groups](groups.md).
- **Push coalescing:** one push per group until the member has read up to it or 5 minutes passed (`group_memberships.last_push_value_id`, `last_pushed_at`), picked and marked in one `UPDATE … RETURNING`, so two values at once still make one push. Mentions and replies always arrive.
- **Access facts** are cached in a `Cache.Bounded` (`PotokIde.Social.Access.Facts`, 20,000 entries) under a per-group epoch; a change bumps the epoch on every node (`:erpc.multicast`), so stale facts are never read. `profile_ids_with_permission` is one query.

## Caches

- [cache.ex](/lib/potok_ide/cache.ex): one TTL ETS table. Past 50,000 entries a new key is not kept (counters still count): what grows with use belongs in `Cache.Bounded`. `fetch/3` lets one caller compute while others wait, `fetch_with_ttl/2` takes the TTL from the result (the Gmail access token is kept this way until shortly before it expires), `bump/1` serves epochs.
- [cache/bounded.ex](/lib/potok_ide/cache/bounded.ex): two generations of ETS tables, never more than twice `max_entries`; what nobody read for a generation goes. Used for rendered message HTML (5,000) and access facts. No caller waits for another, so two misses both compute.
- `AreaShapes` keeps simplified borders (64 MB, least recently used out); see [map](map.md).
- PubSub runs with `pool_size: 4` so one process does not handle every broadcast; changing it on a running cluster takes two deploys.

## The database

Production is a Fly Managed Postgres **Developer** cluster (`dev-256`): two
`shared-1x` 256 MB nodes with automatic failover, 20 connections, 5 GB of
storage in its $4, one full backup a day kept for a day ([backup](backup.md)
holds Potok's own two weeks). It pauses after 15 minutes with no client and
wakes in 15 to 25 seconds; while the app runs it holds connections, so it stays
awake, and `connect_timeout` is 30 s for the start after an outage. `POOL_SIZE`
is 8: the pool and a release machine of a deploy share the 20.

A larger plan (Basic and up) puts PgBouncer in front, in transaction mode, so
many machines share few server connections; the code keeps to what that mode
allows, so an upgrade would need no change (except the JIT line below).

- `prepare: :unnamed`: the next statement may run on another server connection, so nothing is prepared under a name. `max_lifetime: 540_000..600_000` renews connections, staggered, before the pooler drops them ([runtime.exs](/config/runtime.exs)).
- Migrations hold locks across statements, which transaction mode cannot keep:
  [rel/overlays/bin/migrate](/rel/overlays/bin/migrate) uses `DIRECT_DATABASE_URL`,
  or turns the pooled `@pgbouncer.` host into `@direct.`; with no pooler the URL
  is the same either way.
- Oban's notifier is `Oban.Notifiers.PG` (distributed Erlang): LISTEN/NOTIFY
  does not pass transaction mode.
- **JIT is off**, but no longer through the cluster: a Developer cluster refuses
  `ALTER ROLE` and `ALTER DATABASE` ("MPG system roles cannot be modified"), so
  `TurnOffJit` and `TurnOffJitForRole` cannot set it on such a cluster, and
  `schema_migrations` means they never run there again. Every connection asks
  for it off in its startup packet instead (`parameters: [jit: "off"]` in
  [runtime.exs](/config/runtime.exs)); a pooled plan refuses an unknown startup
  parameter, so that line goes if the app moves behind PgBouncer. Long reads
  also pass `jit: false` to `Repo.with_statement_timeout/3`; JIT compile time
  cost more than it saved on these queries.
- **Waiting for a connection:** `queue_target` 1 s / `queue_interval` 5 s (`DB_QUEUE_TARGET_MS`, `DB_QUEUE_INTERVAL_MS`). The bottleneck is the shared CPU, not the database: with Ecto's 50 ms / 1 s, a wave of 300 people entering one group within a minute gave 240 errors and 480 crashed pages whose retries redid the work; with 1 s / 5 s all got in, slower, with no errors (load test on Fly's CPU baseline).
- `Repo.with_statement_timeout/3` sets `statement_timeout` and `jit` in one `set_config` statement inside a transaction and returns `{:error, :timeout}`. There is no global statement timeout on purpose: it would kill imports and migrations.

## Several nodes

The app is ready to run on several machines, though production runs one: `DNSCluster` with the same `RELEASE_COOKIE` on every node ([env.sh.eex](/rel/env.sh.eex); without it, a rolling deploy splits PubSub, Presence and cache invalidation), limits that protect something outside the machine counted in Postgres (UNLOGGED `rate_limit_counters`, `RateLimit.shared?/1`) while those guarding the machine's own CPU stay in ETS, `RateLimit.once?/1` so one machine runs each periodic job, map tiles shared in the files bucket, and Oban over PG. A three-node setup with a transaction-mode PgBouncer is part of the load test.

## Search and indexes

- **Trigram search** (`pg_trgm`, GIN on `groups.name_folded`, `profiles.username` and shared tag names): `NameSearch.wide_term/1` returns nil below 3 letters, because a shorter term reads the whole table anyway. `potok_fold` is `IMMUTABLE`, so the index serves a parameter. On 204k dev names: a rare term 30 → 0.02 ms, a common one 30 → 15 ms. The extension must be enabled on the database before its migration runs.
- **Calendar windows** skip the past through `group_events.live_until` (see [calendar](calendar.md)).
- **Collection pages:** `values_collection_home_id_index (group_id, collection, id) WHERE alt_description_id IS NULL AND collection IS NOT NULL AND is_data`. The older index gave no id order for `alt_description_id IS NULL`; an old 100k collection's page went 7.5 → 0.06 ms. Without `is_data` in the predicate the planner priced both the same and kept the slow walk.
- **Feed and site order:** `groups_feed_order_index (parent_id, COALESCE(published_at, inserted_at) DESC, id DESC)` for children newest-published first; a 20k section 7–8 → 0.4–0.5 ms. None of its columns change on a post, so the `last_value_at` update stays HOT.
- App file queries are limited to the app's own file groups (`AppFiles`); invitations and requests load members only for direct groups (`with_direct_members`).
- Ten indexes covered by another's prefix, or unused after queries moved to ordering by id, were dropped; `groups_parent_id_index` stays (hot, and groups are rarely written).
- The hourly sweep (`AppFileSweeper`) also slims runs that ended more than 30 days ago (`Processes.slim_ended/1`, status and log kept, failed runs untouched) and deletes expired sign-in tokens.

## App data values

Apps keep data as jsonb in `values` (`is_data`). Benchmarks on Postgres 16 with 1.5M values and app groups of 1k/10k/100k data values (~265 B each):

- **Paging:** every listing pages next to its cursor (`data_value_scan/1` in [social.ex](/lib/potok_ide/social.ex)): `before_id` alone walks back and flips, `after_id` with `order_dir: "desc"` walks forward and flips. All cursor pages < 3 ms at 100k; `total` 31 ms at 100k. A total gives up after 3 s and returns nil (`count_group_data_value_rows/2`). A bad `match` is `invalid_match`.
- **Aggregates** ([value_aggregate.ex](/lib/potok_ide/social/value_aggregate.ex), `aggregateValues`): total, `group_by` (top 50 plus other), up to 5 fields with count/sum/avg/min/max, one statement, 5 s at most. 2–7 ms at 1k, 17–50 ms at 10k, 186–233 ms at 100k for one field, ~480 ms for 5 fields grouped by 300 owners. Counts and sums are limited per viewer (`:app_heavy_read`, 120/min). See [apps](apps.md).
- Creators' names are read after the page in their own query: joined in, a filter matching many rows made Postgres loop over every profile (seconds).

### Traps

- **GIN `jsonb_path_ops` on `data WHERE is_data` was rejected.** An exact rare match went 37 → 0.05 ms, but the planner also picks it where it hurts: a small group with a key common elsewhere 0.3 → 24–27 ms, a common status with `LIMIT 51` 0.09 → 29 ms, the generic plan 0.19 → 56 ms. Do not retry it without a different idea.
- **`OFFSET 0` on each level of the aggregate:** Postgres folds subqueries, so a per-row expression read by count/sum/min/max was evaluated four times (830 → 225 ms with the fence).
- A regex with counted repeats (`{1,30}`) costs about 3× a plain one: check the length first, then a simple regex (`^-?[0-9]+(\.[0-9]+)?$`).
- `@>` gets a fixed selectivity guess (~0.1%), so a common `match` with `ORDER BY id DESC LIMIT 51` can bitmap-scan and sort (~55 ms at 100k) instead of walking back.
- Sorting by a data key is a full scan of the group's values (110–190 ms at 100k), and only a key named `number` sorts numerically.

## Client side

- The hover action bar of messages is one hidden `#value-actions-template` per page; the colocated hook `.ValueActions` copies the buttons a value takes (`data-actions`) on demand, instead of rendering them into every message. Tests use `value_action/2` and `click_value_action/3` from [conn_case.ex](/test/support/conn_case.ex).
- Heroicons in CSS ([heroicons.js](/assets/vendor/heroicons.js)) are data URIs escaped only where a CSS string needs it and used only as masks: `encodeURIComponent` made them a third of the stylesheet.
- The animations of an empty description are WebP at 400 and 640 px with `srcset` (the GIFs they replaced weighed 330–720 KB).

## What the load test taught

Measured with the `opterecenje` skill, always back to back on the same laptop.

- **Bytes sent on a join are not what costs CPU.** Cutting a group join from 180 to 136 KB (short button classes, the shared action bar) gave no measurable server CPU or latency gain. Smaller joins still help phones on mobile data.
- **Spinning schedulers cost burst balance.** `+sbwt none` (and `dcpu`, `dio`) in [vm.args.eex](/rel/vm.args.eex) halved the CPU at 800 users with the same latencies. On a shared CPU the spin is paid like real work.
- **Allocator flags** (`+MHas aobf +MHlmbcs 512`, the same for binaries) leave less free space stranded in carriers: ~100 MB less peak memory at 600 users on 512 MB.
- **`prepare: :unnamed` has a price:** about 2 points of app CPU and ~60% more database CPU at 800 users against named statements, with a group mount 18 → 31 ms. It buys readiness for the pooler's transaction mode.
- **A big group grows with the square of its viewers:** every post renders for everyone online, and posts grow with people. 1,500 users in one group used ~20% of the CPU, 2,000 saturated it.
- **Memory with no owner.** About 150 KB of binary memory per user belongs to no process found (not ports, not `Cache`). The container also sits ~140 MB above `:erlang.memory` (allocator overhead), so bursts near the limit tip it over.

## Metrics

[metrics.ex](/lib/potok_ide/metrics.ex) and [telemetry.ex](/lib/potok_ide_web/telemetry.ex) keep Phoenix, Ecto (queue and query time), VM and app numbers (presences, PubSub subscriptions, named mailboxes, the push queue, cache size, process lag) in a Peep worker, served on a private port (`METRICS_PORT`, 9091, `[metrics]` in fly.toml) that no outside address reaches.
