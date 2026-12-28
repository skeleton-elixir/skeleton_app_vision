defmodule App.RateLimiter do
  @moduledoc """
  Fixed-window request limit, in memory (ETS). Protects `/api` and `/mcp` from a leaked token or an
  application stuck in a loop. State is lost on restart, which is acceptable: the limit is for protection, not billing.
  """
  use GenServer

  @table :app_rate_limiter
  @sweep_ms 60_000

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc """
  Counts a request of `key` in the current window. `{:ok, remaining}` or `{:error, retry_after_seconds}`.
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
    # Windows of up to 1h: a bucket older than 2h no longer counts for anyone.
    oldest = div(System.system_time(:second) - 7200, 60)
    :ets.select_delete(@table, [{{{:_, :"$1"}, :_}, [{:<, :"$1", oldest}], [true]}])
    schedule()
    {:noreply, state}
  end

  defp schedule, do: Process.send_after(self(), :sweep, @sweep_ms)
end
