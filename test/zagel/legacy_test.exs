defmodule Zagel.LegacyTest do
  @moduledoc "Records written by `whatsmeow_ex` must still open; the fixtures were made by that library."
  use ExUnit.Case, async: false

  alias Zagel.Legacy
  alias Zagel.Retry.RecentCache
  alias Zagel.Signal.{GroupSession, Session, SessionCipher}
  alias Zagel.Signal.Store.DETS
  alias Zagel.Store.Schemas.Device

  @fixtures Path.expand("../fixtures/legacy", __DIR__)
  @us "201000000001@s.whatsapp.net"

  setup do
    dir = Path.join(System.tmp_dir!(), "zagel_legacy_#{System.unique_integer([:positive])}")
    File.cp_r!(@fixtures, dir)
    DETS.close()
    Zagel.Store.DETS.close()
    Application.put_env(:zagel, :store_dir, dir)

    on_exit(fn ->
      DETS.close()
      Zagel.Store.DETS.close()
      Application.delete_env(:zagel, :store_dir)
      File.rm_rf!(dir)
    end)

    {:ok, dir: dir}
  end

  test "a Postgres session blob opens and still decrypts a message" do
    assert %Session{} = session = Legacy.decode(File.read!(Path.join(@fixtures, "session.bin")))
    ct = @fixtures |> Path.join("ciphertext.bin") |> File.read!() |> :erlang.binary_to_term()
    assert {:ok, "from before the rename", %Session{}} = SessionCipher.decrypt(session, ct)
  end

  test "a Postgres sender key blob opens" do
    blob = File.read!(Path.join(@fixtures, "sender_key.bin"))
    assert %GroupSession{id: 7, signing_priv: <<_::256>>} = Legacy.decode(blob)
  end

  test "the file stores open: session, sender key, device" do
    assert {:ok, %Session{root_key: <<_::256>>}} = DETS.get(@us, "201000000002:0@s.whatsapp.net")
    assert {:ok, %GroupSession{}} = DETS.get_sender_key(@us, "120363000000000001@g.us", @us)

    assert {:ok, %Device{jid: @us, __meta__: meta} = device} =
             Zagel.Store.DETS.get_device("legacy-bot")

    assert meta.schema == Device
    assert {:ok, ^device} = Zagel.Store.DETS.get_device_by_client_id("legacy-bot")
    assert [^device] = Zagel.Store.DETS.list_devices()
  end

  test "sent messages kept for retries open", %{dir: dir} do
    pid = Process.whereis(RecentCache)
    if pid, do: GenServer.stop(pid)
    # The supervisor restarts it, now reading the legacy directory.
    Process.sleep(50)
    assert File.exists?(Path.join(dir, "retry/recent_sent.dets"))

    assert {:ok, %RecentCache.Entry{plaintext: "plain"}} =
             RecentCache.get("201000000002@s.whatsapp.net", "3EB0LEGACY")

    RecentCache.clear()
  end

  test "current records and plain terms pass through unchanged" do
    session = %Session{root_key: <<0::256>>}
    assert Legacy.upgrade(session) == session
    assert Legacy.upgrade(:x) == :x
  end
end
