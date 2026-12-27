defmodule AppWeb.ElixirLibContractTest do
  @moduledoc """
  Contrato com a lib Elixir (`libs/elixir`): o JSON que ela gera de verdade (fixture capturada de
  `Skeleton.AppVision.Collector.collect/1`) precisa ser aceito pelo servidor. Se a lib ou o `Payload` mudarem
  e deixarem de se entender, este teste quebra.

  Para regenerar a fixture, na pasta `libs/elixir`:

      mix run -e 'IO.puts(Jason.encode!(Skeleton.AppVision.Collector.collect(:skeleton_app_vision), pretty: true))'
  """
  use AppWeb.ConnCase, async: true

  import App.InventoryFixtures

  alias App.Inventory

  @payload "test/fixtures/elixir_lib_payload.json" |> File.read!() |> Jason.decode!()

  test "o inventário real da lib é aceito e guardado fielmente", %{conn: conn} do
    {project, token} = project_fixture()

    conn =
      conn
      |> put_req_header("authorization", "Bearer " <> token)
      |> post(~p"/api/ingest", @payload)

    assert %{"status" => "new"} = json_response(conn, 201)

    # o ambiente vem da lib ("dev" na fixture), não do cadastro
    [dev] = Inventory.find_projects(project.name, "dev")
    snapshot = Inventory.current_snapshot(dev)
    assert length(snapshot.components) == length(@payload["components"])
    assert snapshot.lib_name == "skeleton_app_vision"
    assert snapshot.os["name"] == @payload["os"]["name"]

    finch = Enum.find(snapshot.components, &(&1.name == "finch"))
    assert finch.direct == false
    assert List.first(finch.via) == "req"
    assert finch.ecosystem == "hex"
  end

  test "o ambiente que a lib informa vira um ambiente da aplicação, sem cadastrá-lo antes", %{
    conn: conn
  } do
    {_project, token} = project_fixture()

    conn =
      conn
      |> put_req_header("authorization", "Bearer " <> token)
      |> post(~p"/api/ingest", @payload)

    assert %{"status" => "new", "environment" => "dev"} = json_response(conn, 201)
    assert [%{environment: "dev"}] = Inventory.find_projects("acme-api", "dev")
  end

  test "reenviar o mesmo inventário da lib não duplica", %{conn: conn} do
    {_project, token} = project_fixture()
    authed = put_req_header(conn, "authorization", "Bearer " <> token)

    authed |> post(~p"/api/ingest", @payload) |> json_response(201)

    assert %{"status" => "unchanged"} =
             authed |> post(~p"/api/ingest", @payload) |> json_response(200)
  end
end
