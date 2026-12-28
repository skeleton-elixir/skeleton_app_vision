defmodule AppWeb.ElixirLibContractTest do
  @moduledoc """
  Contract with the Elixir lib (`libs/elixir`): the JSON it really produces (fixture captured from
  `Skeleton.AppVision.Collector.collect/1`) must be accepted by the server. If the lib or `Payload` change and
  stop understanding each other, this test breaks.

  To regenerate the fixture, in the `libs/elixir` folder:

      mix run -e 'IO.puts(Jason.encode!(Skeleton.AppVision.Collector.collect(:skeleton_app_vision), pretty: true))'
  """
  use AppWeb.ConnCase, async: true

  import App.InventoryFixtures

  alias App.Inventory

  @payload "test/fixtures/elixir_lib_payload.json" |> File.read!() |> Jason.decode!()

  test "the lib's real inventory is accepted and stored faithfully", %{conn: conn} do
    {project, token} = project_fixture()

    conn =
      conn
      |> put_req_header("authorization", "Bearer " <> token)
      |> post(~p"/api/ingest", @payload)

    assert %{"status" => "new"} = json_response(conn, 201)

    # the environment comes from the lib ("dev" in the fixture), not from the registration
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

  test "the environment the lib reports becomes an application environment, without registering it first",
       %{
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

  test "resending the same lib inventory does not duplicate it", %{conn: conn} do
    {_project, token} = project_fixture()
    authed = put_req_header(conn, "authorization", "Bearer " <> token)

    authed |> post(~p"/api/ingest", @payload) |> json_response(201)

    assert %{"status" => "unchanged"} =
             authed |> post(~p"/api/ingest", @payload) |> json_response(200)
  end
end
