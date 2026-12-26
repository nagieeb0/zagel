defmodule Zagel.Signal.LockTest do
  use ExUnit.Case, async: true

  alias Zagel.Signal.Lock

  # With no Repo the lock is node-local, and it must stay transparent: swallowing or
  # rewriting the body's return value here would silently break every encrypt
  # and decrypt path, since both now run inside it.
  describe "without a Repo" do
    test "two writers of one session never overlap" do
      {:ok, agent} = Agent.start_link(fn -> 0 end)

      1..8
      |> Task.async_stream(
        fn _ ->
          Lock.with_session("me@s.whatsapp.net", "race@s.whatsapp.net", fn ->
            n = Agent.get(agent, & &1)
            Process.sleep(5)
            Agent.update(agent, fn _ -> n + 1 end)
          end)
        end,
        max_concurrency: 8,
        timeout: 60_000
      )
      |> Stream.run()

      assert Agent.get(agent, & &1) == 8
    end

    test "with_session/3 returns the body's value untouched" do
      assert Lock.with_session("me@s.whatsapp.net", "you@s.whatsapp.net", fn -> :hello end) ==
               :hello

      assert Lock.with_session("me@s.whatsapp.net", "you@s.whatsapp.net", fn ->
               {:ok, <<1, 2, 3>>, "msg", %{k: 1}}
             end) == {:ok, <<1, 2, 3>>, "msg", %{k: 1}}
    end

    test "with_sender_key/4 returns the body's value untouched" do
      assert Lock.with_sender_key("me@s.whatsapp.net", "g@g.us", "them@s.whatsapp.net", fn ->
               :group
             end) == :group
    end

    test "an exception in the body propagates rather than being turned into a value" do
      assert_raise RuntimeError, "boom", fn ->
        Lock.with_session("a@s.whatsapp.net", "b@s.whatsapp.net", fn -> raise "boom" end)
      end
    end
  end
end
