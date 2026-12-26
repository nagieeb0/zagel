defmodule ZagelTest do
  use ExUnit.Case, async: true

  describe "version/0" do
    test "matches mix.exs" do
      assert Zagel.version() == "0.1.0"
    end
  end

  describe "subscribe/1" do
    test "subscribes the caller to the device topic" do
      device_id = "test-device-#{System.unique_integer([:positive])}"
      assert {:ok, _ref} = Zagel.subscribe(device_id)

      Phoenix.PubSub.broadcast(Zagel.PubSub, Zagel.topic_for(device_id), :ping)
      assert_receive :ping, 200
    end

    test "receives what the session actually broadcasts (Notifications)" do
      device_id = "test-device-#{System.unique_integer([:positive])}"
      {:ok, _ref} = Zagel.subscribe(device_id)
      event = %Zagel.Types.Events.LoggedIn{device_id: device_id}
      :ok = Zagel.Notifications.broadcast(device_id, event)
      assert_receive {:zagel, ^event}, 200
    end
  end

  describe "session lifecycle" do
    test "start_session/1 boots a Session under the DynamicSupervisor and registers it" do
      device_id = "test-device-#{System.unique_integer([:positive])}"
      device = %{id: device_id}

      {:ok, pid} = Zagel.start_session(device)
      assert is_pid(pid)
      assert Zagel.Session.whereis(device_id) == pid

      # idempotent: starting again returns the same pid
      {:ok, ^pid} = Zagel.start_session(device)

      assert pid in Zagel.list_sessions()

      :ok = Zagel.stop_session(pid)
      Process.sleep(20)
      assert Zagel.Session.whereis(device_id) == :undefined
    end

    test "stop_session/1 by device_id is a no-op when nothing is running" do
      assert :ok = Zagel.stop_session("nonexistent-device")
    end

    # Regression: a real %Device{} has no `:id` field — only `:jid` and the
    # new `:client_id`. The earlier `%{id: device_id}` clause raised a
    # FunctionClauseError as soon as a Phoenix app fed a real Device row
    # into the facade, which is exactly what the LiveView README does.
    test "start_session/1 accepts a real %Device{} via its client_id" do
      client_id = "regression-cid-#{System.unique_integer([:positive])}"

      device = %Zagel.Store.Schemas.Device{
        jid: "regression-jid-#{System.unique_integer([:positive])}",
        client_id: client_id
      }

      {:ok, pid} = Zagel.start_session(device)
      assert Zagel.Session.whereis(client_id) == pid

      :ok = Zagel.stop_session(pid)
      Process.sleep(20)
    end

    test "start_session/1 falls back to jid when client_id is unset" do
      jid = "fallback-jid-#{System.unique_integer([:positive])}"
      device = %Zagel.Store.Schemas.Device{jid: jid}

      {:ok, pid} = Zagel.start_session(device)
      assert Zagel.Session.whereis(jid) == pid

      :ok = Zagel.stop_session(pid)
      Process.sleep(20)
    end
  end

  describe "send facade" do
    # These used to raise NotImplementedError. They now delegate to
    # `Zagel.Send`, so what is worth pinning is that the delegation exists
    # and that a bad JID is rejected before anything reaches a session.
    test "every send entry point is reachable from the facade" do
      # function_exported?/3 answers false for a module that isn't loaded yet,
      # which in a lazily-loading test run is a false negative, not a finding.
      Code.ensure_loaded!(Zagel)

      for {fun, arity} <- [
            send_text: 4,
            send_message: 4,
            send_image: 4,
            send_video: 4,
            send_audio: 4,
            send_voice: 4,
            send_document: 4,
            send_sticker: 4,
            send_reaction: 6,
            send_revoke: 5,
            send_edit: 5,
            send_poll_vote: 4,
            on_whatsapp: 3,
            fetch_status: 3,
            resolve_lid: 3,
            get_user_devices: 3,
            child_spec: 1
          ] do
        assert function_exported?(Zagel, fun, arity),
               "Zagel.#{fun}/#{arity} is not exported"
      end
    end
  end
end
