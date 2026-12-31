defmodule AppWeb.PythonRubyContractTest do
  @moduledoc """
  Contract with `libs/python` and `libs/ruby`: what they really print with `--dry-run` must be accepted
  by the server.
  """
  use AppWeb.ConnCase, async: true

  import App.InventoryFixtures

  alias App.{Advisories, Inventory}

  for {stack, ecosystem, osv} <- [{"python", "pypi", "PyPI"}, {"ruby", "rubygems", "RubyGems"}] do
    test "the #{stack} lib's inventory is accepted and matched against #{osv}", %{conn: conn} do
      payload =
        "test/fixtures/#{unquote(stack)}_lib_payload.json" |> File.read!() |> Jason.decode!()

      {project, token} = project_fixture(%{name: "my-app", stack: unquote(stack)})

      conn =
        conn
        |> put_req_header("authorization", "Bearer " <> token)
        |> post(~p"/api/ingest", payload)

      assert %{"status" => "new"} = json_response(conn, 201)
      [dev] = Inventory.find_projects(project.name, "dev")
      snapshot = Inventory.current_snapshot(dev)
      targets = Advisories.targets(snapshot.components, snapshot)

      assert Enum.any?(
               targets,
               &(&1.ecosystem == unquote(ecosystem) and &1.osv_ecosystem == unquote(osv))
             )
    end
  end
end
