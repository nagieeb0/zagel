defmodule Zagel.MixProject do
  use Mix.Project

  @version "0.1.0"
  @source_url "https://github.com/nagieeb0/zagel"

  def project do
    [
      app: :zagel,
      version: @version,
      elixir: "~> 1.19",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases(),
      dialyzer: dialyzer(),
      test_coverage: [tool: ExCoveralls],
      package: package(),
      description: description(),
      docs: docs(),
      name: "Zagel",
      source_url: @source_url
    ]
  end

  def application do
    [
      extra_applications: [:logger, :crypto, :public_key, :ssl, :inets],
      mod: {Zagel.Application, []}
    ]
  end

  def cli do
    [
      preferred_envs: [
        "test.all": :test,
        "test.unit": :test,
        "test.integration": :test,
        check: :test
      ]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      # --- Transport ---
      {:mint, "~> 1.7"},
      {:mint_web_socket, "~> 1.0"},
      {:castore, "~> 1.0"},
      # 0.23, not 0.20: `Zagel.Media.Upload.transient?/1` matches on
      # `%Finch.TransportError{}`, which does not exist before 0.23 — Finch
      # surfaced `%Mint.TransportError{}` directly until then. With `~> 0.20`
      # a standalone `mix deps.get` resolves 0.21 and the library does not
      # compile at all; it only ever built inside a host app whose lock
      # happened to pin a new enough Finch.
      {:finch, "~> 0.23"},

      # --- Protocol + state machines ---
      {:protobuf, "~> 0.13"},
      {:gen_state_machine, "~> 3.0"},

      # --- Persistence ---
      {:ecto_sql, "~> 3.12"},
      {:postgrex, "~> 0.20"},

      # --- Eventing ---
      {:phoenix_pubsub, "~> 2.1"},
      {:telemetry, "~> 1.3"},

      # --- Options validation ---
      {:nimble_options, "~> 1.1"},

      # --- JSON ---
      {:jason, "~> 1.4"},

      # --- QR rendering (pure Elixir, by github.com/dannote/qqr) ---
      {:qqr, "~> 0.2"},

      # --- Dev / test ---
      {:stream_data, "~> 1.2", only: [:dev, :test]},
      {:mox, "~> 1.2", only: :test},
      {:bypass, "~> 2.1", only: :test},
      {:excoveralls, "~> 0.18", only: :test},
      {:benchee, "~> 1.4", only: :dev},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.40", only: :dev, runtime: false}
    ]
  end

  defp aliases do
    [
      setup: ["deps.get", "ecto.setup"],
      "ecto.setup": ["ecto.create", "ecto.migrate"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      "test.all": ["test --include integration"],
      "test.unit": ["test --exclude integration"],
      "test.integration": ["test --only integration"],
      check: ["format --check-formatted", "credo --strict", "dialyzer", "test"]
    ]
  end

  defp dialyzer do
    [
      plt_add_apps: [:ex_unit, :mix],
      plt_file: {:no_warn, "priv/plts/dialyzer.plt"},
      # No :underspecs. It flags every spec wider than the current success typing
      # (`new() :: t()` when the body builds one literal struct, `{:error, term()}` on
      # a public API): 52 such warnings, none a bug. Erlang marks -Wunderspecs as
      # meant for Dialyzer developers, not for application code.
      flags: [:error_handling, :missing_return, :extra_return]
    ]
  end

  defp description do
    "WhatsApp Web client for Elixir: pair by QR, send and receive messages, media, groups and " <>
      "polls. Pure Elixir, no database required. A port of the Go library whatsmeow."
  end

  defp package do
    [
      maintainers: ["nagieeb0"],
      licenses: ["MPL-2.0"],
      links: %{"GitHub" => @source_url, "Upstream (Go)" => "https://github.com/tulir/whatsmeow"},
      files:
        ~w(lib priv/argo priv/binary priv/repo .formatter.exs mix.exs README.md CHANGELOG.md LICENSE usage-rules.md)
    ]
  end

  defp docs do
    [
      main: "readme",
      source_ref: "v#{@version}",
      source_url: @source_url,
      extras: [
        "README.md",
        "GUIDE.md",
        "guide-phoenix.md",
        "guide-ash.md",
        "guide-jido.md",
        "usage-rules.md",
        "CHANGELOG.md"
      ],
      groups_for_modules: [
        "Public API": [Zagel, Zagel.Notifications],
        Session: [Zagel.Session, Zagel.Sessions.Supervisor],
        Pairing: [Zagel.Pair, Zagel.PairCode, Zagel.QRChannel],
        Messaging: [Zagel.Send, Zagel.Receipt, Zagel.Retry, Zagel.MsgSecret],
        Transport: ~r/^Zagel\.Transport/,
        Binary: ~r/^Zagel\.Binary/,
        Signal: ~r/^Zagel\.Signal/,
        Crypto: ~r/^Zagel\.Crypto/,
        Types: ~r/^Zagel\.Types/,
        Store: ~r/^Zagel\.Store/,
        AppState: ~r/^Zagel\.AppState/,
        Argo: ~r/^Zagel\.Argo/,
        Armadillo: [Zagel.Armadillo, Zagel.Armadillo.Envelope],
        Media: ~r/^Zagel\.Media/,
        Groups: [Zagel.Group, Zagel.Presence, Zagel.Call, Zagel.Newsletter],
        Proto: ~r/^Zagel\.Proto/
      ]
    ]
  end
end
