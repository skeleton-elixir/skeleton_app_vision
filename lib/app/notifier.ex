defmodule App.Notifier do
  @moduledoc """
  Aviso ativo por webhook (JSON `{"text": ..., "content": ...}`): funciona com Slack, Discord, n8n e
  similares. Sem `NOTIFY_WEBHOOK_URL`, não faz nada. Nunca atrapalha quem chamou: roda em segundo plano
  e qualquer falha vira só um aviso no log.
  """
  require Logger

  @doc "Envia a mensagem. `:ok` sempre (inclusive sem webhook configurado)."
  def notify(text) when is_binary(text) do
    case App.Settings.webhook_url() do
      url when is_binary(url) -> dispatch(url, text)
      _ -> :ok
    end
  end

  @doc """
  Manda uma mensagem de teste e devolve o resultado (síncrono): `:ok` ou `{:error, motivo}`. Usa a URL
  informada (para testar antes de salvar) ou a configurada.
  """
  def send_test(url \\ nil) do
    case url || App.Settings.webhook_url() do
      nil ->
        {:error, "Nenhum webhook configurado."}

      url ->
        deliver(
          url,
          "✅ Teste do skeleton-app-vision: os avisos chegam aqui. #{AppWeb.Endpoint.url()}/"
        )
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
      {:error, reason} -> Logger.warning("[notifier] #{reason}")
    end

    :ok
  end

  defp deliver(url, text) do
    options =
      [json: %{text: text, content: text}, receive_timeout: 5_000, retry: false] ++
        Application.get_env(:app, :notify_req_options, [])

    case Req.post(url, options) do
      {:ok, %{status: status}} when status in 200..299 -> :ok
      {:ok, %{status: status}} -> {:error, "o webhook respondeu HTTP #{status}"}
      {:error, reason} -> {:error, "o webhook falhou: #{inspect(reason)}"}
    end
  rescue
    error -> {:error, "o webhook falhou: #{Exception.message(error)}"}
  end
end
