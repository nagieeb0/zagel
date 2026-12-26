ExUnit.start(exclude: [:integration, :external])

# Ecto sandbox is set up at the per-test level via Zagel.DataCase.
if Code.ensure_loaded?(Zagel.Repo) and Process.whereis(Zagel.Repo) do
  Ecto.Adapters.SQL.Sandbox.mode(Zagel.Repo, :manual)
end
