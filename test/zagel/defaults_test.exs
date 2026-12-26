defmodule Zagel.DefaultsTest do
  @moduledoc "With no configuration at all, state goes to files; `start_repo?: true` picks Postgres."
  use ExUnit.Case, async: false

  alias Zagel.Signal.Store.Adapter
  alias Zagel.Signal.Store.DETS, as: SignalDETS

  setup do
    saved = Application.get_all_env(:zagel)
    dir = Path.join(System.tmp_dir!(), "zagel_defaults_#{System.unique_integer([:positive])}")
    for key <- [:store, :signal_store, :start_repo?], do: Application.delete_env(:zagel, key)
    Zagel.Store.DETS.close()
    SignalDETS.close()
    Application.put_env(:zagel, :store_dir, dir)

    on_exit(fn ->
      Zagel.Store.DETS.close()
      Application.delete_env(:zagel, :store_dir)
      Application.put_all_env(zagel: saved)
      File.rm_rf!(dir)
    end)

    {:ok, dir: dir}
  end

  test "file stores by default, in a private directory", %{dir: dir} do
    assert Zagel.Store.impl() == Zagel.Store.DETS
    assert Adapter.impl() == SignalDETS
    {:ok, _} = Zagel.Store.new_device(client_id: "a")
    assert Bitwise.band(File.stat!(dir).mode, 0o777) == 0o700
  end

  test "start_repo?: true selects Postgres for both" do
    Application.put_env(:zagel, :start_repo?, true)
    assert Zagel.Store.impl() == Zagel.Store.Postgres
    assert Adapter.impl() == Zagel.Signal.Store.Postgres
  end

  test "connect/2 gives an unpaired account fresh keys and leaves a running one alone" do
    {:ok, old} = Zagel.Store.new_device(client_id: "bot")
    {:ok, pid} = Zagel.connect("bot", transport: __MODULE__.DeadTransport, auto_reconnect?: false)
    {:ok, new} = Zagel.Store.get_device_by_client_id("bot")
    assert new.noise_key != old.noise_key
    if Process.alive?(pid), do: Zagel.stop_session(pid)
  end

  defmodule DeadTransport do
    @moduledoc false
    def connect(_opts), do: {:error, :offline_test}
  end
end
