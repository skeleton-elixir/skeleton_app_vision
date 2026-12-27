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
      token: "avt_token_de_teste",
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

  test "ao subir envia o inventário com o token e depois só heartbeat", %{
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

    assert_receive {:request, "/api/ingest", ["Bearer avt_token_de_teste"], payload}, 1_000
    assert payload["components"] != []
    assert payload["environment"] == "staging"
    assert payload["os"]["name"] != ""

    assert_receive {:request, "/api/heartbeat", _,
                    %{"fingerprint" => @fingerprint, "environment" => "staging"}},
                   1_000

    refute_receive {:request, "/api/ingest", _, _}, 200
  end

  test "resend: true no heartbeat reenvia o inventário completo", %{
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
          # só o primeiro heartbeat pede o reenvio
          resend = Agent.get_and_update(agent, &{&1 == 0, &1 + 1})
          Req.Test.json(conn, %{"status" => "x", "resend" => resend})
      end
    end)

    start_reporter(config)

    assert_receive :ingest, 1_000
    assert_receive :ingest, 1_000
  end

  test "servidor fora do ar: tenta de novo e a aplicação segue de pé", %{
    config: config,
    test_pid: test_pid
  } do
    {:ok, agent} = Agent.start_link(fn -> 0 end)

    Req.Test.stub(Skeleton.AppVision, fn conn ->
      attempt = Agent.get_and_update(agent, &{&1, &1 + 1})
      send(test_pid, {:attempt, attempt})

      if attempt < 2 do
        Plug.Conn.send_resp(conn, 503, "indisponível")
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

  test "token recusado (401) não derruba o processo", %{config: config, test_pid: test_pid} do
    Req.Test.stub(Skeleton.AppVision, fn conn ->
      send(test_pid, :recusado)
      conn |> Plug.Conn.put_status(401) |> Req.Test.json(%{"error" => "unauthorized"})
    end)

    pid = start_reporter(config)
    assert_receive :recusado, 1_000
    assert Process.alive?(pid)
  end

  describe "Config.load/0: ambiente" do
    setup do
      on_exit(fn ->
        Application.delete_env(:skeleton_app_vision, :environment)
        System.delete_env("SKELETON_APP_VISION_ENV")
      end)
    end

    test "o configurado vence a variável de ambiente" do
      Application.put_env(:skeleton_app_vision, :environment, "staging")
      System.put_env("SKELETON_APP_VISION_ENV", "qa")
      assert Config.load().environment == "staging"
    end

    test "sem config, vale SKELETON_APP_VISION_ENV" do
      System.put_env("SKELETON_APP_VISION_ENV", "qa")
      assert Config.load().environment == "qa"
    end

    test "sem nada, rodando com mix, vale o Mix.env" do
      assert Config.load().environment == "test"
    end

    test "valor em branco é ignorado" do
      Application.put_env(:skeleton_app_vision, :environment, "   ")
      System.put_env("SKELETON_APP_VISION_ENV", "")
      assert Config.load().environment == "test"
    end
  end

  describe "Config.load/0: endereço" do
    setup do
      on_exit(fn ->
        Application.delete_env(:skeleton_app_vision, :url)
        System.delete_env("SKELETON_APP_VISION_URL")
      end)
    end

    test "sem endereço a lib não sobe" do
      assert Config.load().url == nil
    end

    test "dá para trocar por config ou variável (testar contra um servidor local)" do
      System.put_env("SKELETON_APP_VISION_URL", "http://localhost:4000/")
      assert Config.load().url == "http://localhost:4000"

      Application.put_env(:skeleton_app_vision, :url, "http://outro:4000")
      assert Config.load().url == "http://outro:4000"
    end

    test "valor em branco é como não ter endereço" do
      System.put_env("SKELETON_APP_VISION_URL", "  ")
      Application.put_env(:skeleton_app_vision, :url, "")
      assert Config.load().url == nil
    end

    test "endereço e token são obrigatórios para a lib ligar" do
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
    test "só liga com tudo configurado", %{config: config} do
      assert Config.check(config) == :ok
      assert {:skip, _} = Config.check(%{config | enabled: false})
      assert {:skip, msg} = Config.check(%{config | otp_app: nil})
      assert msg =~ "otp_app"
      assert {:skip, _} = Config.check(%{config | token: ""})
    end
  end
end
