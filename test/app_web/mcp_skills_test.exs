defmodule AppWeb.McpSkillsTest do
  @moduledoc "A extensão Skills do MCP, de ponta a ponta pelo HTTP: skills/list, skills/get e resources/read."
  use AppWeb.ConnCase, async: false

  alias App.Agents

  @uri "skill://skeleton-app-vision-security-review/SKILL.md"

  setup %{conn: conn} do
    {:ok, _agent, token} = Agents.create_token(%{name: "Claude"})

    base =
      conn
      |> put_req_header("accept", "application/json, text/event-stream")
      |> put_req_header("content-type", "application/json")
      |> put_req_header("authorization", "Bearer " <> token)

    init =
      post(base, "/mcp", %{
        "jsonrpc" => "2.0",
        "id" => 1,
        "method" => "initialize",
        "params" => %{
          "protocolVersion" => "2025-06-18",
          "capabilities" => %{},
          "clientInfo" => %{"name" => "teste", "version" => "1.0"}
        }
      })

    session = init |> get_resp_header("mcp-session-id") |> List.first()

    conn =
      base
      |> put_req_header("mcp-session-id", session)
      |> put_req_header("mcp-protocol-version", "2025-06-18")

    post(conn, "/mcp", %{"jsonrpc" => "2.0", "method" => "notifications/initialized"})

    %{conn: conn, init: body(init)}
  end

  defp rpc(conn, id, method, params \\ %{}) do
    conn
    |> post("/mcp", %{"jsonrpc" => "2.0", "id" => id, "method" => method, "params" => params})
    |> body()
  end

  test "o servidor declara resources (necessário para servir os arquivos)", %{init: init} do
    assert %{"result" => %{"capabilities" => %{"resources" => _}}} = init
  end

  test "skills/list devolve a skill no formato da especificação", %{conn: conn} do
    assert %{"result" => result} = rpc(conn, 2, "skills/list")

    assert result["resultType"] == "complete"
    assert is_integer(result["ttlMs"])
    assert result["cacheScope"] in ["public", "private"]

    assert %{"uri" => @uri, "frontmatter" => fm, "resources" => resources} =
             Enum.find(result["skills"], &(&1["uri"] == @uri))

    assert fm["name"] == "skeleton-app-vision-security-review"
    assert is_binary(fm["description"])

    assert Enum.all?(
             resources,
             &match?(
               %{"uri" => _, "digest" => "sha256:" <> _, "size" => size} when is_integer(size),
               &1
             )
           )
  end

  test "skills/get devolve uma skill e recusa uri desconhecida", %{conn: conn} do
    assert %{"result" => %{"resultType" => "complete", "skill" => %{"uri" => @uri}}} =
             rpc(conn, 3, "skills/get", %{"uri" => @uri})

    assert %{"error" => %{"code" => -32_602}} =
             rpc(conn, 4, "skills/get", %{"uri" => "skill://nada/SKILL.md"})

    assert %{"error" => %{"code" => -32_602}} = rpc(conn, 5, "skills/get", %{})
  end

  test "resources/read entrega o SKILL.md e as referências, com o mesmo conteúdo do digest", %{
    conn: conn
  } do
    %{"result" => %{"skill" => %{"resources" => resources}}} =
      rpc(conn, 6, "skills/get", %{"uri" => @uri})

    for %{"uri" => uri, "digest" => digest, "size" => size} <- resources do
      assert %{"result" => %{"contents" => [%{"uri" => ^uri, "text" => text}]}} =
               rpc(conn, 7, "resources/read", %{"uri" => uri})

      assert byte_size(text) == size
      assert digest == "sha256:" <> Base.encode16(:crypto.hash(:sha256, text), case: :lower)
    end
  end

  test "resources/read não sai da pasta da skill", %{conn: conn} do
    for uri <- [
          "skill://skeleton-app-vision-security-review/../../mix.exs",
          "skill://skeleton-app-vision-security-review/references/..%2F..%2Fmix.exs",
          "skill://nada/SKILL.md"
        ] do
      assert %{"error" => _} = rpc(conn, 8, "resources/read", %{"uri" => uri})
    end
  end

  test "the fill_report prompt is listed and returns its message", %{conn: conn} do
    assert %{"result" => %{"prompts" => [%{"name" => "fill_report"}]}} =
             rpc(conn, 20, "prompts/list")

    result = rpc(conn, 21, "prompts/get", %{"name" => "fill_report", "arguments" => %{}})

    assert [%{"role" => "user"}] = result["result"]["messages"]
  end

  test "as tools continuam funcionando ao lado das skills", %{conn: conn} do
    assert %{"result" => %{"tools" => tools}} = rpc(conn, 9, "tools/list")
    assert "submit_findings" in Enum.map(tools, & &1["name"])
  end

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
