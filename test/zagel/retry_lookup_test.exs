defmodule Zagel.RetryLookupTest do
  # Live: a retry from the recipient's LID device, or from our own phone, never matched the key
  # the message was filed under (the recipient's PN). Go falls back to the alternate address
  # (`retry.go:107-123`) and re-wraps our own copy as a DeviceSentMessage (`retry.go:266-277`).
  use ExUnit.Case, async: false

  alias Zagel.Retry.RecentCache
  alias Zagel.Send
  alias Zagel.Store.Schemas.Device
  alias Zagel.Types.JID

  @plain WAWebProtobufsE2E.Message.encode(%WAWebProtobufsE2E.Message{conversation: "hi"})
         |> IO.iodata_to_binary()
  @device %Device{jid: "966500000102:23@s.whatsapp.net", lid: "100000000000101:23@lid"}

  test "get_by_id finds a message filed under another address" do
    id = "3EB0TEST#{System.unique_integer([:positive])}"
    :ok = RecentCache.put("201000000101@s.whatsapp.net", id, @plain, "poll")
    assert :not_found = RecentCache.get("100000000000102@lid", id)

    assert {:ok, %{to_jid: "201000000101@s.whatsapp.net", msg_type: "poll"}} =
             RecentCache.get_by_id(id)

    assert :not_found = RecentCache.get_by_id("3EB0NOPE")
  end

  test "our own phone gets the DeviceSentMessage copy naming the chat" do
    chat = JID.parse!("201000000101@s.whatsapp.net")
    own_phone = JID.parse!("100000000000101@lid")
    payload = Send.retry_payload(@device, own_phone, chat, @plain, "text")

    assert %{
             deviceSentMessage: %{
               destinationJID: "201000000101@s.whatsapp.net",
               message: %{conversation: "hi"}
             }
           } =
             WAWebProtobufsE2E.Message.decode(payload)
  end

  test "the peer gets the message as sent; a peer message is never re-wrapped" do
    chat = JID.parse!("201000000101@s.whatsapp.net")
    peer_device = JID.parse!("100000000000102:69@lid")
    assert Send.retry_payload(@device, peer_device, chat, @plain, "text") == @plain

    own_phone = JID.parse!("100000000000101@lid")
    assert Send.retry_payload(@device, own_phone, own_phone, @plain, "peer") == @plain
  end
end
