defmodule App.StaleWatcher do
  @moduledoc """
  Alerts when an Elixir application stops reporting. The Elixir lib sends a heartbeat every 15 minutes;
  hours of silence mean the app is down or the lib is broken. Elixir only: the React libs run at build
  time, so they go weeks without reporting for no reason. Each outage produces a single alert; when the
  application comes back, the marker is cleared.
  """
  use GenServer
  use Gettext, backend: AppWeb.Gettext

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
    # A failure here never takes anything down: the worst case is no alert this round.
    try do
      check()
    rescue
      error -> Logger.warning("[stale_watcher] #{Exception.message(error)}")
    end

    Process.send_after(self(), :check, @every_ms)
    {:noreply, state}
  end

  @doc "Checks now and alerts. Returns how many applications were alerted."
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

    "⚠️ " <>
      gettext("%{name} (%{environment}) has not reported for %{hours} h.",
        name: project.name,
        environment: project.environment,
        hours: hours
      ) <>
      " " <>
      gettext("It may be down, or the skeleton-app-vision lib may have stopped.") <>
      " #{AppWeb.Endpoint.url()}/"
  end
end
