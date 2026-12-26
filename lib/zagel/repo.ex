defmodule Zagel.Repo do
  @moduledoc """
  Ecto Postgres repository for the library's durable state — devices,
  sessions, prekeys, identity keys, sender keys, app state, contacts.

  See `priv/repo/migrations/` for schema and `Zagel.Store.Schemas.*` for
  resource definitions.
  """

  use Ecto.Repo,
    otp_app: :zagel,
    adapter: Ecto.Adapters.Postgres

  # The parameters are private keys: the SQL log stays off unless the config turns it on.
  @impl true
  def init(_type, config), do: {:ok, Keyword.put_new(config, :log, false)}
end
