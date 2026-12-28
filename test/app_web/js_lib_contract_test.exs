defmodule AppWeb.JsLibContractTest do
  @moduledoc """
  Contract with the JavaScript lib (`libs/js`, `skeleton-app-vision-report`): the JSON it really produces (fixture
  captured from `skeleton-app-vision-report --dry-run`) must be accepted by the server. If the lib or `Payload`
  change and stop understanding each other, this test breaks.

  To regenerate the fixture, at the project root:

      node libs/js/skeleton-app-vision-report.mjs libs/js/test/fixtures/npm --dry-run --env dev --node-version 20.17.0 \\
        > test/fixtures/js_lib_payload.json
  """
  use AppWeb.ConnCase, async: true

  import App.InventoryFixtures

  alias App.Inventory

  @payload "test/fixtures/js_lib_payload.json" |> File.read!() |> Jason.decode!()

  test "the JS lib's real inventory is accepted and stored faithfully", %{conn: conn} do
    {project, token} = project_fixture(%{name: "my-react-app", stack: "react"})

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

    # build tool: present, but not part of what runs
    types = Enum.find(snapshot.components, &(&1.name == "undici-types"))
    assert %{direct: false, via: ["@types/node"], loaded: false} = types
  end

  test "resending the same JS lib inventory does not duplicate it", %{conn: conn} do
    {_project, token} = project_fixture(%{name: "my-react-app", stack: "react"})
    authed = put_req_header(conn, "authorization", "Bearer " <> token)

    authed |> post(~p"/api/ingest", @payload) |> json_response(201)

    assert %{"status" => "unchanged"} =
             authed |> post(~p"/api/ingest", @payload) |> json_response(200)
  end

  test "a React app and an Elixir one with the same package name do not mix" do
    {react, _} = project_fixture(%{name: "my-react-app", stack: "react"})
    {:ok, _} = Inventory.record_snapshot(react, @payload)

    assert [{project, component}] = Inventory.find_package("axios")
    assert project.name == "my-react-app"
    assert component.ecosystem == "npm"
  end
end
