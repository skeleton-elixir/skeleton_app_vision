defmodule Skeleton.AppVision.Application do
  @moduledoc false
  use Application
  require Logger

  @impl true
  def start(_type, _args) do
    config = Skeleton.AppVision.Config.load()

    children =
      case Skeleton.AppVision.Config.check(config) do
        :ok ->
          [{Skeleton.AppVision.Reporter, config}]

        {:skip, reason} ->
          Logger.info("[skeleton_app_vision] inactive: #{reason}")
          []
      end

    Supervisor.start_link(children, strategy: :one_for_one, name: Skeleton.AppVision.Supervisor)
  end
end
