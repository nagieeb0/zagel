defmodule Zagel do
  @moduledoc """
  WhatsApp Web client for Elixir: pair a number by QR, then send and receive.

      :ok = Zagel.Notifications.subscribe("my-bot")
      {:ok, session} = Zagel.connect("my-bot")

      receive do
        {:zagel, %Zagel.Types.Events.QR{code: code}} ->
          IO.puts(Zagel.QRChannel.render_terminal(code))
      end

  Once scanned, messages arrive as `{:zagel, %Zagel.Types.Events.Message{}}` and
  `send_text/4` sends. A port of the Go library
  [whatsmeow](https://github.com/tulir/whatsmeow).

  ## Process model

  Exactly **one `Zagel.Session` GenServer per paired device**. The session owns its
  WebSocket, Noise cipher state, Signal cache, retry timers, and reconnect backoff.
  Crashes restart the whole session; durable state is recovered from the store.
  """

  alias Zagel.Types.JID

  @typedoc "A device record persisted in the store."
  @type device :: struct()

  @typedoc "A running session process for a paired device."
  @type session :: pid()

  @doc """
  Library version, taken from `mix.exs` at compile time.
  """
  @spec version() :: String.t()
  def version do
    Application.spec(:zagel, :vsn) |> to_string()
  end

  @doc """
  Start (or look up) the session GenServer for the given device.

  Returns `{:ok, pid}` on success. If a session is already running for the
  device, returns `{:ok, existing_pid}`.

  The session is keyed by the device's stable identifier — `client_id` if
  set (the host-application's tenant key), otherwise `jid`, otherwise `id`
  (for plain test fixtures). PubSub topics and the Sessions registry both
  use this same key, so subscribers should pass the **same** value to
  `Zagel.Notifications.subscribe/1`.

  ## Options

    * `:transport_opts` — forwarded to `transport.connect/1`. Use this to
      pin a per-tenant egress proxy: `[transport_opts: [proxy: "http://…"]]`.
    * `:transport` — override the transport module (defaults to
      `Zagel.Config.transport/0`). Mainly for tests.
    * `:auto_reconnect?` — disable the GenServer's reconnect loop. Defaults
      to `true`.

  Any extra options are forwarded verbatim to `Zagel.Session.init/1`.
  """
  @spec start_session(device, keyword()) :: {:ok, session} | {:error, term()}
  def start_session(device, opts \\ []) do
    case session_key(device) do
      key when is_binary(key) and key != "" ->
        session_opts = Keyword.merge(opts, device_id: key, device: device)
        spec = {Zagel.Session, session_opts}

        case DynamicSupervisor.start_child(Zagel.Sessions.Supervisor, spec) do
          {:ok, pid} -> {:ok, pid}
          {:error, {:already_started, pid}} -> {:ok, pid}
          {:error, _} = err -> err
        end

      _ ->
        {:error, :no_device_key}
    end
  end

  @doc """
  Bring the account named `client_id` online: load or create it, start its session, dial.

  Already paired, it logs in. Not paired yet, a `%Zagel.Types.Events.QR{}` follows; subscribe
  with `Zagel.Notifications.subscribe(client_id)` first so it is not missed. Safe to call again.
  """
  @spec connect(String.t(), keyword()) :: {:ok, session} | {:error, term()}
  def connect(client_id, opts \\ []) when is_binary(client_id) do
    with {:ok, device} <- fresh_unless_paired(client_id),
         {:ok, pid} <- start_session(device, opts) do
      :ok = Zagel.Session.connect(pid)
      {:ok, pid}
    end
  end

  # WhatsApp closes the socket right after the handshake when an unpaired device comes back with
  # the keys of an earlier attempt, and no QR ever arrives; fresh keys get one at once.
  defp fresh_unless_paired(client_id) do
    with :undefined <- Zagel.Session.whereis(client_id),
         {:ok, %{jid: jid}} <- Zagel.Store.get_device_by_client_id(client_id),
         false <- Zagel.ClientPayload.paired?(jid),
         do: Zagel.Store.delete_device(client_id)

    Zagel.Store.find_or_new_device(client_id: client_id)
  end

  @doc """
  Child spec for declaring sessions in your own supervision tree.

  For a **fixed set of accounts known at boot**, this is better than calling
  `start_session/2` by hand: each child comes up with your application and is
  restarted with it, and the device is loaded (or created) from the store at
  start rather than baked into a spec that goes stale the moment pairing writes
  new credentials.

      children = [
        MyApp.Repo,
        MyApp.WhatsAppRouter,
        {Zagel, client_id: "sales"},
        {Zagel, client_id: "support"}
      ]

      Supervisor.start_link(children, strategy: :one_for_one)

  Each child's id is `{Zagel, client_id}`, so several coexist.

  ## Options

    * `:client_id` — required. Your stable name for this account; the device is
      looked up by it and created if absent.
    * `:device` — an existing `%Device{}` to use instead of a store lookup.
    * everything else is passed to `Zagel.Session`.

  For an unbounded set of accounts your users add at runtime, keep using
  `start_session/2` under `Zagel.Sessions.Supervisor` — a supervision tree
  is the wrong shape for a list that changes.
  """
  @spec child_spec(keyword()) :: Supervisor.child_spec()
  def child_spec(opts) do
    client_id = Keyword.fetch!(opts, :client_id)

    %{
      id: {__MODULE__, client_id},
      start: {__MODULE__, :start_supervised_session, [opts]},
      type: :worker,
      restart: :permanent,
      shutdown: 5_000
    }
  end

  @doc false
  @spec start_supervised_session(keyword()) :: {:ok, pid()} | :ignore | {:error, term()}
  def start_supervised_session(opts) do
    client_id = Keyword.fetch!(opts, :client_id)
    session_opts = Keyword.drop(opts, [:client_id, :device])

    with {:ok, device} <- resolve_device(client_id, Keyword.get(opts, :device)) do
      Zagel.Session.start_link(Keyword.merge(session_opts, device_id: client_id, device: device))
    end
  end

  # Load the device by client_id, creating one on first boot. Doing this at start
  # rather than at spec-build time is the point: a spec built once holds a device
  # snapshot from before pairing, and a restart from that spec asks the user to
  # scan a QR for an account that is already paired.
  defp resolve_device(client_id, nil) do
    case Zagel.Store.get_device_by_client_id(client_id) do
      {:ok, device} -> {:ok, device}
      {:error, :not_found} -> Zagel.Store.new_device(client_id: client_id)
      {:error, _} = err -> err
    end
  end

  defp resolve_device(_client_id, device), do: {:ok, device}

  defp session_key(%{client_id: id}) when is_binary(id) and id != "", do: id
  defp session_key(%{jid: id}) when is_binary(id) and id != "", do: id
  defp session_key(%{id: id}) when is_binary(id) and id != "", do: id
  defp session_key(_), do: nil

  @doc "Stop the running session for `device_id` (no-op if not running)."
  @spec stop_session(String.t() | session) :: :ok | {:error, :not_found}
  def stop_session(pid) when is_pid(pid) do
    DynamicSupervisor.terminate_child(Zagel.Sessions.Supervisor, pid)
  end

  def stop_session(device_id) when is_binary(device_id) do
    case Zagel.Session.whereis(device_id) do
      :undefined -> :ok
      pid -> stop_session(pid)
    end
  end

  @doc "List all running session pids."
  @spec list_sessions() :: [session]
  def list_sessions do
    Zagel.Sessions.Supervisor
    |> DynamicSupervisor.which_children()
    |> Enum.map(fn {_, pid, _, _} -> pid end)
    |> Enum.filter(&is_pid/1)
  end

  @doc """
  Subscribe the calling process to events for the given device id.

  Events are published over `Zagel.PubSub` on the topic
  `"zagel:device:" <> device_id`. Returns `{:ok, reference}` and sends
  typed event structs (`Zagel.Types.Events.*`) to the caller.
  """
  @spec subscribe(String.t() | binary()) :: {:ok, reference()}
  def subscribe(device_id) when is_binary(device_id) do
    Phoenix.PubSub.subscribe(Zagel.PubSub, topic_for(device_id))
    {:ok, make_ref()}
  end

  @doc """
  Send a plain text message to `jid`.

  Returns `{:ok, message_id}` — keep the id if you want to correlate the delivery
  receipt, edit the message later, or react to it.

  Delegates to `Zagel.Send.send_text/4`; `opts` is passed straight through.
  """
  @spec send_text(
          session | String.t(),
          Zagel.Types.JID.t() | String.t(),
          String.t(),
          keyword()
        ) :: {:ok, String.t()} | {:error, term()}
  defdelegate send_text(session, jid, text, opts \\ []), to: Zagel.Send

  @doc """
  Send an already-built message payload — anything from `Zagel.Content` or
  the `Zagel.Send.build_*` helpers.

      Zagel.Content.location(30.0444, 31.2357, name: "Cairo")
      |> then(&Zagel.send_message(pid, peer, &1))
  """
  @spec send_message(
          session | String.t(),
          Zagel.Types.JID.t() | String.t(),
          struct(),
          keyword()
        ) :: {:ok, String.t()} | {:error, term()}
  defdelegate send_message(session, jid, message, opts \\ []), to: Zagel.Send

  @doc "Send an image. Requires a `:media_conn` (see `Zagel.Media.Refresh.refresh/2`)."
  defdelegate send_image(session, jid, bytes, opts \\ []), to: Zagel.Send

  @doc "Send a video. Requires a `:media_conn`."
  defdelegate send_video(session, jid, bytes, opts \\ []), to: Zagel.Send

  @doc "Send audio. Requires a `:media_conn`."
  defdelegate send_audio(session, jid, bytes, opts \\ []), to: Zagel.Send

  @doc "Send a voice note (PTT-flagged audio). Requires a `:media_conn`."
  defdelegate send_voice(session, jid, bytes, opts \\ []), to: Zagel.Send

  @doc "Send a document. Requires a `:media_conn`, plus `:file_name` and `:mime_type`."
  defdelegate send_document(session, jid, bytes, opts \\ []), to: Zagel.Send

  @doc "Send a WebP sticker. Requires a `:media_conn`."
  defdelegate send_sticker(session, jid, bytes, opts \\ []), to: Zagel.Send

  @doc """
  React to a message with an emoji. Pass `""` to remove your reaction.

  `sender` is who sent the message being reacted to — `nil` for your own.
  """
  @spec send_reaction(
          session | String.t(),
          Zagel.Types.JID.t() | String.t(),
          Zagel.Types.JID.t() | nil,
          String.t(),
          String.t(),
          keyword()
        ) :: {:ok, String.t()} | {:error, term()}
  # arch: documented by the `@doc` above; unchanged arity, body only.
  def send_reaction(session, chat, sender, message_id, emoji, opts \\ []) do
    # Our own users go in so that reacting to a message of ours — naming
    # ourselves as `sender` rather than passing `nil` — still builds a
    # `fromMe: true` key. See `Zagel.Send.own_users/1`.
    own =
      case Zagel.Session.get_device(session) do
        {:ok, device} -> Zagel.Send.own_users(device)
        _ -> []
      end

    send_message(
      session,
      chat,
      Zagel.Send.build_reaction(chat, sender, message_id, emoji, own),
      opts
    )
  end

  @doc """
  Delete a message for everyone.

  Pass `nil` as `sender` to revoke your own; pass their JID to revoke someone
  else's as a group admin.
  """
  @spec send_revoke(
          session | String.t(),
          Zagel.Types.JID.t() | String.t(),
          Zagel.Types.JID.t() | nil,
          String.t(),
          keyword()
        ) :: {:ok, String.t()} | {:error, term()}
  def send_revoke(session, chat, sender, message_id, opts \\ []) do
    send_message(session, chat, Zagel.Send.build_revoke(chat, sender, message_id), opts)
  end

  @doc """
  Edit a message you sent.

  WhatsApp enforces a 20-minute window; past it the server drops the edit
  without an error.
  """
  @spec send_edit(
          session | String.t(),
          Zagel.Types.JID.t() | String.t(),
          String.t(),
          String.t(),
          keyword()
        ) :: {:ok, String.t()} | {:error, term()}
  def send_edit(session, chat, message_id, new_text, opts \\ []) when is_binary(new_text) do
    new_content = %WAWebProtobufsE2E.Message{conversation: new_text}
    send_message(session, chat, Zagel.Send.build_edit(chat, message_id, new_content), opts)
  end

  @doc """
  Cast a vote in a poll.

  `poll` identifies the poll message — `%{chat:, sender:, id:}`, the same fields
  you get from the `%Zagel.Types.Events.Message{}` that carried it.
  `option_names` must match the poll's options exactly; they are matched by hash,
  so a typo counts as no vote rather than raising.

  Votes are encrypted under the *poll's* secret, which arrived with the poll and
  nowhere else. If this device never received the poll (and never recovered it
  through history sync) the answer is `{:error, :no_message_secret}` — there is
  no way to produce a valid vote without it.
  """
  @spec send_poll_vote(
          session | String.t(),
          %{chat: term(), sender: term(), id: String.t()},
          [String.t()],
          keyword()
        ) :: {:ok, String.t()} | {:error, term()}
  def send_poll_vote(session, %{chat: chat} = poll, option_names, opts \\ []) do
    # Go's `EncryptPollVote` (`msgsecret.go:429`) votes as our LID unless the poll came from a
    # phone-number JID; the voter is half of the key, so the wrong one is an unreadable vote.
    with {:ok, device} <- Zagel.Session.get_device(session),
         voter = poll_voter(device, poll),
         {:ok, vote} <- Zagel.Content.poll_vote(device.jid, poll, option_names, voter) do
      send_message(session, chat, vote, opts)
    end
  end

  # Hashes, not names: match them with `Zagel.MsgSecret.hash_poll_options/1` of the options.
  @doc "Decrypt the vote carried by an inbound poll-update message: `{:ok, selected_option_hashes}`."
  @spec decrypt_poll_vote(session | String.t(), Zagel.Types.Message.t()) ::
          {:ok, [binary()]} | {:error, term()}
  def decrypt_poll_vote(session, %Zagel.Types.Message{} = msg) do
    with {:ok, %{jid: our_jid} = device} when is_binary(our_jid) <-
           Zagel.Session.get_device(session) do
      own_ids = Enum.flat_map([our_jid, device.lid], &non_ad_string/1)

      Zagel.MsgSecret.decrypt_vote(our_jid, own_ids, msg)
    end
  end

  defp non_ad_string(jid) do
    case Zagel.Send.to_jid(jid) do
      {:ok, j} -> [j |> JID.to_non_ad() |> JID.to_string()]
      _ -> []
    end
  end

  defp poll_voter(%{lid: lid, jid: jid}, %{sender: sender}) do
    pn_poll? =
      case Zagel.Send.to_jid(sender) do
        {:ok, %{server: "s.whatsapp.net"}} -> true
        _ -> false
      end

    if pn_poll? or lid in [nil, ""], do: jid, else: lid
  end

  @doc """
  Send a poll to `chat` (1:1 or group). `selectable` is how many options a voter
  may pick (`0` = any). Our message secret is kept so the votes can be decrypted.
  """
  @spec send_poll(
          session | String.t(),
          term(),
          String.t(),
          [String.t()],
          non_neg_integer(),
          keyword()
        ) ::
          {:ok, String.t()} | {:error, term()}
  def send_poll(session, chat, name, options, selectable \\ 1, opts \\ []),
    do:
      send_message(
        session,
        chat,
        Zagel.Send.build_poll_creation(name, options, selectable),
        opts
      )

  @doc """
  Mark `ids` in `chat` as read (blue ticks). In a group pass `sender:` (who sent
  them). Other opts: `:type`, `:timestamp`; see `Zagel.Receipt.build_mark_read/4`.
  """
  @spec mark_read(session | String.t(), term(), [String.t(), ...], keyword()) ::
          :ok | {:error, term()}
  def mark_read(session, chat, [_ | _] = ids, opts \\ []) do
    with {:ok, chat_jid} <- Zagel.Send.to_jid(chat),
         {:ok, sender} <- optional_jid(opts[:sender]) do
      Zagel.Session.send_node(
        session,
        Zagel.Receipt.build_mark_read(ids, chat_jid, sender, opts)
      )
    end
  end

  defp optional_jid(nil), do: {:ok, nil}
  defp optional_jid(jid), do: Zagel.Send.to_jid(jid)

  # --- Contacts -------------------------------------------------------------

  @doc """
  Check which of `phones` are on WhatsApp, and get the JID to actually send to.

  **Send to the JID this returns, not to the number you typed.** The server
  canonicalises numbers, and the two are not always the same string. Brazilian
  mobile numbers are the classic trap — the extra "9" may or may not be part of
  the canonical address, so probe both forms and use whichever resolves.

  `phones` are E.164 digits, with or without a leading `+`.
  """
  @spec on_whatsapp(session | String.t(), [String.t()], keyword()) ::
          {:ok, [Zagel.User.IsOnWhatsAppResponse.t()]} | {:error, term()}
  defdelegate on_whatsapp(session, phones, opts \\ []), to: Zagel.User, as: :is_on_whatsapp

  @doc """
  Fetch each contact's status ("about") text.

  Returns a map of JID string to `%Zagel.User.Info{}`; the text is on
  `:status`. Also carries the verified business name, profile-picture id, device
  list, and LID.
  """
  @spec fetch_status(session | String.t(), [Zagel.Types.JID.t() | String.t()], keyword()) ::
          {:ok, %{String.t() => Zagel.User.Info.t()}} | {:error, term()}
  defdelegate fetch_status(session, jids, opts \\ []), to: Zagel.User, as: :get_user_info

  @doc """
  Resolve contacts to their `{lid, pn}` pair — see `Zagel.User.resolve_lid/3`.
  """
  @spec resolve_lid(session | String.t(), [Zagel.Types.JID.t() | String.t()], keyword()) ::
          {:ok, [%{lid: Zagel.Types.JID.t() | nil, pn: Zagel.Types.JID.t() | nil}]}
          | {:error, term()}
  defdelegate resolve_lid(session, jids, opts \\ []), to: Zagel.User

  @doc "Resolve the device list for `jids`. Cached — see `Zagel.User.DeviceCache`."
  defdelegate get_user_devices(session, jids, opts \\ []), to: Zagel.User

  # The topic `Zagel.Notifications.broadcast/2` publishes on. It was "zagel:device:<id>",
  # which nothing broadcast to: `subscribe/1` (the README Quick Start) received no event at all.
  @doc false
  def topic_for(device_id), do: "device:" <> device_id
end
