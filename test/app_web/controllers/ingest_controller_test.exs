defmodule AppWeb.IngestControllerTest do
  use AppWeb.ConnCase, async: true

  import App.InventoryFixtures

  alias App.Inventory

  setup %{conn: conn} do
    {project, token} = project_fixture()

    conn =
      conn
      |> put_req_header("accept", "application/json")
      |> put_req_header("content-type", "application/json")

    %{conn: conn, project: project, token: token}
  end

  defp authed(conn, token), do: put_req_header(conn, "authorization", "Bearer " <> token)

  describe "authentication" do
    test "no token → 401", %{conn: conn} do
      conn = post(conn, ~p"/api/ingest", valid_payload())
      assert json_response(conn, 401)["error"] == "unauthorized"
    end

    test "invalid token → 401", %{conn: conn} do
      conn = conn |> authed("avt_doesnotexist") |> post(~p"/api/ingest", valid_payload())
      assert json_response(conn, 401)
    end

    test "the plain-text token is not stored in the database", %{token: token} do
      source = Inventory.get_source_by_token(token)

      refute source.token_hash == token
      assert String.starts_with?(token, "avt_")
      assert source.token_prefix == String.slice(token, 0, 8)
    end
  end

  describe "running commit (git_sha)" do
    defp current_sha(project) do
      snapshot_id = Inventory.get_project!(project.id).current_snapshot_id
      App.Repo.get!(App.Inventory.Snapshot, snapshot_id).git_sha
    end

    test "is stored, in lowercase", %{conn: conn, token: token, project: project} do
      conn
      |> authed(token)
      |> post(~p"/api/ingest", valid_payload(%{"git_sha" => " ABC1234DEF "}))
      |> json_response(201)

      assert current_sha(project) == "abc1234def"
    end

    test "a malformed one is ignored, without rejecting the inventory", %{
      conn: conn,
      token: token,
      project: project
    } do
      conn
      |> authed(token)
      |> post(~p"/api/ingest", valid_payload(%{"git_sha" => "not a commit; rm -rf"}))
      |> json_response(201)

      assert current_sha(project) == nil
    end

    test "the same inventory with another commit only updates the commit", %{
      conn: conn,
      token: token,
      project: project
    } do
      conn
      |> authed(token)
      |> post(~p"/api/ingest", valid_payload(%{"git_sha" => "1111111"}))
      |> json_response(201)

      second =
        conn |> authed(token) |> post(~p"/api/ingest", valid_payload(%{"git_sha" => "2222222"}))

      assert json_response(second, 200)["status"] == "unchanged"
      assert current_sha(project) == "2222222"
    end

    test "a resend without a commit keeps the previous one", %{
      conn: conn,
      token: token,
      project: project
    } do
      conn
      |> authed(token)
      |> post(~p"/api/ingest", valid_payload(%{"git_sha" => "1111111"}))
      |> json_response(201)

      conn |> authed(token) |> post(~p"/api/ingest", valid_payload()) |> json_response(200)

      assert current_sha(project) == "1111111"
    end
  end

  describe "request limit" do
    setup do
      original = Application.get_env(:app, :rate_limits)
      on_exit(fn -> Application.put_env(:app, :rate_limits, original) end)
      :ok
    end

    test "above the per-token limit answers 429 with retry-after", %{conn: conn, token: token} do
      Application.put_env(:app, :rate_limits, %{
        {:ingest, :ip} => 1000,
        {:ingest, :token} => 2
      })

      conn =
        put_req_header(conn, "x-forwarded-for", "10.0.0.#{System.unique_integer([:positive])}")

      send = fn -> conn |> authed(token) |> post(~p"/api/ingest", valid_payload()) end

      assert send.().status in [200, 201]
      assert send.().status in [200, 201]
      limited = send.()
      assert json_response(limited, 429)["error"] == "rate_limited"
      assert [retry] = get_resp_header(limited, "retry-after")
      assert String.to_integer(retry) > 0
    end

    test "a flood of fake tokens from one IP is stopped before authentication", %{conn: conn} do
      Application.put_env(:app, :rate_limits, %{{:ingest, :ip} => 2, {:ingest, :token} => 1000})

      conn =
        put_req_header(conn, "x-forwarded-for", "10.1.0.#{System.unique_integer([:positive])}")

      attempt = fn n -> conn |> authed("avt_fake#{n}") |> post(~p"/api/ingest", %{}) end

      assert attempt.(1).status == 401
      assert attempt.(2).status == 401
      assert attempt.(3).status == 429
    end

    test "forging the start of x-forwarded-for does not escape the limit", %{conn: conn} do
      Application.put_env(:app, :rate_limits, %{{:ingest, :ip} => 2, {:ingest, :token} => 1000})
      real = "10.9.0.#{System.unique_integer([:positive])}"

      attempt = fn n ->
        conn
        |> put_req_header("x-forwarded-for", "9.9.9.#{n}, #{real}")
        |> authed("avt_fake")
        |> post(~p"/api/ingest", %{})
      end

      assert attempt.(1).status == 401
      assert attempt.(2).status == 401
      assert attempt.(3).status == 429
    end

    test "different IPs have separate limits", %{conn: conn, token: token} do
      Application.put_env(:app, :rate_limits, %{{:ingest, :ip} => 1, {:ingest, :token} => 1000})

      ok = fn ip ->
        conn
        |> put_req_header("x-forwarded-for", ip)
        |> authed(token)
        |> post(~p"/api/ingest", valid_payload())
      end

      suffix = System.unique_integer([:positive])

      assert ok.("10.2.0.#{suffix}").status in [200, 201]
      assert ok.("10.3.0.#{suffix}").status in [200, 201]
    end
  end

  describe "findings already confirmed in other applications" do
    test "an application that reports later is flagged from the start", %{
      conn: conn,
      project: project
    } do
      plug = fn version ->
        valid_payload(%{
          "components" => [%{"ecosystem" => "hex", "name" => "plug", "version" => version}]
        })
      end

      {:ok, _} = Inventory.record_snapshot(project, plug.("1.16.0"))

      {:ok, _} =
        App.Findings.submit(project, "claude", [
          %{
            advisory_id: "CVE-2026-21044",
            package: "plug",
            ecosystem: "hex",
            installed_version: "1.16.0",
            fixed_in: "1.16.2",
            severity: "high",
            title: "Malformed multipart"
          }
        ])

      {other_project, other_token} = project_fixture(%{name: "acme-billing"})
      conn |> authed(other_token) |> post(~p"/api/ingest", plug.("1.16.0")) |> json_response(201)

      assert [
               %{
                 origin: "propagated",
                 confidence: "exact",
                 propagated_from: "acme-api (production)"
               }
             ] =
               App.Findings.list(other_project, "open")
    end
  end

  describe "POST /api/ingest" do
    test "the first report creates the snapshot (201)", %{
      conn: conn,
      token: token,
      project: project
    } do
      conn = conn |> authed(token) |> post(~p"/api/ingest", valid_payload())

      assert %{"status" => "new", "fingerprint" => fingerprint} = json_response(conn, 201)
      assert byte_size(fingerprint) == 64

      snapshot = project.id |> Inventory.get_project!() |> Inventory.current_snapshot()
      assert snapshot.fingerprint == fingerprint
      assert length(snapshot.components) == 3
      assert Enum.find(snapshot.components, &(&1.name == "plug")).via == ["phoenix"]
    end

    test "the same inventory again does not duplicate (200 unchanged)", %{
      conn: conn,
      token: token
    } do
      conn |> authed(token) |> post(~p"/api/ingest", valid_payload()) |> json_response(201)

      conn = conn |> authed(token) |> post(~p"/api/ingest", valid_payload())
      assert %{"status" => "unchanged"} = json_response(conn, 200)
      assert App.Repo.aggregate(App.Inventory.Snapshot, :count) == 1
      assert App.Repo.aggregate(App.Inventory.Component, :count) == 3
    end

    test "a different version creates another snapshot", %{conn: conn, token: token} do
      conn |> authed(token) |> post(~p"/api/ingest", valid_payload()) |> json_response(201)

      changed =
        valid_payload(%{
          "components" => [
            %{"ecosystem" => "hex", "name" => "phoenix", "version" => "1.8.1"}
          ]
        })

      conn = conn |> authed(token) |> post(~p"/api/ingest", changed)
      assert %{"status" => "new"} = json_response(conn, 201)
      assert App.Repo.aggregate(App.Inventory.Snapshot, :count) == 2
    end

    test "component order does not change the fingerprint", %{conn: conn, token: token} do
      payload = valid_payload()
      reversed = Map.update!(payload, "components", &Enum.reverse/1)

      %{"fingerprint" => a} =
        conn |> authed(token) |> post(~p"/api/ingest", payload) |> json_response(201)

      %{"fingerprint" => b} =
        conn |> authed(token) |> post(~p"/api/ingest", reversed) |> json_response(200)

      assert a == b
    end

    test "invalid payload → 422 and nothing is stored", %{conn: conn, token: token} do
      bad = valid_payload(%{"components" => [%{"ecosystem" => "hex", "name" => "phoenix"}]})

      conn = conn |> authed(token) |> post(~p"/api/ingest", bad)
      assert %{"errors" => %{"components" => [msg]}} = json_response(conn, 422)
      assert msg =~ "item 1"
      assert App.Repo.aggregate(App.Inventory.Snapshot, :count) == 0
    end

    test "no os → 422", %{conn: conn, token: token} do
      conn = conn |> authed(token) |> post(~p"/api/ingest", Map.delete(valid_payload(), "os"))
      assert %{"errors" => %{"os" => _}} = json_response(conn, 422)
    end

    test "one application's token does not write to another", %{conn: conn, token: token} do
      {other, other_token} = project_fixture(%{name: "acme-web", stack: "react"})
      conn |> authed(other_token) |> post(~p"/api/ingest", valid_payload()) |> json_response(201)

      _ = token
      assert Inventory.current_snapshot(Inventory.get_project!(other.id)) != nil
      assert App.Repo.aggregate(App.Inventory.Snapshot, :count) == 1
    end
  end

  describe "environment sent by the lib (one token, several environments)" do
    defp project_in(token, env) do
      source = Inventory.get_source_by_token(token)
      App.Repo.get_by(App.Inventory.Project, source_id: source.id, environment: env)
    end

    test "no environment in the payload falls back to production", %{conn: conn, token: token} do
      conn = conn |> authed(token) |> post(~p"/api/ingest", valid_payload())
      assert %{"environment" => "production"} = json_response(conn, 201)
    end

    test "the same token creates one environment per environment the lib reports", %{
      conn: conn,
      token: token
    } do
      for env <- ~w(dev staging) do
        conn =
          conn |> authed(token) |> post(~p"/api/ingest", valid_payload(%{"environment" => env}))

        assert %{"status" => "new", "environment" => ^env} = json_response(conn, 201)
      end

      assert project_in(token, "dev")
      assert project_in(token, "staging")
      # production already existed (created by the fixture) and received nothing
      assert project_in(token, "production").current_snapshot_id == nil
    end

    test "each environment keeps its own inventory, without mixing", %{conn: conn, token: token} do
      dev = valid_payload(%{"environment" => "dev"})

      prod =
        valid_payload(%{
          "environment" => "production",
          "components" => [%{"ecosystem" => "hex", "name" => "phoenix", "version" => "1.8.1"}]
        })

      conn |> authed(token) |> post(~p"/api/ingest", dev) |> json_response(201)
      conn |> authed(token) |> post(~p"/api/ingest", prod) |> json_response(201)

      dev_snapshot = token |> project_in("dev") |> Inventory.current_snapshot()
      prod_snapshot = token |> project_in("production") |> Inventory.current_snapshot()

      assert length(dev_snapshot.components) == 3
      assert Enum.map(prod_snapshot.components, & &1.version) == ["1.8.1"]
    end

    test "the environment name is normalized", %{conn: conn, token: token} do
      conn =
        conn
        |> authed(token)
        |> post(~p"/api/ingest", valid_payload(%{"environment" => "  Staging "}))

      assert %{"environment" => "staging"} = json_response(conn, 201)
    end

    test "an invalid environment is rejected, it does not become production", %{
      conn: conn,
      token: token
    } do
      for bad <- ["", "with space", "UPPER/slash", String.duplicate("a", 51), 123] do
        conn =
          conn |> authed(token) |> post(~p"/api/ingest", valid_payload(%{"environment" => bad}))

        assert %{"errors" => %{"environment" => _}} = json_response(conn, 422),
               "should reject #{inspect(bad)}"
      end
    end

    test "environment limit per application", %{conn: conn, token: token} do
      post_env = fn env ->
        conn |> authed(token) |> post(~p"/api/ingest", valid_payload(%{"environment" => env}))
      end

      # production already exists (created by the fixture); 9 more make 10
      for n <- 1..9, do: json_response(post_env.("env#{n}"), 201)

      assert %{"errors" => %{"environment" => [msg]}} = json_response(post_env.("env10"), 422)
      assert msg =~ "maximum"

      # an existing environment keeps accepting reports
      assert %{"status" => "unchanged"} = json_response(post_env.("env1"), 200)
    end

    test "heartbeat is per environment; an unknown environment asks for the inventory", %{
      conn: conn,
      token: token
    } do
      %{"fingerprint" => fp} =
        conn
        |> authed(token)
        |> post(~p"/api/ingest", valid_payload(%{"environment" => "dev"}))
        |> json_response(201)

      ok =
        conn
        |> authed(token)
        |> post(~p"/api/heartbeat", %{"fingerprint" => fp, "environment" => "dev"})

      assert %{"resend" => false} = json_response(ok, 200)

      # the same fingerprint, but in another environment the server does not know
      other =
        conn
        |> authed(token)
        |> post(~p"/api/heartbeat", %{"fingerprint" => fp, "environment" => "staging"})

      assert %{"resend" => true} = json_response(other, 200)
      refute project_in(token, "staging")
    end
  end

  describe "POST /api/heartbeat" do
    test "known fingerprint → ok", %{conn: conn, token: token} do
      %{"fingerprint" => fp} =
        conn |> authed(token) |> post(~p"/api/ingest", valid_payload()) |> json_response(201)

      conn = conn |> authed(token) |> post(~p"/api/heartbeat", %{"fingerprint" => fp})
      assert %{"status" => "ok", "resend" => false} = json_response(conn, 200)
    end

    test "unknown fingerprint → asks for a resend", %{conn: conn, token: token} do
      conn = conn |> authed(token) |> post(~p"/api/heartbeat", %{"fingerprint" => "abc"})
      assert %{"resend" => true} = json_response(conn, 200)
    end

    test "heartbeat updates last_seen_at", %{conn: conn, token: token, project: project} do
      assert Inventory.get_project!(project.id).last_seen_at == nil
      conn |> authed(token) |> post(~p"/api/heartbeat", %{"fingerprint" => "abc"})
      assert Inventory.get_project!(project.id).last_seen_at != nil
    end
  end
end
