defmodule Skeleton.AppVision.ReporterTest do
  use ExUnit.Case, async: false

  alias Skeleton.AppVision.{Config, Reporter}

  @fingerprint String.duplicate("a", 64)

  setup do
    test_pid = self()

    config = %Config{
      enabled: true,
      otp_app: :skeleton_app_vision,
      environment: "staging",
      url: "https://vision.test",
      token: "avt_test_token",
      heartbeat_interval_ms: 50,
      initial_delay_ms: 0,
      req_options: [plug: {Req.Test, Skeleton.AppVision}]
    }

    %{config: config, test_pid: test_pid}
  end

  defp start_reporter(config) do
    pid = start_supervised!({Reporter, config})
    Req.Test.allow(Skeleton.AppVision, self(), pid)
    pid
  end

  test "on boot sends the inventory with the token and then only heartbeats", %{
    config: config,
    test_pid: test_pid
  } do
    Req.Test.stub(Skeleton.AppVision, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)

      send(
        test_pid,
        {:request, conn.request_path, Plug.Conn.get_req_header(conn, "authorization"),
         Jason.decode!(body)}
      )

      case conn.request_path do
        "/api/ingest" ->
          conn
          |> Plug.Conn.put_status(201)
          |> Req.Test.json(%{"status" => "new", "fingerprint" => @fingerprint})

        "/api/heartbeat" ->
          Req.Test.json(conn, %{"status" => "ok", "resend" => false})
      end
    end)

    start_reporter(config)

    assert_receive {:request, "/api/ingest", ["Bearer avt_test_token"], payload}, 1_000
    assert payload["components"] != []
    assert payload["environment"] == "staging"
    assert payload["os"]["name"] != ""

    assert_receive {:request, "/api/heartbeat", _,
                    %{"fingerprint" => @fingerprint, "environment" => "staging"}},
                   1_000

    refute_receive {:request, "/api/ingest", _, _}, 200
  end

  test "resend: true on the heartbeat resends the whole inventory", %{
    config: config,
    test_pid: test_pid
  } do
    {:ok, agent} = Agent.start_link(fn -> 0 end)

    Req.Test.stub(Skeleton.AppVision, fn conn ->
      case conn.request_path do
        "/api/ingest" ->
          send(test_pid, :ingest)

          conn
          |> Plug.Conn.put_status(201)
          |> Req.Test.json(%{"status" => "new", "fingerprint" => @fingerprint})

        "/api/heartbeat" ->
          # only the first heartbeat asks for a resend
          resend = Agent.get_and_update(agent, &{&1 == 0, &1 + 1})
          Req.Test.json(conn, %{"status" => "x", "resend" => resend})
      end
    end)

    start_reporter(config)

    assert_receive :ingest, 1_000
    assert_receive :ingest, 1_000
  end

  test "server down: retries and the application stays up", %{
    config: config,
    test_pid: test_pid
  } do
    {:ok, agent} = Agent.start_link(fn -> 0 end)

    Req.Test.stub(Skeleton.AppVision, fn conn ->
      attempt = Agent.get_and_update(agent, &{&1, &1 + 1})
      send(test_pid, {:attempt, attempt})

      if attempt < 2 do
        Plug.Conn.send_resp(conn, 503, "unavailable")
      else
        conn
        |> Plug.Conn.put_status(201)
        |> Req.Test.json(%{"status" => "new", "fingerprint" => @fingerprint})
      end
    end)

    pid = start_reporter(config)

    assert_receive {:attempt, 0}, 1_000
    assert_receive {:attempt, 1}, 1_000
    assert_receive {:attempt, 2}, 1_000
    assert Process.alive?(pid)
  end

  test "a rejected token (401) does not crash the process", %{config: config, test_pid: test_pid} do
    Req.Test.stub(Skeleton.AppVision, fn conn ->
      send(test_pid, :rejected)
      conn |> Plug.Conn.put_status(401) |> Req.Test.json(%{"error" => "unauthorized"})
    end)

    pid = start_reporter(config)
    assert_receive :rejected, 1_000
    assert Process.alive?(pid)
  end

  describe "Config.load/0: environment" do
    setup do
      on_exit(fn ->
        Application.delete_env(:skeleton_app_vision, :environment)
        System.delete_env("SKELETON_APP_VISION_ENV")
      end)
    end

    test "the configured value beats the environment variable" do
      Application.put_env(:skeleton_app_vision, :environment, "staging")
      System.put_env("SKELETON_APP_VISION_ENV", "qa")
      assert Config.load().environment == "staging"
    end

    test "without config, SKELETON_APP_VISION_ENV applies" do
      System.put_env("SKELETON_APP_VISION_ENV", "qa")
      assert Config.load().environment == "qa"
    end

    test "with nothing, running with mix, Mix.env applies" do
      assert Config.load().environment == "test"
    end

    test "a blank value is ignored" do
      Application.put_env(:skeleton_app_vision, :environment, "   ")
      System.put_env("SKELETON_APP_VISION_ENV", "")
      assert Config.load().environment == "test"
    end
  end

  describe "Config.load/0: address" do
    setup do
      on_exit(fn ->
        Application.delete_env(:skeleton_app_vision, :url)
        System.delete_env("SKELETON_APP_VISION_URL")
      end)
    end

    test "without an address the lib does not start" do
      assert Config.load().url == nil
    end

    test "can be changed by config or variable (testing against a local server)" do
      System.put_env("SKELETON_APP_VISION_URL", "http://localhost:4000/")
      assert Config.load().url == "http://localhost:4000"

      Application.put_env(:skeleton_app_vision, :url, "http://other:4000")
      assert Config.load().url == "http://other:4000"
    end

    test "a blank value is like having no address" do
      System.put_env("SKELETON_APP_VISION_URL", "  ")
      Application.put_env(:skeleton_app_vision, :url, "")
      assert Config.load().url == nil
    end

    test "address and token are required for the lib to start" do
      config = %{Config.load() | otp_app: :skeleton_app_vision, url: nil, token: "avt_x"}
      assert {:skip, msg} = Config.check(config)
      assert msg =~ "SKELETON_APP_VISION_URL"

      config = %{config | url: "http://localhost:4000", token: nil}
      assert {:skip, msg} = Config.check(config)
      assert msg =~ "SKELETON_APP_VISION_TOKEN"
      assert Config.check(%{config | token: "avt_x"}) == :ok
    end
  end

  describe "Config.check/1" do
    test "only starts with everything configured", %{config: config} do
      assert Config.check(config) == :ok
      assert {:skip, _} = Config.check(%{config | enabled: false})
      assert {:skip, msg} = Config.check(%{config | otp_app: nil})
      assert msg =~ "otp_app"
      assert {:skip, _} = Config.check(%{config | token: ""})
    end
  end
end
