defmodule Skeleton.AppVision.ResilienceTest do
  @moduledoc """
  The skeleton-app-vision rule: if the server is down, slow or answering garbage, the only effect on an
  application is one Logger.error line (which Sentry/AppSignal capture). Nothing raises, nothing hangs,
  nothing crashes.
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
        token: "avt_test",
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

  # Waits (without sleeping blindly) until the condition holds.
  defp wait_until(fun, timeout \\ 3_000) do
    deadline = System.monotonic_time(:millisecond) + timeout
    do_wait(fun, deadline)
  end

  defp do_wait(fun, deadline) do
    cond do
      fun.() ->
        :ok

      System.monotonic_time(:millisecond) > deadline ->
        flunk("the condition did not become true in time")

      true ->
        receive do
        after
          10 -> do_wait(fun, deadline)
        end
    end
  end

  defp plug_config,
    do: config(url: "https://vision.test", req_options: [plug: {Req.Test, Skeleton.AppVision}])

  describe "unreachable server" do
    test "closed port: the reporter stays alive and retrying" do
      capture_log(fn ->
        pid = start_reporter(config())
        wait_until(fn -> failures(pid) >= 3 end)
        assert Process.alive?(pid)
      end)
    end

    test "nonexistent DNS" do
      capture_log(fn ->
        pid = start_reporter(config(url: "http://no-such-server.invalid"))
        wait_until(fn -> failures(pid) >= 2 end)
        assert Process.alive?(pid)
      end)
    end

    test "accepts the connection and never answers: the timeout cuts it, fast" do
      {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
      {:ok, port} = :inet.port(listener)
      on_exit(fn -> :gen_tcp.close(listener) end)

      capture_log(fn ->
        pid = start_reporter(config(url: "http://127.0.0.1:#{port}", initial_delay_ms: 60_000))

        {microseconds, result} = :timer.tc(fn -> Reporter.report_now() end)

        assert {:error, _} = result
        # request_timeout_ms is 300; with slack for collecting the inventory
        assert microseconds < 3_000_000, "took #{div(microseconds, 1000)}ms"
        assert Process.alive?(pid)
      end)
    end
  end

  describe "the server (or something on the way) answers something odd" do
    test "error raised inside the request" do
      Req.Test.stub(Skeleton.AppVision, fn _conn -> raise "boom" end)

      capture_log(fn ->
        pid = start_reporter(plug_config())
        wait_until(fn -> failures(pid) >= 2 end)
        assert Process.alive?(pid)
      end)
    end

    test "exit inside the request (which `rescue` does not catch)" do
      Req.Test.stub(Skeleton.AppVision, fn _conn -> exit(:boom) end)

      capture_log(fn ->
        pid = start_reporter(plug_config())
        wait_until(fn -> failures(pid) >= 2 end)
        assert Process.alive?(pid)
      end)
    end

    test "throw inside the request" do
      Req.Test.stub(Skeleton.AppVision, fn _conn -> throw(:ball) end)

      capture_log(fn ->
        pid = start_reporter(plug_config())
        wait_until(fn -> failures(pid) >= 2 end)
        assert Process.alive?(pid)
      end)
    end

    test "200 with proxy HTML instead of JSON counts as a failure" do
      Req.Test.stub(Skeleton.AppVision, fn conn ->
        Plug.Conn.send_resp(conn, 200, "<html>Bad Gateway</html>")
      end)

      capture_log(fn ->
        pid = start_reporter(plug_config())
        wait_until(fn -> failures(pid) >= 2 end)
        assert Process.alive?(pid)
      end)
    end

    test "500 with HTML" do
      Req.Test.stub(Skeleton.AppVision, fn conn ->
        Plug.Conn.send_resp(conn, 500, "<html>error</html>")
      end)

      capture_log(fn ->
        pid = start_reporter(plug_config())
        wait_until(fn -> failures(pid) >= 2 end)
        assert Process.alive?(pid)
      end)
    end

    test "JSON without the expected field" do
      Req.Test.stub(Skeleton.AppVision, fn conn -> Req.Test.json(conn, %{"ok" => true}) end)

      capture_log(fn ->
        pid = start_reporter(plug_config())
        wait_until(fn -> failures(pid) >= 2 end)
        assert Process.alive?(pid)
      end)
    end
  end

  describe "what shows up in the log (what Sentry/AppSignal see)" do
    test "error on the 1st failure and then every 10th; the rest stays at debug, no flooding" do
      log =
        capture_log([level: :debug], fn ->
          pid = start_reporter(config())
          wait_until(fn -> failures(pid) >= 12 end)
        end)

      errors = Regex.scan(~r/\[error\].*could not reach the server/, log)
      debugs = Regex.scan(~r/\[debug\].*could not reach the server/, log)

      # failures 1 and 11 become errors (1, 11, 21...); the others stay at debug
      assert length(errors) == 2
      assert length(debugs) >= 9
      assert log =~ "retrying in"
    end

    test "when it comes back, says so and resets the count" do
      {:ok, counter} = Agent.start_link(fn -> 0 end)

      Req.Test.stub(Skeleton.AppVision, fn conn ->
        if Agent.get_and_update(counter, &{&1, &1 + 1}) < 2 do
          Plug.Conn.send_resp(conn, 503, "down")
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

      assert log =~ "reached the server again (after 2 failure(s))"
    end
  end

  describe "isolation: none of this may reach the application" do
    test "the reporter is :temporary: if it dies, the supervisor neither restarts it nor falls" do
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

    test "report_now with the lib inactive returns an error, does not raise" do
      refute Process.whereis(Reporter)
      assert {:error, {:not_running, _}} = Reporter.report_now()
      assert {:error, {:not_running, _}} = Skeleton.AppVision.report_now()
    end

    test "starting the lib does not block: init returns at once, sending comes later" do
      {microseconds, {:ok, pid}} =
        :timer.tc(fn -> Reporter.start_link(config(initial_delay_ms: 60_000)) end)

      assert microseconds < 100_000
      GenServer.stop(pid)
    end
  end
end
