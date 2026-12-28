defmodule App.AdvisoryWatcher do
  @moduledoc "Redoes the OSV match from time to time (default: every 12 h), to catch new advisories."
  use GenServer

  require Logger

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(_) do
    Process.send_after(self(), :check, :timer.minutes(2))
    {:ok, nil}
  end

  @impl true
  def handle_info(:check, state) do
    try do
      App.Advisories.check_all()
    rescue
      error -> Logger.warning("[advisories] #{Exception.message(error)}")
    end

    Process.send_after(self(), :check, :timer.hours(12))
    {:noreply, state}
  end
end
