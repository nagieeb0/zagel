defmodule Zagel.Legacy do
  @moduledoc """
  Reads records written by `whatsmeow_ex`, this library's name before the first Hex release.

  Signal sessions, sender keys, devices and sent messages are stored as Elixir structs, so the
  module name is inside the bytes. Without this a renamed library sees every stored session as
  corrupt and the paired numbers go quiet.
  """

  @renamed %{
    Whatsmeow.Signal.Session => Zagel.Signal.Session,
    Whatsmeow.Signal.GroupSession => Zagel.Signal.GroupSession,
    Whatsmeow.Store.Schemas.Device => Zagel.Store.Schemas.Device,
    Whatsmeow.Retry.RecentCache.Entry => Zagel.Retry.RecentCache.Entry
  }

  @doc "Decode a stored session blob, old name or new. Raises on corrupt or unknown terms."
  @spec decode(binary()) :: term()
  def decode(blob) do
    # `:safe` refuses atoms the VM has not seen, and the field names only exist once these load.
    Code.ensure_loaded!(Zagel.Signal.Session)
    Code.ensure_loaded!(Zagel.Signal.GroupSession)
    blob |> :erlang.binary_to_term([:safe]) |> upgrade()
  end

  @doc "Turn a struct stored under an old module name into today's struct; anything else is unchanged."
  @spec upgrade(term()) :: term()
  def upgrade(%{__struct__: old} = record) when is_map_key(@renamed, old) do
    # `__meta__` names the old Ecto schema; `struct/2` supplies the current one.
    struct(Map.fetch!(@renamed, old), Map.drop(record, [:__struct__, :__meta__]))
  end

  def upgrade(other), do: other
end
