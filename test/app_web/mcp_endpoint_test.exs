defmodule AppWeb.McpEndpointTest do
  use AppWeb.ConnCase, async: false

  import App.InventoryFixtures

  alias App.{Agents, Inventory}

  @init %{
    "jsonrpc" => "2.0",
    "id" => 1,
    "method" => "initialize",
    "params" => %{
      "protocolVersion" => "2025-06-18",
      "capabilities" => %{},
      "clientInfo" => %{"name" => "test", "version" => "1.0"}
    }
  }

  setup %{conn: conn} do
    conn =
      conn
      |> put_req_header("accept", "application/json, text/event-stream")
      |> put_req_header("content-type", "application/json")

    %{conn: conn}
  end

  test "no token → 401", %{conn: conn} do
    conn = post(conn, "/mcp", @init)
    assert response(conn, 401)
    assert get_resp_header(conn, "www-authenticate") != []
  end

  test "an application (lib) token does NOT open MCP", %{conn: conn} do
    {_project, lib_token} = project_fixture()

    conn = conn |> put_req_header("authorization", "Bearer " <> lib_token) |> post("/mcp", @init)
    assert response(conn, 401)
  end

  test "revoked token → 401", %{conn: conn} do
    {:ok, agent, token} = Agents.create_token(%{name: "Claude"})
    {:ok, _} = Agents.revoke(agent)

    conn = conn |> put_req_header("authorization", "Bearer " <> token) |> post("/mcp", @init)
    assert response(conn, 401)
  end

  test "an authenticated agent does the MCP handshake and sees the tools", %{conn: conn} do
    {:ok, _agent, token} = Agents.create_token(%{name: "Claude"})
    {project, _} = project_fixture()
    {:ok, _} = Inventory.record_snapshot(project, valid_payload())

    authed = put_req_header(conn, "authorization", "Bearer " <> token)

    init = post(authed, "/mcp", @init)
    assert init.status == 200
    session = init |> get_resp_header("mcp-session-id") |> List.first()
    assert %{"result" => %{"serverInfo" => %{"name" => "skeleton-app-vision"}}} = body(init)

    session_conn =
      authed
      |> put_req_header("mcp-session-id", session)
      |> put_req_header("mcp-protocol-version", "2025-06-18")

    post(session_conn, "/mcp", %{"jsonrpc" => "2.0", "method" => "notifications/initialized"})

    list = post(session_conn, "/mcp", %{"jsonrpc" => "2.0", "id" => 2, "method" => "tools/list"})
    assert %{"result" => %{"tools" => tools}} = body(list)
    names = Enum.map(tools, & &1["name"])
    assert "list_applications" in names
    assert "find_package" in names

    call =
      post(session_conn, "/mcp", %{
        "jsonrpc" => "2.0",
        "id" => 3,
        "method" => "tools/call",
        "params" => %{"name" => "list_applications", "arguments" => %{}}
      })

    assert %{"result" => %{"isError" => false, "content" => [%{"text" => text}]}} = body(call)
    assert %{"applications" => [%{"name" => "acme-api"}]} = Jason.decode!(text)
  end

  # The transport answers in JSON or SSE (`data: {...}`); accept both.
  defp body(conn) do
    case Jason.decode(conn.resp_body) do
      {:ok, map} ->
        map

      _ ->
        conn.resp_body
        |> String.split("\n")
        |> Enum.find_value(fn
          "data: " <> json -> Jason.decode!(json)
          _ -> nil
        end)
    end
  end
end
