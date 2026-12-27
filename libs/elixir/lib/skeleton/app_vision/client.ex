defmodule Skeleton.AppVision.Client do
  @moduledoc false

  alias Skeleton.AppVision.Config

  def ingest(%Config{} = config, payload), do: post(config, "/api/ingest", payload)

  def heartbeat(%Config{} = config, fingerprint),
    do:
      post(config, "/api/heartbeat", %{
        "fingerprint" => fingerprint,
        "environment" => config.environment
      })

  defp post(config, path, body) do
    options =
      [
        url: config.url <> path,
        method: :post,
        json: body,
        auth: {:bearer, config.token},
        receive_timeout: config.request_timeout_ms,
        connect_options: [timeout: min(config.request_timeout_ms, 5_000)],
        retry: false
      ] ++ config.req_options

    case Req.request(options) do
      {:ok, %Req.Response{status: status, body: body}} when status in 200..299 ->
        {:ok, status, body}

      {:ok, %Req.Response{status: status, body: body}} ->
        {:error, {:http, status, body}}

      {:error, exception} ->
        {:error, exception}
    end
  end
end
