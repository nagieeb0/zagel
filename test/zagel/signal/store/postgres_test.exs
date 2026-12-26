defmodule Zagel.Signal.Store.PostgresTest do
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Zagel.Crypto.Curve25519
  alias Zagel.Signal.{Session, Store}
  alias Zagel.Store.Schemas

  setup do
    start_supervised!({Zagel.Repo, pool_size: 2})
    :ok = Sandbox.checkout(Zagel.Repo)
  end

  defp synthetic_session do
    {pub, priv} = Curve25519.generate_keypair()

    %Session{
      dh_self: {pub, priv},
      dh_remote: :crypto.strong_rand_bytes(32),
      root_key: :crypto.strong_rand_bytes(32),
      sending_ck: :crypto.strong_rand_bytes(32),
      receiving_ck: :crypto.strong_rand_bytes(32),
      sending_n: 3,
      receiving_n: 7,
      previous_n: 1,
      skipped_keys: %{{:crypto.strong_rand_bytes(32), 0} => :crypto.strong_rand_bytes(32)}
    }
  end

  defp insert_owner_device(jid) do
    %Schemas.Device{}
    |> Schemas.Device.changeset(%{
      jid: jid,
      registration_id: 1,
      noise_key: :crypto.strong_rand_bytes(32),
      identity_key: :crypto.strong_rand_bytes(32),
      signed_pre_key: :crypto.strong_rand_bytes(32),
      signed_pre_key_id: 1,
      signed_pre_key_sig: :crypto.strong_rand_bytes(64),
      adv_key: :crypto.strong_rand_bytes(32),
      adv_details: <<1>>,
      adv_account_sig: :crypto.strong_rand_bytes(64),
      adv_account_sig_key: :crypto.strong_rand_bytes(32),
      adv_device_sig: :crypto.strong_rand_bytes(64)
    })
    |> Zagel.Repo.insert!()
  end

  test "put/3 + get/2 round-trip a Signal session through Postgres" do
    our_jid = "owner-#{System.unique_integer([:positive])}@s.whatsapp.net"
    their_id = "peer-#{System.unique_integer([:positive])}@s.whatsapp.net"
    sess = synthetic_session()
    insert_owner_device(our_jid)

    assert :ok = Store.Postgres.put(our_jid, their_id, sess)

    assert {:ok, loaded} = Store.Postgres.get(our_jid, their_id)
    assert loaded.root_key == sess.root_key
    assert loaded.sending_ck == sess.sending_ck
    assert loaded.receiving_ck == sess.receiving_ck
    assert loaded.sending_n == sess.sending_n
    assert loaded.receiving_n == sess.receiving_n
    assert loaded.dh_self == sess.dh_self
    assert loaded.skipped_keys == sess.skipped_keys
  end

  test "put/3 upserts on conflict (subsequent put overwrites)" do
    our_jid = "owner-#{System.unique_integer([:positive])}@s.whatsapp.net"
    their_id = "peer-#{System.unique_integer([:positive])}@s.whatsapp.net"
    sess1 = synthetic_session()
    sess2 = %Session{synthetic_session() | sending_n: 99}
    insert_owner_device(our_jid)

    assert :ok = Store.Postgres.put(our_jid, their_id, sess1)
    assert :ok = Store.Postgres.put(our_jid, their_id, sess2)

    assert {:ok, loaded} = Store.Postgres.get(our_jid, their_id)
    assert loaded.sending_n == 99
  end

  test "get/2 returns :not_found for an unknown pair" do
    assert :not_found = Store.Postgres.get("none@s.whatsapp.net", "none@s.whatsapp.net")
  end

  test "get/2 opens a row written by whatsmeow_ex" do
    our_jid = "201000000001@s.whatsapp.net"
    their_id = "201000000002:0@s.whatsapp.net"
    insert_owner_device(our_jid)
    blob = File.read!(Path.expand("../../../fixtures/legacy/session.bin", __DIR__))
    Zagel.Repo.insert!(%Schemas.Session{our_jid: our_jid, their_id: their_id, session: blob})

    assert {:ok, %Session{root_key: <<_::256>>} = session} = Store.Postgres.get(our_jid, their_id)
    assert :ok = Store.Postgres.put(our_jid, their_id, session)
    assert {:ok, ^session} = Store.Postgres.get(our_jid, their_id)
  end
end
