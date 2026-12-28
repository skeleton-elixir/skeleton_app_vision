import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :app, App.Repo,
  database: Path.expand("../db/app_test#{System.get_env("MIX_TEST_PARTITION")}.db", __DIR__),
  pool: Ecto.Adapters.SQL.Sandbox,
  journal_mode: :wal,
  busy_timeout: 5_000,
  pool_size: 5

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :app, AppWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "cQkCYqk2TERosQIxtZzROwsNwu7iGru3gnfk6BdJHQUMNaktTU7LRN4dzx9OJw2Z",
  server: false

# In test we don't send emails
config :app, App.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

# Starts the MCP server in tests (without real HTTP, Anubis does not start on its own)
config :app, :mcp_start, true

# Webhook alerts: synchronous and through Req.Test in tests; no periodic watcher.
config :app, :stale_watcher, false
config :app, :advisories, enabled: false
config :app, :osv_req_options, plug: {Req.Test, App.Advisories.OSV}, retry: false
config :app, :notify_async, false
config :app, :notify_req_options, plug: {Req.Test, App.Notifier}

# The whole suite comes from the same IP: high limits; the rate-limit tests swap in low values.
config :app, :rate_limits, %{
  {:ingest, :ip} => 100_000,
  {:ingest, :token} => 100_000,
  {:mcp, :ip} => 100_000,
  {:mcp, :token} => 100_000,
  {:oauth, :ip} => 100_000,
  {:login, :ip} => 100_000
}
