defmodule Zagel.Signal.SkipLimitTest do
  @moduledoc "A forged message counter must be refused before any key is derived for it."
  use ExUnit.Case, async: true

  alias Zagel.Crypto.Curve25519
  alias Zagel.Signal.{Session, SessionCipher, Wire, WireDecrypt}

  @huge 4_000_000_000

  setup do
    bob = Curve25519.generate_keypair()
    {peer_ratchet, _} = Curve25519.generate_keypair()
    {:ok, session: Session.init_responder(<<1::256>>, bob), peer_ratchet: peer_ratchet}
  end

  test "on the wire format", %{session: session, peer_ratchet: ratchet} do
    envelope =
      Wire.encode_signal_message(
        %Wire.SignalMessage{
          ratchetKey: Wire.with_djb_type(ratchet),
          counter: @huge,
          ciphertext: <<0::128>>
        },
        <<0::64>>
      )

    assert {:error, :too_many_skipped} =
             WireDecrypt.decrypt_signal_envelope(envelope, session, <<2::256>>, <<3::256>>)
  end

  test "on the internal format", %{session: session, peer_ratchet: ratchet} do
    ct = %{ratchet_pub: ratchet, counter: @huge, previous_counter: 0, body: <<>>, mac: <<0::64>>}
    assert {:error, :too_many_skipped} = SessionCipher.decrypt(session, ct)
  end
end
