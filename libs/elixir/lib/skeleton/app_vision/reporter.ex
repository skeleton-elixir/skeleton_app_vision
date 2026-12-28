defmodule Skeleton.AppVision.Reporter do
  @moduledoc """
  Process that sends the inventory on boot and afterwards only a heartbeat. If the server does not recognise
  the fingerprint (`resend: true`), it sends the whole inventory again.

  ## The rule: reporting must never cause an error in the application

  skeleton-app-vision being down, slow or answering garbage has a single allowed effect: **one `Logger.error`
  line** (which Sentry and AppSignal capture) and a retry later. To that end:

  - everything runs in this process, never in the application's, and the application calls nothing synchronously;
  - errors, `exit` and `throw` are caught at every step (`rescue` and `catch`);
  - the process is `:temporary`: if it dies anyway, the supervisor does **not** restart it (that could exceed
    the restart intensity and, in a release, take the VM down). The lib just goes quiet;
  - requests have a short timeout, and the wait between attempts grows (30s, 1min, 2min… up to 15min);
  - the error is logged on the 1st failure and then every 10th, so the error tracker is not flooded.
  """
  use GenServer, restart: :temporary
  require Logger

  alias Skeleton.AppVision.{Client, Collector, Config}

  @max_backoff :timer.minutes(15)
  # Logs the 1st failure as an error and then every Nth one; the others only at debug.
  @error_every 10

  def start_link(%Config{} = config),
    do: GenServer.start_link(__MODULE__, config, name: __MODULE__)

  @doc "Resends the inventory now (synchronous). Returns `:ok` or `{:error, reason}`; never raises."
  def report_now do
    GenServer.call(__MODULE__, :report_now, 30_000)
  catch
    :exit, reason -> {:error, {:not_running, reason}}
  end

  @impl true
  def init(%Config{} = config) do
    Process.send_after(self(), :report, config.initial_delay_ms)
    {:ok, %{config: config, fingerprint: nil, failures: 0}}
  end

  @impl true
  def handle_info(:report, state), do: {:noreply, state |> do_report() |> elem(1)}
  def handle_info(:heartbeat, state), do: {:noreply, heartbeat(state)}
  def handle_info(_other, state), do: {:noreply, state}

  @impl true
  def handle_call(:report_now, _from, state) do
    {result, state} = do_report(state)
    {:reply, result, state}
  end

  # ── sending ───────────────────────────────────────────────────────────────

  defp do_report(%{config: config} = state) do
    payload = Collector.collect(config.otp_app, config.environment)

    case Client.ingest(config, payload) do
      {:ok, _status, %{"fingerprint" => fingerprint} = body} ->
        recovered(state)

        Logger.info(
          "[skeleton_app_vision] inventory sent (#{body["status"]}, #{length(payload["components"])} components)"
        )

        schedule(:heartbeat, config.heartbeat_interval_ms)
        {:ok, %{state | fingerprint: fingerprint, failures: 0}}

      {:error, reason} ->
        {{:error, reason}, retry(state, :report, reason)}

      other ->
        {{:error, other}, retry(state, :report, {:unexpected_response, other})}
    end
  rescue
    exception -> {{:error, exception}, retry(state, :report, exception)}
  catch
    kind, reason -> {{:error, {kind, reason}}, retry(state, :report, {kind, reason})}
  end

  defp heartbeat(%{config: config} = state) do
    case Client.heartbeat(config, state.fingerprint) do
      {:ok, _status, %{"resend" => true}} ->
        Logger.info("[skeleton_app_vision] the server asked for the inventory again")
        state |> do_report() |> elem(1)

      {:ok, _status, _body} ->
        recovered(state)
        schedule(:heartbeat, config.heartbeat_interval_ms)
        %{state | failures: 0}

      {:error, reason} ->
        retry(state, :heartbeat, reason)
    end
  rescue
    exception -> retry(state, :heartbeat, exception)
  catch
    kind, reason -> retry(state, :heartbeat, {kind, reason})
  end

  # ── failure and recovery ────────────────────────────────────────────────

  # It failed: growing wait, at most the heartbeat interval. Logs and schedules.
  defp retry(%{config: config, failures: failures} = state, message, reason) do
    backoff = min(:timer.seconds(30) * Integer.pow(2, min(failures, 20)), @max_backoff)
    delay = min(backoff, max(config.heartbeat_interval_ms, config.initial_delay_ms))

    log_failure(failures, reason, delay)
    schedule(message, delay)
    %{state | failures: failures + 1}
  end

  defp log_failure(failures, reason, delay) do
    text =
      "[skeleton_app_vision] could not reach the server (#{inspect_reason(reason)}); retrying in #{div(delay, 1000)}s"

    if rem(failures, @error_every) == 0 do
      # A single error line: that is what Sentry/AppSignal capture. Nothing else happens.
      Logger.error(text, skeleton_app_vision: :unreachable, failures: failures + 1)
    else
      Logger.debug(text)
    end
  end

  defp recovered(%{failures: failures}) when failures > 0,
    do:
      Logger.info("[skeleton_app_vision] reached the server again (after #{failures} failure(s))")

  defp recovered(_state), do: :ok

  defp inspect_reason({:http, status, _body}), do: "HTTP #{status}"
  defp inspect_reason(%{__exception__: true} = e), do: Exception.message(e)
  defp inspect_reason(other), do: inspect(other)

  defp schedule(message, delay), do: Process.send_after(self(), message, delay)
end
