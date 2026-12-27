defmodule App.RateLimiter do
  @moduledoc """
  Limite de requisições por janela fixa, em memória (ETS). Protege `/api` e `/mcp` de um token vazado ou de uma
  aplicação em loop. O estado se perde ao reiniciar, o que é aceitável: o limite é de proteção, não de cobrança.
  """
  use GenServer

  @table :app_rate_limiter
  @sweep_ms 60_000

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc """
  Conta uma requisição de `key` na janela atual. `{:ok, restantes}` ou `{:error, retry_after_segundos}`.
  """
  def hit(key, limit, window_seconds) do
    now = System.system_time(:second)
    bucket = div(now, window_seconds)
    count = :ets.update_counter(@table, {key, bucket}, {2, 1}, {{key, bucket}, 0})

    if count <= limit,
      do: {:ok, limit - count},
      else: {:error, (bucket + 1) * window_seconds - now}
  end

  @impl true
  def init(_) do
    :ets.new(@table, [:named_table, :public, :set, write_concurrency: true])
    schedule()
    {:ok, nil}
  end

  @impl true
  def handle_info(:sweep, state) do
    # Janelas de até 1h: o que tem mais de 2h de bucket já não conta para ninguém.
    oldest = div(System.system_time(:second) - 7200, 60)
    :ets.select_delete(@table, [{{{:_, :"$1"}, :_}, [{:<, :"$1", oldest}], [true]}])
    schedule()
    {:noreply, state}
  end

  defp schedule, do: Process.send_after(self(), :sweep, @sweep_ms)
end
