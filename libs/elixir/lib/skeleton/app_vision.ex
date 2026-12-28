defmodule Skeleton.AppVision do
  @moduledoc """
  skeleton-app-vision client: on boot, sends the application's inventory (dependencies, runtime, operating
  system) and keeps a light heartbeat.

  ## Installation

      {:skeleton_app_vision, github: "skeleton-elixir/skeleton_app_vision", sparse: "libs/elixir", tag: "v0.1.0"}

  ## Configuration

      # config/runtime.exs
      config :skeleton_app_vision,
        otp_app: :my_app,                          # required: the app that will be inventoried
        token: System.get_env("SKELETON_APP_VISION_TOKEN")  # the application's avt_... token

  `token` is also read from `SKELETON_APP_VISION_TOKEN`, and your server's address comes from `url:` or
  `SKELETON_APP_VISION_URL`. Without both (or with `enabled: false`) the lib does nothing, which is right for
  dev and test.

  The **environment** (`dev`, `staging`, `production`...) is reported by the lib itself, so **one token serves
  every environment** of the application. It works it out on its own (`dev` when running with `mix`,
  `production` in a release) and you can force it with `config :skeleton_app_vision, environment: "staging"` or
  the `SKELETON_APP_VISION_ENV` variable.

  The lib never takes the application down: network failures become a log line and a retry.
  Nothing but names and versions is sent: never source code, environment variables or config.
  """

  @doc "The inventory that would be sent now (useful for debugging)."
  def inventory(otp_app \\ nil) do
    config = Skeleton.AppVision.Config.load()
    Skeleton.AppVision.Collector.collect(otp_app || config.otp_app, config.environment)
  end

  @doc "Resends the inventory right away (synchronous). Returns `:ok` or `{:error, reason}`."
  def report_now, do: Skeleton.AppVision.Reporter.report_now()
end
