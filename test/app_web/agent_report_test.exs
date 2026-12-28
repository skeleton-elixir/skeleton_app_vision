defmodule AppWeb.AgentReportTest do
  use App.DataCase, async: false

  import App.InventoryFixtures

  alias App.{Findings, Inventory}
  alias App.Inventory.Overview
  alias App.Mcp.Prompts.FillReport

  setup do
    {project, _} = project_fixture()

    {:ok, _} =
      Inventory.record_snapshot(
        project,
        valid_payload(%{
          "components" => [%{"ecosystem" => "hex", "name" => "plug", "version" => "1.0.0"}]
        })
      )

    item = %{
      package: "plug",
      ecosystem: "hex",
      installed_version: "1.0.0",
      severity: "high",
      title: "Official advisory",
      advisory_id: "CVE-2026-1"
    }

    project = Inventory.get_project!(project.id)
    Findings.record_advisories(project, [item])
    %{project: project, item: item}
  end

  defp report, do: Overview.apps() |> Enum.flat_map(& &1.findings)

  test "an untouched official advisory is not an agent report" do
    assert report() == []
  end

  test "the agent analysis of an official advisory shows up", %{project: project, item: item} do
    {:ok, _} =
      Findings.submit(project, "Claude", [
        Map.merge(item, %{reachability: "reachable", evidence: "lib/a.ex:1"})
      ])

    assert [%{agent: "Claude", detail: "lib/a.ex:1"}] = report()
  end

  test "a saved solution shows up", %{project: project} do
    [finding] = Findings.list(project, "open")
    {:ok, _, _} = Findings.save_solution(finding, "Claude", "Update plug and run the tests.")

    assert [%{detail: "Update plug and run the tests."}] = report()
  end

  test "the fill_report prompt gives permission to write" do
    {:reply, response, _} = FillReport.get_messages(%{application: "shop"}, %{})

    assert inspect(response) =~ "do not ask again"
    assert inspect(response) =~ "shop"
  end
end
