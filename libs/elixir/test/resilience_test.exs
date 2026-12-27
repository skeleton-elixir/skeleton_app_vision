defmodule Skeleton.AppVision.ResilienceTest do
  @moduledoc """
  A regra do skeleton-app-vision: se o servidor estiver fora do ar, lento ou respondendo lixo, o único efeito
  numa aplicação é uma linha de Logger.error (que Sentry/AppSignal capturam). Nada levanta, nada trava,
  nada cai.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Skeleton.AppVision.{Config, Reporter}

  defp config(overrides \\ []) do
    struct!(
      %Config{
        enabled: true,
        otp_app: :skeleton_app_vision,
        environment: "test",
        url: "http://127.0.0.1:1",
        token: "avt_teste",
        heartbeat_interval_ms: 20,
        initial_delay_ms: 0,
        request_timeout_ms: 300
      },
      overrides
    )
  end

  defp start_reporter(config) do
    pid = start_supervised!({Reporter, config})
    Req.Test.allow(Skeleton.AppVision, self(), pid)
    pid
  end

  defp failures(pid), do: :sys.get_state(pid).failures

  # Espera (sem dormir às cegas) até a condição valer.
  defp wait_until(fun, timeout \\ 3_000) do
    deadline = System.monotonic_time(:millisecond) + timeout
    do_wait(fun, deadline)
  end

  defp do_wait(fun, deadline) do
    cond do
      fun.() ->
        :ok

      System.monotonic_time(:millisecond) > deadline ->
        flunk("a condição não ficou verdadeira a tempo")

      true ->
        receive do
        after
          10 -> do_wait(fun, deadline)
        end
    end
  end

  defp plug_config,
    do: config(url: "https://vision.test", req_options: [plug: {Req.Test, Skeleton.AppVision}])

  describe "servidor inalcançável" do
    test "porta fechada: o reporter segue vivo e tentando" do
      capture_log(fn ->
        pid = start_reporter(config())
        wait_until(fn -> failures(pid) >= 3 end)
        assert Process.alive?(pid)
      end)
    end

    test "DNS que não existe" do
      capture_log(fn ->
        pid = start_reporter(config(url: "http://servidor-que-nao-existe.invalid"))
        wait_until(fn -> failures(pid) >= 2 end)
        assert Process.alive?(pid)
      end)
    end

    test "aceita a conexão e nunca responde: o timeout corta, e rápido" do
      {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
      {:ok, port} = :inet.port(listener)
      on_exit(fn -> :gen_tcp.close(listener) end)

      capture_log(fn ->
        pid = start_reporter(config(url: "http://127.0.0.1:#{port}", initial_delay_ms: 60_000))

        {microseconds, result} = :timer.tc(fn -> Reporter.report_now() end)

        assert {:error, _} = result
        # request_timeout_ms é 300; com folga para a coleta do inventário
        assert microseconds < 3_000_000, "demorou #{div(microseconds, 1000)}ms"
        assert Process.alive?(pid)
      end)
    end
  end

  describe "o servidor (ou algo no caminho) responde algo estranho" do
    test "erro levantado dentro da requisição" do
      Req.Test.stub(Skeleton.AppVision, fn _conn -> raise "bum" end)

      capture_log(fn ->
        pid = start_reporter(plug_config())
        wait_until(fn -> failures(pid) >= 2 end)
        assert Process.alive?(pid)
      end)
    end

    test "exit dentro da requisição (que `rescue` não pega)" do
      Req.Test.stub(Skeleton.AppVision, fn _conn -> exit(:bum) end)

      capture_log(fn ->
        pid = start_reporter(plug_config())
        wait_until(fn -> failures(pid) >= 2 end)
        assert Process.alive?(pid)
      end)
    end

    test "throw dentro da requisição" do
      Req.Test.stub(Skeleton.AppVision, fn _conn -> throw(:bola) end)

      capture_log(fn ->
        pid = start_reporter(plug_config())
        wait_until(fn -> failures(pid) >= 2 end)
        assert Process.alive?(pid)
      end)
    end

    test "200 com HTML de proxy no lugar do JSON conta como falha" do
      Req.Test.stub(Skeleton.AppVision, fn conn ->
        Plug.Conn.send_resp(conn, 200, "<html>Bad Gateway</html>")
      end)

      capture_log(fn ->
        pid = start_reporter(plug_config())
        wait_until(fn -> failures(pid) >= 2 end)
        assert Process.alive?(pid)
      end)
    end

    test "500 com HTML" do
      Req.Test.stub(Skeleton.AppVision, fn conn ->
        Plug.Conn.send_resp(conn, 500, "<html>erro</html>")
      end)

      capture_log(fn ->
        pid = start_reporter(plug_config())
        wait_until(fn -> failures(pid) >= 2 end)
        assert Process.alive?(pid)
      end)
    end

    test "JSON sem o campo esperado" do
      Req.Test.stub(Skeleton.AppVision, fn conn -> Req.Test.json(conn, %{"ok" => true}) end)

      capture_log(fn ->
        pid = start_reporter(plug_config())
        wait_until(fn -> failures(pid) >= 2 end)
        assert Process.alive?(pid)
      end)
    end
  end

  describe "o que aparece no log (o que o Sentry/AppSignal veem)" do
    test "erro na 1ª falha e depois a cada 10ª; o resto fica em debug, sem inundar" do
      log =
        capture_log([level: :debug], fn ->
          pid = start_reporter(config())
          wait_until(fn -> failures(pid) >= 12 end)
        end)

      errors = Regex.scan(~r/\[error\].*não consegui falar com o servidor/, log)
      debugs = Regex.scan(~r/\[debug\].*não consegui falar com o servidor/, log)

      # falhas 1 e 11 viram erro (1, 11, 21...); as outras ficam em debug
      assert length(errors) == 2
      assert length(debugs) >= 9
      assert log =~ "nova tentativa em"
    end

    test "quando volta, avisa que voltou e zera a contagem" do
      {:ok, counter} = Agent.start_link(fn -> 0 end)

      Req.Test.stub(Skeleton.AppVision, fn conn ->
        if Agent.get_and_update(counter, &{&1, &1 + 1}) < 2 do
          Plug.Conn.send_resp(conn, 503, "fora")
        else
          conn
          |> Plug.Conn.put_status(201)
          |> Req.Test.json(%{"status" => "new", "fingerprint" => String.duplicate("a", 64)})
        end
      end)

      log =
        capture_log(fn ->
          pid = start_reporter(plug_config())
          wait_until(fn -> :sys.get_state(pid).fingerprint != nil end)
          assert failures(pid) == 0
        end)

      assert log =~ "voltou a falar com o servidor (depois de 2 falha(s))"
    end
  end

  describe "isolamento: nada disso pode alcançar a aplicação" do
    test "o reporter é :temporary: se morrer, o supervisor não reinicia nem cai" do
      assert Reporter.child_spec(config()).restart == :temporary

      {:ok, sup} =
        Supervisor.start_link([{Reporter, config(initial_delay_ms: 60_000)}],
          strategy: :one_for_one
        )

      [{_, reporter, _, _}] = Supervisor.which_children(sup)

      ref = Process.monitor(reporter)
      Process.exit(reporter, :kill)
      assert_receive {:DOWN, ^ref, :process, ^reporter, :killed}

      assert Process.alive?(sup)
      assert Supervisor.count_children(sup).active == 0
      Supervisor.stop(sup)
    end

    test "report_now com a lib inativa devolve erro, não levanta" do
      refute Process.whereis(Reporter)
      assert {:error, {:not_running, _}} = Reporter.report_now()
      assert {:error, {:not_running, _}} = Skeleton.AppVision.report_now()
    end

    test "iniciar a lib não bloqueia: init devolve na hora, o envio vem depois" do
      {microseconds, {:ok, pid}} =
        :timer.tc(fn -> Reporter.start_link(config(initial_delay_ms: 60_000)) end)

      assert microseconds < 100_000
      GenServer.stop(pid)
    end
  end
end
