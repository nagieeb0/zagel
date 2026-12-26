# Zagel: WhatsApp for Elixir

[![CI](https://github.com/nagieeb0/zagel/actions/workflows/ci.yml/badge.svg)](https://github.com/nagieeb0/zagel/actions)
[![Hex.pm](https://img.shields.io/hexpm/v/zagel.svg)](https://hex.pm/packages/zagel)
[![Docs](https://img.shields.io/badge/hex-docs-blue.svg)](https://hexdocs.pm/zagel)

A WhatsApp Web client for Elixir. Scan a QR code once, then send and receive messages, media,
groups, polls and status from your own code. Pure Elixir, no database required.

*Zagel* (زاجل) is the Arabic word for a homing pigeon. The library is a port of
[whatsmeow](https://github.com/tulir/whatsmeow), the Go library.

> **Unofficial. Use it at your own risk.** Zagel is not affiliated with, endorsed by or supported by
> WhatsApp or Meta. Automating an account can break
> [WhatsApp's Terms of Service](https://www.whatsapp.com/legal/terms-of-service), and **WhatsApp may
> ban the number you use**, without warning. Use a number you can afford to lose, and never use it
> for spam or bulk messages. For anything official, use Meta's WhatsApp Business Platform.

## A Phoenix bot in one file

Save [`bot.exs`](examples/phoenix_bot/bot.exs), then:

```bash
elixir bot.exs     # open http://localhost:4000 and scan the code
```

You get a page with the QR code and a live list of messages, and a bot that answers `ping` with
`pong`. Change `Bot.reply/1` to make it yours. For the terminal only, see
[`echo_bot.exs`](examples/echo_bot/echo_bot.exs).

## Installation

```elixir
def deps do
  [{:zagel, "~> 0.1"}]
end
```

There is nothing to configure. Add `/zagel_data/` to your `.gitignore`: it holds your account's live
keys, and anyone with those files can act as your number.

## Quick start

```elixir
# "my-bot" is your own name for the account
:ok = Zagel.Notifications.subscribe("my-bot")
{:ok, session} = Zagel.connect("my-bot")

# First run: a QR code to scan (WhatsApp > Settings > Linked devices > Link a device)
receive do
  {:zagel, %Zagel.Types.Events.QR{code: code}} ->
    IO.puts(Zagel.QRChannel.render_terminal(code))
end

# Scanned and logged in
receive do
  {:zagel, %Zagel.Types.Events.LoggedIn{}} -> IO.puts("online")
end

{:ok, _id} = Zagel.send_text(session, "15551234567@s.whatsapp.net", "hello")

# Messages come to the subscriber
receive do
  {:zagel, %Zagel.Types.Events.Message{message: message}} -> IO.inspect(message.body)
end
```

The next run logs straight in, with no QR.

## Sending

One generic entry point; `Zagel.Content` builds the payloads.

```elixir
# Text, media
{:ok, id} = Zagel.send_text(pid, peer, "hello")
{:ok, id} = Zagel.send_image(pid, peer, bytes, media_conn: conn, caption: "hi")
{:ok, id} = Zagel.send_sticker(pid, peer, webp_bytes, media_conn: conn)

# Acting on a previous message
{:ok, _} = Zagel.send_reaction(pid, chat, sender, msg_id, "👍")
{:ok, _} = Zagel.send_edit(pid, chat, msg_id, "fixed typo")
{:ok, _} = Zagel.send_revoke(pid, chat, nil, msg_id)

# Everything else — build a payload, then send it
alias Zagel.Content

{:ok, _} = Zagel.send_message(pid, peer, Content.location(30.0444, 31.2357, name: "Cairo"))
{:ok, _} = Zagel.send_message(pid, peer, Content.contact("Ahmed", Content.vcard("Ahmed", "201001234567")))
{:ok, _} = Zagel.send_message(pid, peer, Content.pin(chat, nil, msg_id, 604_800))

# Other builders: link_preview/3, group_invite/5, unpin/3, keep/3, unkeep/3,
# event/3, live_location/4, contacts/2, album/2

# Voting needs the poll's secret, so it goes through the session
{:ok, _} = Zagel.send_poll_vote(pid, %{chat: chat, sender: sender, id: poll_id}, ["Yes"])

# Composable wrappers — chain in any order
Content.text("look")
|> Content.reply(quoted_key, quoted)
|> Content.mention([jid])
|> Content.view_once()
|> then(&Zagel.send_message(pid, peer, &1))

# Media can't be composed beforehand (the payload only exists after the upload),
# so it gets the same treatment through :decorate
Zagel.send_image(pid, peer, bytes,
  media_conn: conn,
  decorate: &Content.reply(&1, quoted_key, quoted))
```

## Groups, status, polls, chat settings, channels

```elixir
# Groups: every send_* takes a group JID; members are looked up for you
{:ok, _} = Zagel.send_text(pid, "120363…@g.us", "hi all")
{:ok, groups} = Zagel.Group.get_joined_groups(pid)
:ok = Zagel.Group.set_group_announce(pid, group, true)

# Polls: send one, decrypt the votes that come back
{:ok, poll_id} = Zagel.send_poll(pid, chat, "Lunch?", ["Koshary", "Pizza"], 1)
{:ok, hashes} = Zagel.decrypt_poll_vote(pid, vote_message)   # match with MsgSecret.hash_poll_options/1

# Status (story): recipients are yours to choose, as in "share with"
{:ok, _} = Zagel.Status.send(pid, Zagel.Status.text("hello"), recipients: jids)

# Chat settings shared by every linked device (app state): archive, pin, mute, read, star, contacts
alias Zagel.AppState.Actions
{:ok, _} = Zagel.AppState.send_patch(pid, Actions.archive(chat, true))
{:ok, _} = Zagel.AppState.send_patch(pid, Actions.mute(chat, :forever))
# …and changes made on the phone arrive as %Events.AppStateMutation{}

# Read receipts, older history, channels
:ok = Zagel.mark_read(pid, chat, [msg_id])
{:ok, _} = Zagel.HistorySync.request_older(pid, %{chat: chat, id: oldest_id, from_me?: false, timestamp: ts}, 50)
{:ok, channels} = Zagel.Newsletter.get_subscribed(pid)
```

## Contacts and identity

```elixir
# Send to the JID this returns, not the number you typed — the server canonicalises.
{:ok, [%{jid: jid, is_in?: true}]} = Zagel.on_whatsapp(pid, ["201001234567"])

{:ok, info} = Zagel.fetch_status(pid, [jid])
{:ok, [%{lid: lid, pn: pn}]} = Zagel.resolve_lid(pid, [jid])

# LID ↔ PN, from the local cache only
Zagel.LIDMap.pn_for("123456789@lid")
Zagel.LIDMap.resolve(some_jid)
```

## Plugins

Middleware on both directions, applied to every path:

```elixir
Zagel.Plugin.attach(:send, :blocklist, fn ctx ->
  if ctx.to.user in banned(), do: {:halt, :blocked}, else: {:cont, ctx}
end)

Zagel.Plugin.attach(:recv, :drop_spam, fn ctx ->
  if spam?(ctx.message.body), do: {:halt, :spam}, else: {:cont, ctx}
end)
```

A halted send returns `{:error, {:halted, reason}}`; a halted receive is never broadcast.

## Testing your bot

`Zagel.Testing` gives you a real session that never opens a socket:

```elixir
{:ok, session} = Zagel.Testing.start_offline()
{:ok, _bot}    = MyBot.start_link(session)

Zagel.Testing.deliver_text(session, from: "15551234567@s.whatsapp.net", text: "ping")

assert [%{message: %{conversation: "pong"}}] = Zagel.Testing.sent(session)
```

No QR, no network. Your receive and reply path runs unchanged.

## Declarative supervision

For a fixed set of accounts known at boot:

```elixir
children = [
  MyApp.WhatsAppRouter,
  {Zagel, client_id: "sales"},
  {Zagel, client_id: "support"}
]
```

The device is loaded from the store at start, so a restart after pairing doesn't ask for a new QR.

## Where the state lives

**Files (default).** Everything is in `./zagel_data`, for one node. Move it with
`config :zagel, store_dir: "/var/lib/my_bot"`. The files are not encrypted.

**Postgres.** For several nodes, many accounts, or encryption at rest:

```bash
mix zagel.install          # writes config/zagel.exs with start_repo?: true
mix ecto.create -r Zagel.Repo
mix ecto.migrate -r Zagel.Repo
```

The tables are named `whatsmeow_*`. Set `config :zagel, Zagel.Vault, key: <<32 bytes>>` to encrypt
the account keys.

**Coming from `whatsmeow_ex`?** Zagel reads its sessions, so nobody scans again. Back up first: once
Zagel has written a record, the old version cannot read it. See the [changelog](CHANGELOG.md).

## Things that fail silently without them

Three protocol details where "it looked like it worked" is the failure mode:

| | What breaks without it | Where |
|---|---|---|
| **tctoken** | Send is acked, message never delivered (error 463) | `Zagel.PrivacyToken` |
| **History sync** | Chat list stays empty; phone shows the device as Paused | `Zagel.HistorySync` |
| **Session lock** | Concurrent send/receive clobber the Signal session; chats stick on "Waiting for this message" | `Zagel.Signal.Lock` |

A rejected send is surfaced as `%Zagel.Types.Events.SendRejected{}` — subscribe to it, since `send_text/4` has already returned `{:ok, id}` by the time the ack lands.

## What's locked-by-tests

The cryptographically critical paths are covered against RFC test vectors or property tests:

| Surface | Coverage |
|---|---|
| Curve25519 / X25519 | RFC 7748 Alice/Bob round-trip |
| HKDF-SHA256 | RFC 5869 test cases 1/2/3 |
| ChaCha20-Poly1305 | RFC 7539 §2.8.2 + tamper detection |
| AES-256-GCM | NIST SP 800-38D Test Case 16 |
| Binary XML codec | StreamData round-trip on random Node trees |
| Noise XX handshake | Alice + Bob → same keys after HKDF mix |
| Signal Ratchet KDFs | Determinism |
| Double Ratchet (1:1) | encrypt → decrypt + out-of-order via skipped-key cache (property test) |
| Group SenderKey | encrypt → decrypt round-trip |
| Media | upload → download round-trip × 5 media types + tamper detection |
| LTHash | homomorphic + commutativity + wrap-at-2^16 property |
| AppState | Encode → Decode + snapshot/patch MAC verify |
| MsgSecret | use-case key derivation + AAD |
| Argo | varint round-trip + self-describing encode/decode |

## Guides

- [GUIDE.md](GUIDE.md): running it in production, and [what is still missing](GUIDE.md#18-whats-still-missing)
- [guide-phoenix.md](guide-phoenix.md), [guide-ash.md](guide-ash.md), [guide-jido.md](guide-jido.md)
- [usage-rules.md](usage-rules.md): rules for AI assistants

## Development

Elixir 1.19+ and OTP 27+. The tests need Postgres 14+.

```bash
mix deps.get
MIX_ENV=test mix ecto.setup
mix test
mix check            # format, credo, dialyzer, test
```

## License

MPL-2.0, like the Go library it ports. WhatsApp is a trademark of its owner, used here only to say
what the library talks to.
