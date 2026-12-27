defmodule Skeleton.AppVision.Reporter do
  @moduledoc """
  Processo que envia o inventário ao subir e depois só um heartbeat. Se o servidor não
  reconhece o fingerprint (`resend: true`), reenvia o inventário completo.

  ## A regra: reportar nunca pode causar erro na aplicação

  O skeleton-app-vision fora do ar, lento ou respondendo lixo tem um único efeito permitido: **uma linha de
  `Logger.error`** (que o Sentry e o AppSignal capturam) e nova tentativa depois. Para isso:

  - tudo roda neste processo, nunca no da aplicação, e nada é chamado de forma síncrona por ela;
  - erro, `exit` e `throw` são capturados em cada passo (`rescue` e `catch`);
  - o processo é `:temporary`: se, mesmo assim, ele morrer, o supervisor **não** tenta de novo (isso
    poderia estourar a intensidade de reinícios e, num release, derrubar a VM). A lib só fica quieta;
  - as requisições têm timeout curto, e a espera entre tentativas cresce (30s, 1min, 2min… até 15min);
  - o erro é registrado na 1ª falha e depois a cada 10ª, para não inundar o rastreador.
  """
  use GenServer, restart: :temporary
  require Logger

  alias Skeleton.AppVision.{Client, Collector, Config}

  @max_backoff :timer.minutes(15)
  # Registra como erro a 1ª falha e depois a cada N-ésima; as demais só em debug.
  @error_every 10

  def start_link(%Config{} = config),
    do: GenServer.start_link(__MODULE__, config, name: __MODULE__)

  @doc "Reenvia o inventário agora (síncrono). Devolve `:ok` ou `{:error, motivo}`; nunca levanta."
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

  # ── envio ───────────────────────────────────────────────────────────────

  defp do_report(%{config: config} = state) do
    payload = Collector.collect(config.otp_app, config.environment)

    case Client.ingest(config, payload) do
      {:ok, _status, %{"fingerprint" => fingerprint} = body} ->
        recovered(state)

        Logger.info(
          "[skeleton_app_vision] inventário enviado (#{body["status"]}, #{length(payload["components"])} componentes)"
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
        Logger.info("[skeleton_app_vision] servidor pediu o inventário de novo")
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

  # ── falha e recuperação ────────────────────────────────────────────────

  # Falhou: espera crescente, no máximo o intervalo do heartbeat. Registra e agenda.
  defp retry(%{config: config, failures: failures} = state, message, reason) do
    backoff = min(:timer.seconds(30) * Integer.pow(2, min(failures, 20)), @max_backoff)
    delay = min(backoff, max(config.heartbeat_interval_ms, config.initial_delay_ms))

    log_failure(failures, reason, delay)
    schedule(message, delay)
    %{state | failures: failures + 1}
  end

  defp log_failure(failures, reason, delay) do
    text =
      "[skeleton_app_vision] não consegui falar com o servidor (#{inspect_reason(reason)}); nova tentativa em #{div(delay, 1000)}s"

    if rem(failures, @error_every) == 0 do
      # Uma única linha de erro: é o que o Sentry/AppSignal capturam. Nada mais acontece.
      Logger.error(text, skeleton_app_vision: :unreachable, failures: failures + 1)
    else
      Logger.debug(text)
    end
  end

  defp recovered(%{failures: failures}) when failures > 0,
    do:
      Logger.info(
        "[skeleton_app_vision] voltou a falar com o servidor (depois de #{failures} falha(s))"
      )

  defp recovered(_state), do: :ok

  defp inspect_reason({:http, status, _body}), do: "HTTP #{status}"
  defp inspect_reason(%{__exception__: true} = e), do: Exception.message(e)
  defp inspect_reason(other), do: inspect(other)

  defp schedule(message, delay), do: Process.send_after(self(), message, delay)
end
