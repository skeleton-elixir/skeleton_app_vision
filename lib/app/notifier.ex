defmodule App.Notifier do
  @moduledoc """
  Active alert through a webhook (JSON `{"text": ..., "content": ...}`): works with Slack, Discord, n8n and
  the like. Without `NOTIFY_WEBHOOK_URL` it does nothing. It never gets in the caller's way: it runs in the
  background and any failure becomes just a log warning.
  """
  use Gettext, backend: AppWeb.Gettext
  require Logger

  @doc "Sends the message. Always `:ok` (including when no webhook is configured)."
  def notify(text) when is_binary(text) do
    case App.Settings.webhook_url() do
      url when is_binary(url) -> dispatch(url, text)
      _ -> :ok
    end
  end

  @doc """
  Sends a test message and returns the result (synchronous): `:ok` or `{:error, reason}`. Uses the given
  URL (to test before saving) or the configured one.
  """
  def send_test(url \\ nil) do
    case url || App.Settings.webhook_url() do
      nil ->
        {:error, gettext("No webhook configured.")}

      url ->
        message =
          "✅ " <>
            gettext("skeleton-app-vision test: alerts arrive here.") <>
            " #{AppWeb.Endpoint.url()}/"

        with {:error, failure} <- deliver(url, message) do
          {:error, describe(failure)}
        end
    end
  end

  defp dispatch(url, text) do
    if Application.get_env(:app, :notify_async, true) do
      Task.Supervisor.start_child(App.TaskSupervisor, fn -> post(url, text) end)
      :ok
    else
      post(url, text)
    end
  end

  defp post(url, text) do
    case deliver(url, text) do
      :ok -> :ok
      # Logs are always English, whatever the locale.
      {:error, {:status, status}} -> Logger.warning("[notifier] webhook answered HTTP #{status}")
      {:error, {:failed, detail}} -> Logger.warning("[notifier] webhook failed: #{detail}")
    end

    :ok
  end

  defp describe({:status, status}),
    do: gettext("the webhook answered HTTP %{status}", status: status)

  defp describe({:failed, detail}), do: gettext("the webhook failed: %{detail}", detail: detail)

  defp deliver(url, text) do
    options =
      [json: %{text: text, content: text}, receive_timeout: 5_000, retry: false] ++
        Application.get_env(:app, :notify_req_options, [])

    case Req.post(url, options) do
      {:ok, %{status: status}} when status in 200..299 -> :ok
      {:ok, %{status: status}} -> {:error, {:status, status}}
      {:error, reason} -> {:error, {:failed, inspect(reason)}}
    end
  rescue
    error -> {:error, {:failed, Exception.message(error)}}
  end
end
