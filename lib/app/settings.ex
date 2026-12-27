defmodule App.Settings do
  @moduledoc """
  Configurações editáveis pela tela (webhook de aviso, o que avisar, prazo de silêncio). O valor da tela
  vale; se não houver, vale a variável de ambiente; se também não houver, o padrão.
  """
  alias App.Repo
  alias App.Settings.Setting

  def get(key) when is_binary(key) do
    case Repo.get(Setting, key) do
      %Setting{value: value} -> value
      nil -> nil
    end
  end

  def put(key, nil), do: delete(key)

  def put(key, value) when is_binary(key) do
    Repo.insert!(%Setting{key: key, value: to_string(value)},
      on_conflict: {:replace, [:value]},
      conflict_target: :key
    )

    :ok
  end

  def delete(key) do
    case Repo.get(Setting, key) do
      nil -> :ok
      setting -> Repo.delete!(setting) && :ok
    end
  end

  @doc "URL do webhook de aviso: a da tela, ou a da variável `NOTIFY_WEBHOOK_URL`."
  def webhook_url do
    blank_to_nil(get("webhook_url")) ||
      blank_to_nil(Application.get_env(:app, :notify_webhook_url))
  end

  @doc "De onde vem a URL: `:screen`, `:env` ou `nil`."
  def webhook_source do
    cond do
      blank_to_nil(get("webhook_url")) -> :screen
      blank_to_nil(Application.get_env(:app, :notify_webhook_url)) -> :env
      true -> nil
    end
  end

  def notify_findings?, do: get("notify_findings") != "false"
  def notify_stale?, do: get("notify_stale") != "false"

  def stale_after_hours do
    with value when is_binary(value) <- get("stale_after_hours"),
         {hours, ""} <- Integer.parse(value) do
      hours
    else
      _ -> Application.get_env(:app, :stale_after_hours) || 6
    end
  end

  @history_days 30

  @doc "For how many days the previous states of each environment are kept."
  def history_days do
    with value when is_binary(value) <- get("history_days"),
         {days, ""} <- Integer.parse(value) do
      days
    else
      _ -> @history_days
    end
  end

  @doc "Mostra só o começo e o fim da URL: ela costuma conter o segredo do webhook."
  def mask(nil), do: nil

  def mask(url) do
    case URI.parse(url) do
      %URI{host: host} when is_binary(host) ->
        tail = String.slice(url, -4, 4)
        "#{host}/…#{tail}"

      _ ->
        "…" <> String.slice(url, -4, 4)
    end
  end

  defp blank_to_nil(nil), do: nil

  defp blank_to_nil(value) do
    case String.trim(value) do
      "" -> nil
      v -> v
    end
  end
end
