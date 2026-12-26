defmodule Zagel.Application do
  @moduledoc false
  use Application

  @impl true
  def start(_type, _args) do
    children = children(Zagel.Config.postgres?())

    # **`:one_for_one`, and headroom.**
    #
    # This was `:rest_for_one` with `Zagel.Repo` as child number one, which
    # means a Repo supervisor exit restarted the Registry, the session
    # DynamicSupervisor and every live session with it. Sessions die with
    # `:shutdown` in that sweep, and `restart: :transient` does not bring them
    # back — so a database hiccup silently ended every WhatsApp connection on
    # the node and only a host application's own watchdog would notice.
    #
    # Nothing in the list actually depends on a *restarted* Repo the way
    # `:rest_for_one` assumes: the sessions hold no Repo state between calls,
    # they check out a connection per query like everything else.
    #
    # And the default intensity is three restarts in five seconds. Exceeding it
    # terminates `:zagel`, which as a permanent application in a release
    # halts the whole VM — so a brief database outage took the container down
    # rather than degrading one account.
    opts = [
      strategy: :one_for_one,
      name: Zagel.Supervisor,
      max_restarts: 30,
      max_seconds: 60
    ]

    Supervisor.start_link(children, opts)
  end

  defp children(postgres?) do
    if(postgres?, do: [Zagel.Repo], else: []) ++
      finch() ++
      [
        Zagel.Telemetry,
        {Phoenix.PubSub, name: Zagel.PubSub},
        {Registry,
         keys: :unique, name: Zagel.Sessions.Registry, partitions: System.schedulers_online()},
        {DynamicSupervisor, name: Zagel.Sessions.Supervisor, strategy: :one_for_one},
        {Task.Supervisor, name: Zagel.Media.TaskSup},
        {Task.Supervisor, name: Zagel.Sessions.TaskSup},
        Zagel.Retry.RecentCache,
        Zagel.Media.HKDFCache,
        Zagel.User.DeviceCache,
        Zagel.WAVersion.Refresher
      ]
  end

  # Media goes over HTTP. A host with its own pool names it in `:finch_name`; ours stays off then.
  defp finch do
    if Application.get_env(:zagel, :finch_name), do: [], else: [{Finch, name: Zagel.Finch}]
  end
end
