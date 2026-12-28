defmodule App.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      AppWeb.Telemetry,
      App.Repo,
      App.RateLimiter,
      {Task.Supervisor, name: App.TaskSupervisor},
      {DNSCluster, query: Application.get_env(:app, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: App.PubSub},
      # Start a worker by calling: App.Worker.start_link(arg)
      # {App.Worker, arg},
      # Start to serve requests, typically the last entry
      AppWeb.Endpoint,
      # MCP server. Anubis only starts once HTTP is serving; `:mcp_start`
      # (true in tests) forces it to start.
      {App.Mcp.Server,
       transport: {:streamable_http, start: Application.get_env(:app, :mcp_start)}}
    ]

    # Watches for applications that stopped reporting (off in tests).
    children =
      if Application.get_env(:app, :stale_watcher, true),
        do: children ++ [App.StaleWatcher],
        else: children

    # New security advisories appear without the inventory changing (off in tests).
    children =
      if App.Advisories.enabled?(),
        do: children ++ [App.AdvisoryWatcher],
        else: children

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: App.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    AppWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
