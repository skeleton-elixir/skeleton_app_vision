defmodule App.AdvisoryWatcher do
  @moduledoc "Refaz o cruzamento com o OSV de tempos em tempos (padrão: 12 h), para pegar avisos novos."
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
