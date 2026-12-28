defmodule Skeleton.AppVision.Config do
  @moduledoc false

  @enforce_keys [:enabled, :otp_app, :url, :token]
  defstruct [
    :enabled,
    :otp_app,
    :url,
    :token,
    environment: "production",
    request_timeout_ms: 10_000,
    heartbeat_interval_ms: :timer.minutes(15),
    initial_delay_ms: 5_000,
    req_options: []
  ]

  def load do
    env = &Application.get_env(:skeleton_app_vision, &1)

    %__MODULE__{
      enabled: env.(:enabled) != false,
      otp_app: env.(:otp_app),
      url: url(env.(:url)),
      token: env.(:token) || System.get_env("SKELETON_APP_VISION_TOKEN"),
      environment: environment(env.(:environment)),
      heartbeat_interval_ms: env.(:heartbeat_interval_ms) || :timer.minutes(15),
      initial_delay_ms: env.(:initial_delay_ms) || 5_000,
      request_timeout_ms: env.(:request_timeout_ms) || 10_000,
      req_options: env.(:req_options) || []
    }
  end

  @doc "`:ok` if it can run; otherwise `{:skip, reason}` (the lib simply does not start)."
  def check(%__MODULE__{enabled: false}), do: {:skip, "disabled (enabled: false)"}

  def check(%__MODULE__{otp_app: nil}),
    do: {:skip, "missing `config :skeleton_app_vision, otp_app: :your_app`"}

  def check(%__MODULE__{url: nil}), do: {:skip, "SKELETON_APP_VISION_URL is missing"}

  def check(%__MODULE__{token: t}) when t in [nil, ""],
    do: {:skip, "SKELETON_APP_VISION_TOKEN is missing"}

  def check(%__MODULE__{}), do: :ok

  # Environment this instance reports. Priority: `config :skeleton_app_vision, environment:`, then the
  # SKELETON_APP_VISION_ENV variable, then Mix.env() (only exists when running with `mix`: becomes "dev"), and
  # finally "production" (a release has no Mix).
  defp environment(configured) do
    [configured, System.get_env("SKELETON_APP_VISION_ENV"), mix_env()]
    |> Enum.map(&blank_to_nil/1)
    |> Enum.find("production", & &1)
  end

  defp mix_env do
    if Code.ensure_loaded?(Mix) and function_exported?(Mix, :env, 0), do: to_string(Mix.env())
  end

  defp blank_to_nil(nil), do: nil

  defp blank_to_nil(value) do
    case value |> to_string() |> String.trim() do
      "" -> nil
      v -> v
    end
  end

  # Your server's address: `config :skeleton_app_vision, url:` or SKELETON_APP_VISION_URL. Without it the lib does not start.
  defp url(configured) do
    [configured, System.get_env("SKELETON_APP_VISION_URL")]
    |> Enum.map(&blank_to_nil/1)
    |> Enum.find(& &1)
    |> case do
      nil -> nil
      url -> String.trim_trailing(url, "/")
    end
  end
end
