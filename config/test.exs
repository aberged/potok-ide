import Config

# Only in tests, remove the complexity from the password hashing algorithm
config :pbkdf2_elixir, :rounds, 1

# Deliver push notifications inline so tests can assert on the requests.
config :potok_ide, async_notifications: false

# Jobs run where they are inserted, so a test sees a push right after the
# call that sent it.
config :potok_ide, Oban, testing: :inline

# Apply group refresh broadcasts inline so LiveView tests stay synchronous.
config :potok_ide, live_refresh_debounce_ms: 0

# A chat page writes its read marker as each value arrives.
config :potok_ide, read_marker_delay_ms: 0

# An app's page gets back the writes it spent only after an hour, not one
# every third of a second, so a test that runs into the limit meets it at
# the same write however slow the machine is.
config :potok_ide, app_write_window_ms: :timer.hours(1)
# The tokens of an app's live room fill up as slowly, so a test meets the limit.
config :potok_ide, app_live_window_ms: :timer.hours(1)

# A guest's app asks on every call whether guests still read the description.
config :potok_ide, guest_recheck_ms: 0

# The LiveViewTest client stands in for the websocket process and does not
# take `:garbage_collect` (this also leaves the LiveView's own collection off).
config :potok_ide, transport_gc_delay_ms: nil

# LiveViewTest does not look into portals, so what a page would move to the
# body (the process editor) stays where it is drawn; help_shots moves it.
config :potok_ide, portals: false

# Link previews are fetched inline, uncached, from `Req.Test` stubs; test
# hosts resolve to a public documentation address without the network.
config :potok_ide, PotokIde.LinkPreviews,
  async: false,
  cache_ttl: 0,
  req_options: [plug: {Req.Test, PotokIde.LinkPreviews}],
  resolver: &PotokIde.LinkPreviewsTestResolver.resolve/1

# Drawn pictures stay in memory in tests, not in a shared folder on disk.
config :potok_ide, PotokIde.RenderCache, dir: false

# Another site imported into a Sajt answers from a `Req.Test` stub.
config :potok_ide, PotokIde.Social.SiteImport.WordPress,
  req_options: [plug: {Req.Test, PotokIde.Social.SiteImport.WordPress}, retry: false]

# Map tiles come from a `Req.Test` stub and stay in memory.
config :potok_ide, PotokIde.MapTiles,
  cache_dir: false,
  req_options: [plug: {Req.Test, PotokIde.MapTiles}]

# Fly is a `Req.Test` stub, and tests estimate by calling
# `HostingCosts.sample/1`; the page reads the database every time.
config :potok_ide, PotokIde.HostingCosts,
  token: "test-token",
  apps: ["potok-test"],
  postgres_plan: "basic",
  cache_ttl: 0,
  req_options: [plug: {Req.Test, PotokIde.HostingCosts.Fly}]

config :potok_ide, PotokIde.HostingCosts.Sampler, enabled: false

config :potok_ide, :operator_emails, ["operator@example.com"]

# Tests send event reminders by calling `Events.send_due_reminders/1`.
config :potok_ide, PotokIde.Events.ReminderScheduler, enabled: false

# Tests close polls and send their reminders by calling `Polls.Deadlines`.
config :potok_ide, PotokIde.Polls.Scheduler, enabled: false
config :potok_ide, PotokIde.Processes.Scheduler, enabled: false

# Tests send scheduled messages by calling `ScheduledValues.run_due/1`.
config :potok_ide, PotokIde.Social.ScheduledValues.Scheduler, enabled: false

# Tests publish scheduled drafts by calling `ScheduledPublications.run_due/1`.
config :potok_ide, PotokIde.Social.ScheduledPublications.Scheduler, enabled: false

# The lateness of processes is a query, which a poller would run against the
# sandbox while the suite starts; tests call `PotokIde.Metrics` themselves.
config :potok_ide, PotokIdeWeb.Telemetry, process_lag: false

# Apps' unclaimed files are swept by hand in tests, and scores computed
# again inline, so tests can assert on them.
config :potok_ide, PotokIde.Social.AppFileSweeper, enabled: false
config :potok_ide, async_app_data: false

# Attached files on disk, deleted inline so tests can assert they are gone.
config :potok_ide, async_storage_cleanup: false

# A group deleted with its sub-groups goes in the page's own process, which
# reaches the sandbox, rather than in a task of its own.
config :potok_ide, async_group_deletion: false

config :potok_ide, PotokIde.Storage,
  adapter: PotokIde.Storage.Local,
  root:
    Path.join(
      System.tmp_dir!(),
      "potok_ide_test_uploads#{System.get_env("MIX_TEST_PARTITION")}"
    )

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :potok_ide, PotokIde.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  port: String.to_integer(System.get_env("PGPORT") || "5432"),
  database: "potok_ide_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2,
  # A test, the pages it opens and their preloads, which Ecto runs in tasks
  # of their own, take turns on the one connection the sandbox gives the
  # test. The sandbox drops a turn that waits more than twice this, 100 ms
  # by default, which a busy machine reaches and production, with a pool,
  # never meets this way.
  queue_target: 5_000

# `HISTORY_STRICT=1 mix test` fails every write the history follows that says
# neither who made it nor why (`PotokIde.History.signed/2`).
if System.get_env("HISTORY_STRICT") do
  config :potok_ide, PotokIde.Repo, parameters: ["potok.history_strict": "on"]
end

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :potok_ide, PotokIdeWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "zfQCNc40OqilrO9AZGTwQcC71JWVulJcZ2U2Jv3I0Ji/EkYtOW6Y+J8THc9RLTYu",
  server: false

# In test we don't send emails
config :potok_ide, PotokIde.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true,
  colocated_js: [disable_symlink_warning: true]

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true
