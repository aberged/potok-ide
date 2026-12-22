# Operators and security

Limits on what anyone can repeat, how the client's IP is known behind Fly's proxy, and the costs page that estimates what Potok costs on Fly and keeps the invoices operators copy. Operators themselves are the confirmed accounts whose addresses are in `OPERATOR_EMAILS` (`PotokIde.Operators.operator?/1`).

## Rate limits

[rate_limit.ex](/lib/potok_ide/rate_limit.ex): attempts counted in fixed windows, for what anyone can repeat without being a member of anything (password log-ins, sign-in links, emails to a typed address) and for what scans many values and can be asked again and again (an app's counts and sums, message search, map views). Members' chat and ordinary LiveView events are not limited. Every limit and its reason is in `@limits`; read the numbers there.

- **Two stores, by what the limit protects.** A limit that keeps something outside the machine safe (an inbox, a group's followers, OpenStreetMap, what an app writes, a process's steps) is counted in Postgres, `rate_limit_counters`, for all machines together, in windows by the wall clock. The key is a SHA-256 of `{name, id}`, so the table keeps no address or IP; `prune/0` deletes ended windows from the hourly sweep. A limit that guards the machine's own processor (reads, searches, map views, tiles) counts in `PotokIde.Cache`'s ETS table, each machine for itself (`@shared` lists the first kind).
- `hit/2` counts an attempt; `check/2` refuses a full window without counting, for limits that count only failures (`password_email`). `once?/1` is a shared limit of one: the first machine in a window does a periodic job and the others leave it. `ip_key/1` counts an IPv6 client by its /64, which one home or phone gets whole.
- A refusal logs `rate limited: <name>` and shows `PotokIdeWeb.RateLimited.message/1`.
- **No global ceiling on all emails:** it would stop sign-ins for everyone, just as an attack would.
- New paths that send email or check a password go through `RateLimit`. The ETS sentence on `/stack` (`StackCopy`) says which counters live where: keep it true.
- Test pushes (`POST /accounts/push-subscriptions/test`) are limited per account by `:push_test`; they make the server send an outbound request to a saved endpoint.

### Tokens in an address

- A sign-in link (`/accounts/log-in/<token>`) and an account-deletion link (`/brisanje-naloga/<token>`) carry their token in the path, so they live in the browser's history.
  The log-in scope answers `cache-control: no-store` (the `:no_store` plug in [router.ex](/lib/potok_ide_web/router.ex)), the deletion page sets it itself
  ([account_deletion_controller.ex](/lib/potok_ide_web/controllers/account_deletion_controller.ex)), and [PotokIdeWeb.RequestLogger](/lib/potok_ide_web/request_logger.ex) keeps those
  requests out of the dashboard's request log, which an operator may turn on. The deletion token is good for an hour, and a sign-in link for 15 minutes: an invitation
  (`context` "invite", only for an account that never logged in) is the one that lasts 7 days, and only while the account stays unconfirmed.
- Moving a token out of the path (a fragment read by a hook, or a POST) would take it out of history too; until then, do not log paths without this plug in front of them.

### Dependencies

- The floors in [mix.exs](/mix.exs) are security floors: `phoenix ~> 1.8.19` (CVE-2026-121807, socket message decoding), `phoenix_live_view ~> 1.1.36` (CVE-2026-134907,
  CVE-2026-144882), `plug ~> 1.21` (CVE-2026-155471, an upload directory every local user could read; CVE-2026-120287), `mint ~> 1.12.1` (CVE-2026-144982, a skipped TLS hostname check, and CVE-2026-134902, CVE-2026-142018,
  CVE-2026-143856), `postgrex ~> 0.23.1` (CVE-2026-139965), `db_connection ~> 2.10.3` (CVE-2026-133555, code execution through a forged stream),
  `mail ~> 0.5.3` (CVE-2026-150248, a line break in a subject, an address or a header name adding a header of its own), `html_sanitize_ex ~> 1.5.6` (its CSS scrubber had bypasses until 1.5.4).
  `mix potok.deps_audit` asks OSV for every package in `mix.lock` and fails on an advisory
  the lock does not answer; it runs in [security.yml](/.github/workflows/security.yml) on every push and every week, and [dependabot.yml](/.github/dependabot.yml)
  raises the pull requests. `mix precommit` stays offline and does not run the audit.
- **Do not go back to `mix_audit`/`mix deps.audit`**: it reads `mirego/elixir-security-advisories`, archived in 2023, and reported Potok clean while `mint 1.11.0`
  carried a critical one. The build's own `mix deps.get` prints the same advisories from Hex but exits zero, so the deploy log is read as well (`VULNERABLE`, below).
- **`earmark` is accepted, not fixed**: every 1.4 release is in CVE-2026-48591's range and 1.5 is retired, so `mix potok.deps_audit` names it and passes. What stands
  instead is `RichContentScrubber`: every Earmark rendering of member text goes through it, and its attributes are an allow-list. A new path that renders Markdown
  without the scrubber would make the accepted advisory a real one.
- The sanitizer and Earmark are the only things between member HTML and the page — and the phone app loads that page in a WebView with native plugins — so a change to
  either of them is a security change, not an upgrade.

### Web Push endpoints

[web_push.ex](/lib/potok_ide/push_notifications/web_push.ex) accepts only `https` on the default port, without user info, and [endpoint.ex](/lib/potok_ide/push_notifications/endpoint.ex) checks the resolved address, pins the connection to it, refuses redirects and bounds headers and body. The endpoint is saved input and must never be passed straight to `Req`: that would be SSRF to loopback, a private network or cloud metadata. Validate again before every send, not only when the subscription is saved, because DNS can change. The same adapter carries FCM's calls (`:json` or `:form` with a bearer `:auth`), whose URLs come from the Firebase credentials: every push leaves the server through one bounded, pinned request.

Any other outbound request needs the same first step, `LinkPreviews.HTTP.public_url?/1`: it refuses a host that resolves to a private, shared, link-local or IPv6 unique-local address, and the request itself must not follow redirects blindly. [word_press.ex](/lib/potok_ide/social/site_import/word_press.ex) asks `public_url?/1` and follows a site's redirect itself, hop by hop, checking each one; it is run by `bin/potok_ide rpc` today, and that stays true if it ever takes an address from a member.

### The client's IP

- `PotokIdeWeb.ClientIp` puts the client's IP in `conn.remote_ip` from the header named by `config :potok_ide, :client_ip_header`, which runtime.exs sets to `fly-client-ip` only when `FLY_APP_NAME` is set. Anywhere else a client could send the header itself, so it is not read. The plug reads the config on every call, as endpoint plugs are initialized at compile time, before runtime.exs.
- Fly's proxy overwrites a `Fly-Client-IP` the client sends, so the header can be trusted there.
- The sign-in link form is a plain POST to `AccountSessionController.magic_link/2`, not a LiveView event: a LiveView socket cannot see `Fly-Client-IP` (`:x_headers` collects only `x-*`).

### Traps

- `ConnCase.build_conn/0` gives each test its own `remote_ip`; otherwise per-IP limits add up across the suite.
- Trying a limit against production locks your own IP out of that action until the window ends (up to an hour for sign-in links).
- Inviting by email used to open an account and send the mail before checking `invite_members`; `Social.invitation_refusal/2` now runs first. Keep refusals ahead of any side effect.

## The version the pages show

[version.ex](/lib/potok_ide/version.ex) reads the number from `mix.exs` (`Application.spec(:potok_ide, :vsn)`) and, on Fly, the deployment tag from `FLY_IMAGE_REF` (`deployment-01J…`, the same variable `rel/env.sh.eex` takes for `RELEASE_NODE`). The number is raised in the commit that ships — the patch number per deploy (`0.1.0` → `0.1.1`) — and shown in Settings → Account (`#settings-version`) and on `/nadzor` → Health, per machine (`Health.node_info/0`), where a rolling deploy puts old and new machines side by side.

- **No commit in the image:** a deploy runs from a git worktree, where `.git` is a file pointing out of the directory sent to the build, and `.dockerignore` sends only `.git/HEAD` and `.git/refs` — the Phoenix template's trick does not work there. A commit would take a `GIT_SHA` build arg.
- A machine still on older code during a rolling deploy answers without `version` and `deploy`; the health card skips those rows (`node[:version]`) instead of failing.

## Hosting costs

[hosting_costs.ex](/lib/potok_ide/hosting_costs.ex) with `Sampler`, `Fly`, `Prices`, `CostHour` and `Invoice` in [hosting_costs/](/lib/potok_ide/hosting_costs/prices.ex); the page `/troskovi` ([hosting_cost_controller.ex](/lib/potok_ide_web/controllers/hosting_cost_controller.ex), `Layouts.guest`).

- **Who sees it:** signed-in accounts. `GET /troskovi` is in the `require_authenticated_account` scope (a guest logs in and comes back to it); `/costs` is a public redirect there. The drawer link shows only with `@current_scope`, and `/stack` shows its costs card only to accounts. `POST /troskovi/racuni` saves an invoice for operators; anyone else gets 404.
- **Why an estimate:** Fly has no API for bills (its GraphQL `App.usage` returns nothing, `Organization` only a billing status and credit balance, flyctl nothing), and its Prometheus keeps only about ten days. So Potok writes what each hour cost by the price list, and operators copy the real invoice; the page shows both per month.

### The estimate

- `HostingCosts.Sampler` runs every 15 minutes and once at start (so a deploy's hour is not lost), only where `HostingCosts.estimating?/0` (a token and apps). It runs on every node; the first in a quarter hour asks Fly (`RateLimit.once?(:hosting_costs_sample)`). Rows per (hour, category, item) are replaced, never added twice.
- **Categories** (`CostHour.categories/0`): `machines`, `postgres`, `storage`, `bandwidth`, `ips`. Sources: the Machines API (sizes and states of the machines of `FLY_COSTS_APPS`), `fly_edge_data_out` by region, the GraphQL count of dedicated `v4` addresses, `pg_database_size`, and `sum(value_attachments.byte_size)` (an app's files are attachments too).
- The current hour is written again on every pass, and the hour before once more for the bytes sent, which Fly's metrics have in full only after the hour.
- **Missing hours** are filled back to the start of the month and at least 72 hours, each category on its own (a failed source is asked again next time without touching the others): machines from Fly's metrics per hour (`query_range` with `step: 3600`; `count_over_time(fly_instance_up)` per instance, against the most samples any machine gave that hour, is the fraction of the hour it ran; `fly_instance_memory_mem_total` rounded up to 256 MB is its memory, the count of `fly_instance_cpu{mode="idle"}` its CPUs, and `fly_instance_cpu_baseline` tells shared from performance); bytes sent by range; storage from `value_attachments.inserted_at`. Hours older than the metrics take the earliest machine they know. Such rows say so in `detail` (`"filled"`, `"assumed"`).
- **The projection** (`overview_at/1`): the month so far plus, for each category, its rate in the last full hour (the bytes sent: their average over the last week) times every hour of the month without a row of that category. So the first month heads for a whole month's sum too, and the per-category projections (`projected_by_category`) add up to the total.
- **Prices** (`HostingCosts.Prices`, formula in its moduledoc): defaults copied from docs.fly.io/about/pricing on `checked_on`, which the page shows; `config :potok_ide, PotokIde.HostingCosts, prices: [...]` overrides any key. The price table on that page is drawn by JavaScript, so a fetch shows no numbers: look for `PRICE_PER_VCPU_SECOND` in the raw HTML. Tigris's free 5 GB are not assumed.
- **The plan is the cluster's, not the app's**: `FLY_COSTS_POSTGRES_PLAN` names it, and production's is the Developer plan (`dev-256`, $4 a month). Its price holds the storage, so `Prices.postgres_storage_included?/1` keeps the estimate from charging those gigabytes a second time; any other plan gets a `data` row by `pg_database_size`. The Developer plan's own backup ([backup](backup.md)) is made by the app, not read here.
- Configuration read by runtime.exs: `FLY_COSTS_TOKEN` (a read-only token, sent as `FlyV1 …` to Machines, Prometheus and GraphQL), `FLY_COSTS_APPS` (defaults to `FLY_APP_NAME`), `FLY_COSTS_ORG`, `FLY_COSTS_POSTGRES_PLAN`.
- The overview is cached for 10 minutes in `PotokIde.Cache` and forgotten when an invoice is saved. An invoice with an empty amount is removed.
- On the domain map the two tables have an area of their own, `hosting`, in a warm gray (`--dm-hosting`), because the existing hues leave no colour-blind-safe tenth.
- **Never put a rate word beside a sum:** a "per second" subtitle next to a month's sum read as dollars per second. Each row says what it will reach by the end of the month.

### Traps

- PromQL strings take no `\-`, so app names are filtered to `[a-z0-9-]` (`selector/1` in `HostingCosts.Fly`) rather than `Regex.escape`d.
- `sum(byte_size)` comes back as a Decimal: cast it with `type(..., :integer)`.
- `ConnCase` sessions are in `en`.
- `mix potok.sr_cyrl` keeps Fly.io, Fly, Tigris, Postgres, Managed Postgres, IPv4/IPv6 and USD in Latin (`@kept`); a new brand word may need adding, and a word like "dashboard" would come out in Cyrillic.
- Compared with Fly's own dashboard the estimate ran a few percent low: the copied invoice is what counts.
