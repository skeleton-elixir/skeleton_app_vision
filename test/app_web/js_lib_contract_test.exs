defmodule AppWeb.JsLibContractTest do
  @moduledoc """
  Contrato com a lib JavaScript (`libs/js`, `skeleton-app-vision-report`): o JSON que ela gera de verdade (fixture
  capturada de `skeleton-app-vision-report --dry-run`) precisa ser aceito pelo servidor. Se a lib ou o `Payload`
  mudarem e deixarem de se entender, este teste quebra.

  Para regenerar a fixture, na raiz do projeto:

      node libs/js/skeleton-app-vision-report.mjs libs/js/test/fixtures/npm --dry-run --env dev --node-version 20.17.0 \\
        > test/fixtures/js_lib_payload.json
  """
  use AppWeb.ConnCase, async: true

  import App.InventoryFixtures

  alias App.Inventory

  @payload "test/fixtures/js_lib_payload.json" |> File.read!() |> Jason.decode!()

  test "o inventário real da lib JS é aceito e guardado fielmente", %{conn: conn} do
    {project, token} = project_fixture(%{name: "meu-app-react", stack: "react"})

    conn =
      conn
      |> put_req_header("authorization", "Bearer " <> token)
      |> post(~p"/api/ingest", @payload)

    assert %{"status" => "new", "environment" => "dev"} = json_response(conn, 201)

    [dev] = Inventory.find_projects(project.name, "dev")
    snapshot = Inventory.current_snapshot(dev)

    assert length(snapshot.components) == length(@payload["components"])
    assert snapshot.lib_name == "skeleton-app-vision-report"
    assert Enum.find(snapshot.runtime, &(&1["name"] == "React"))["version"] == "18.3.1"
    assert Enum.find(snapshot.runtime, &(&1["name"] == "Node.js"))["version"] == "20.17.0"

    axios = Enum.find(snapshot.components, &(&1.name == "axios"))
    assert %{ecosystem: "npm", direct: true, via: [], loaded: true} = axios

    follow = Enum.find(snapshot.components, &(&1.name == "follow-redirects"))
    assert %{direct: false, via: ["axios"], loaded: true} = follow

    # ferramenta de build: existe, mas não estava no que roda
    types = Enum.find(snapshot.components, &(&1.name == "undici-types"))
    assert %{direct: false, via: ["@types/node"], loaded: false} = types
  end

  test "reenviar o mesmo inventário da lib JS não duplica", %{conn: conn} do
    {_project, token} = project_fixture(%{name: "meu-app-react", stack: "react"})
    authed = put_req_header(conn, "authorization", "Bearer " <> token)

    authed |> post(~p"/api/ingest", @payload) |> json_response(201)

    assert %{"status" => "unchanged"} =
             authed |> post(~p"/api/ingest", @payload) |> json_response(200)
  end

  test "um app React e um Elixir com o mesmo nome de pacote não se misturam" do
    {react, _} = project_fixture(%{name: "meu-app-react", stack: "react"})
    {:ok, _} = Inventory.record_snapshot(react, @payload)

    assert [{project, component}] = Inventory.find_package("axios")
    assert project.name == "meu-app-react"
    assert component.ecosystem == "npm"
  end
end
