defmodule App.Settings do
  @moduledoc """
  Settings editable on screen (alert webhook, what to alert on, silence period). The on-screen value
  wins; without one, the environment variable; without that either, the default.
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

  @doc "Alert webhook URL: the on-screen one, or the `NOTIFY_WEBHOOK_URL` variable."
  def webhook_url do
    blank_to_nil(get("webhook_url")) ||
      blank_to_nil(Application.get_env(:app, :notify_webhook_url))
  end

  @doc "Where the URL comes from: `:screen`, `:env` or `nil`."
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

  @history_versions 10
  @max_history_versions 100

  @doc "How many versions of each environment are kept, the current one included."
  def history_versions do
    with value when is_binary(value) <- get("history_versions"),
         {versions, ""} when versions in 1..@max_history_versions <- Integer.parse(value) do
      versions
    else
      _ -> @history_versions
    end
  end

  def max_history_versions, do: @max_history_versions

  @doc "Shows only the start and end of the URL: it usually contains the webhook secret."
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
