defmodule App.StaleWatcher do
  @moduledoc """
  Avisa quando uma aplicação Elixir para de reportar. A lib Elixir manda um sinal de vida a cada 15 minutos;
  silêncio por horas significa app fora do ar ou lib quebrada. Só vale para Elixir: as libs de React rodam
  no build, então ficam semanas sem reportar por motivo nenhum. Cada parada gera um aviso só; quando a
  aplicação volta, o marcador é limpo.
  """
  use GenServer

  import Ecto.Query

  require Logger

  alias App.{Notifier, Repo}
  alias App.Inventory.Project

  @every_ms :timer.minutes(30)

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(_) do
    Process.send_after(self(), :check, @every_ms)
    {:ok, nil}
  end

  @impl true
  def handle_info(:check, state) do
    # Uma falha aqui nunca derruba nada: o pior caso é não avisar nesta rodada.
    try do
      check()
    rescue
      error -> Logger.warning("[stale_watcher] #{Exception.message(error)}")
    end

    Process.send_after(self(), :check, @every_ms)
    {:noreply, state}
  end

  @doc "Confere agora e avisa. Devolve quantas aplicações foram avisadas."
  def check(now \\ DateTime.utc_now()) do
    hours = App.Settings.stale_after_hours()
    limit = DateTime.add(now, -hours * 3600, :second)

    stale =
      if App.Settings.notify_stale?() do
        Project
        |> where(
          [p],
          p.stack == "elixir" and p.notify == true and not is_nil(p.last_seen_at) and
            p.last_seen_at < ^limit and is_nil(p.stale_notified_at)
        )
        |> Repo.all()
      else
        []
      end

    Enum.each(stale, fn project ->
      Notifier.notify(message(project, now))

      project
      |> Ecto.Changeset.change(stale_notified_at: DateTime.truncate(now, :second))
      |> Repo.update!()
    end)

    length(stale)
  end

  defp message(project, now) do
    hours = div(DateTime.diff(now, project.last_seen_at, :second), 3600)

    "⚠️ #{project.name} (#{project.environment}) não reporta há #{hours} h. " <>
      "Pode estar fora do ar, ou a lib do skeleton-app-vision parou. #{AppWeb.Endpoint.url()}/"
  end
end
