# Echo bot in the terminal: scan the QR, then it answers "echo: <text>" to every direct message.
#
#   elixir echo_bot.exs
#
# The paired account is kept in ./zagel_data (live account keys: never commit it).

local = Path.expand("../..", __DIR__)

Mix.install([
  if(File.exists?(Path.join(local, "lib/zagel.ex")),
    do: {:zagel, path: local},
    else: {:zagel, "~> 0.1"}
  )
])

defmodule EchoBot do
  @moduledoc false
  alias Zagel.Types.Events.{LoggedIn, Message, QR}

  def loop(session) do
    receive do
      {:zagel, %QR{code: code}} ->
        IO.puts("\nWhatsApp > Settings > Linked devices > Link a device\n")
        IO.puts(Zagel.QRChannel.render_terminal(code))

      {:zagel, %LoggedIn{}} ->
        IO.puts("Online. Send this number a message.")

      # Our own messages come back to us; answering them would loop.
      {:zagel, %Message{message: %{is_from_me: false, is_group: false, body: text} = message}}
      when is_binary(text) ->
        Zagel.send_text(session, message.chat || message.from, "echo: #{text}")

      {:zagel, _other} ->
        :ok
    end

    loop(session)
  end
end

:ok = Zagel.Notifications.subscribe("echo-bot")
{:ok, session} = Zagel.connect("echo-bot")
EchoBot.loop(session)
