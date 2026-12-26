import Config

# The Ecto repo is not started by the application in tests by default. Tests
# that need the database opt in via `use Zagel.DataCase` and the Phase 6
# migrations are present. This keeps the bootstrap test run silent.
config :zagel,
  start_repo?: false,
  store: Zagel.Store.Postgres,
  signal_store: Zagel.Signal.Store.Postgres

config :zagel, Zagel.Repo,
  username: System.get_env("POSTGRES_USER", "postgres"),
  password: System.get_env("POSTGRES_PASSWORD", "postgres"),
  hostname: System.get_env("POSTGRES_HOST", "localhost"),
  database: "zagel_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

config :logger, level: :warning

# A stream:error 500 / failure 405 would otherwise scrape web.whatsapp.com mid-suite.
config :zagel, refresh_version_on_outdated?: false
