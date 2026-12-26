# WhatsApp bot with a Phoenix page: shows the QR, then every message as it arrives.
#
#   elixir bot.exs        then open http://localhost:4000 and scan
#
# The whole app is this file. Change `Bot.reply/1` to make it yours. The paired account is kept
# in ./zagel_data (live account keys: never commit it), so the next run needs no QR.

# Inside a checkout of the library the example runs against it; anywhere else, against Hex.
local = Path.expand("../..", __DIR__)

zagel =
  if File.exists?(Path.join(local, "lib/zagel.ex")),
    do: {:zagel, path: local},
    else: {:zagel, "~> 0.1"}

Application.put_env(:bot, BotWeb.Endpoint,
  adapter: Bandit.PhoenixAdapter,
  # This page shows the pairing QR and your messages: this machine only. Put a login in front
  # before you expose it.
  http: [ip: {127, 0, 0, 1}, port: String.to_integer(System.get_env("PORT", "4000"))],
  server: true,
  live_view: [signing_salt: "zagel-bot"],
  secret_key_base: Base.encode64(:crypto.strong_rand_bytes(48)),
  pubsub_server: Bot.PubSub
)

Mix.install([zagel, {:phoenix, "~> 1.8"}, {:phoenix_live_view, "~> 1.1"}, {:bandit, "~> 1.8"}])

defmodule Bot do
  @moduledoc "Holds the WhatsApp account online and answers messages."
  use GenServer

  alias Zagel.Types.Events

  @account "bot"

  @doc "What to answer, or nil to stay quiet. This is the part you change."
  def reply("ping"), do: "pong"
  def reply(_text), do: nil

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc "Status, QR and the latest messages, for the page."
  def state, do: GenServer.call(__MODULE__, :state)

  @impl true
  def init(_) do
    :ok = Zagel.Notifications.subscribe(@account)
    {:ok, %{session: nil, status: "connecting", qr: nil, messages: []}, {:continue, :connect}}
  end

  @impl true
  def handle_continue(:connect, state) do
    {:ok, session} = Zagel.connect(@account)
    {:noreply, %{state | session: session}}
  end

  @impl true
  def handle_call(:state, _from, state), do: {:reply, Map.delete(state, :session), state}

  @impl true
  def handle_info({:zagel, %Events.QR{code: code}}, state) do
    show(%{state | status: "scan the code", qr: Zagel.QRChannel.render_svg(code)})
  end

  def handle_info({:zagel, %Events.PairSuccess{}}, state),
    do: show(%{state | status: "paired, logging in", qr: nil})

  def handle_info({:zagel, %Events.LoggedIn{}}, state),
    do: show(%{state | status: "online", qr: nil})

  def handle_info({:zagel, %Events.LoggedOut{reason: reason}}, state),
    do: show(%{state | status: "logged out (#{inspect(reason)}); restart to pair again", qr: nil})

  def handle_info({:zagel, %Events.Message{message: message}}, state) do
    chat = message.chat || message.from

    # Our own messages come back to us; answering them would loop. Groups stay quiet.
    if is_binary(message.body) and not message.is_from_me and not message.is_group do
      if answer = reply(message.body), do: Zagel.send_text(state.session, chat, answer)
    end

    line = %{id: message.id, who: message.push_name || to_string(chat), text: message.body || "(media)"}
    show(%{state | messages: Enum.take([line | state.messages], 50)})
  end

  def handle_info({:zagel, _other}, state), do: {:noreply, state}

  defp show(state) do
    Phoenix.PubSub.broadcast(Bot.PubSub, "bot", {:bot, Map.delete(state, :session)})
    {:noreply, state}
  end
end

defmodule BotWeb.Layouts do
  @moduledoc false
  use Phoenix.Component

  def root(assigns) do
    ~H"""
    <!DOCTYPE html>
    <html lang="en">
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <meta name="csrf-token" content={Plug.CSRFProtection.get_csrf_token()} />
        <title>WhatsApp bot</title>
        <style>
          body { font: 16px/1.5 system-ui, sans-serif; max-width: 40rem; margin: 3rem auto; padding: 0 1rem; }
          .qr svg { width: 18rem; height: 18rem; }
          li { margin: .5rem 0; }
        </style>
        <script src="/js/phoenix/phoenix.min.js"></script>
        <script src="/js/live_view/phoenix_live_view.min.js"></script>
        <script>
          addEventListener("DOMContentLoaded", () => {
            const token = document.querySelector("meta[name=csrf-token]").content
            new LiveView.LiveSocket("/live", Phoenix.Socket, {params: {_csrf_token: token}}).connect()
          })
        </script>
      </head>
      <body>{@inner_content}</body>
    </html>
    """
  end
end

defmodule BotWeb.HomeLive do
  @moduledoc false
  use Phoenix.LiveView

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Phoenix.PubSub.subscribe(Bot.PubSub, "bot")
    {:ok, assign(socket, bot: Bot.state())}
  end

  @impl true
  def handle_info({:bot, state}, socket), do: {:noreply, assign(socket, bot: state)}

  @impl true
  def render(assigns) do
    ~H"""
    <h1>WhatsApp bot</h1>
    <p role="status">Status: <strong>{@bot.status}</strong></p>
    <div :if={@bot.qr} class="qr">
      {Phoenix.HTML.raw(@bot.qr)}
      <p>On your phone: WhatsApp, Settings, Linked devices, Link a device.</p>
    </div>
    <ul>
      <li :for={message <- @bot.messages}><strong dir="auto">{message.who}</strong>: <span dir="auto">{message.text}</span></li>
    </ul>
    """
  end
end

defmodule BotWeb.Router do
  @moduledoc false
  use Phoenix.Router
  import Phoenix.LiveView.Router

  pipeline :browser do
    plug(:accepts, ["html"])
    plug(:fetch_session)
    plug(:put_root_layout, html: {BotWeb.Layouts, :root})
    plug(:protect_from_forgery)
    plug(:put_secure_browser_headers)
  end

  scope "/" do
    pipe_through(:browser)
    live("/", BotWeb.HomeLive)
  end
end

defmodule BotWeb.Endpoint do
  @moduledoc false
  use Phoenix.Endpoint, otp_app: :bot

  @session [store: :cookie, key: "_bot", signing_salt: "zagel-bot", same_site: "Lax"]
  socket("/live", Phoenix.LiveView.Socket, websocket: [connect_info: [session: @session]])
  plug(Plug.Static, at: "/js/phoenix", from: {:phoenix, "priv/static"})
  plug(Plug.Static, at: "/js/live_view", from: {:phoenix_live_view, "priv/static"})
  plug(Plug.Session, @session)
  plug(BotWeb.Router)
end

{:ok, _} =
  Supervisor.start_link([{Phoenix.PubSub, name: Bot.PubSub}, Bot, BotWeb.Endpoint],
    strategy: :one_for_one
  )

Process.sleep(:infinity)
