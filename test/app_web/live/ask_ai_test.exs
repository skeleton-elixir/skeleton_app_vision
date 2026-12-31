defmodule AppWeb.AskAiTest do
  use AppWeb.ConnCase, async: false

  import App.InventoryFixtures
  import Phoenix.LiveViewTest

  alias App.{Findings, Inventory, Repo}

  setup do
    {project, _token} = project_fixture()
    {:ok, _} = Inventory.record_snapshot(project, valid_payload())

    finding =
      Repo.insert!(%Findings.Finding{
        project_id: project.id,
        package: "plug",
        advisory_id: "CVE-2026-1",
        severity: "high",
        title: "Something",
        status: "open",
        origin: "osv",
        reported_by: "osv.dev",
        installed_version: "1.0.0",
        first_reported_at: DateTime.utc_now(),
        last_reported_at: DateTime.utc_now(),
        key: "osv:plug:CVE-2026-1"
      })

    %{finding: finding}
  end

  test "without an AI, invites to connect one", %{conn: conn, finding: finding} do
    for path <- ["/", "/findings"] do
      {:ok, view, _} = live(conn, path)
      assert render(view) =~ "Connect your AI to ask for one"
    end

    assert finding.id
  end

  test "with an AI that has already connected, shows what to ask", %{conn: conn} do
    {:ok, agent, _token} = App.Agents.create_token(%{"name" => "claude"})
    agent |> Ecto.Changeset.change(last_used_at: DateTime.utc_now(:second)) |> Repo.update!()

    for path <- ["/", "/findings"] do
      {:ok, view, _} = live(conn, path)
      assert render(view) =~ "Analyze CVE-2026-1 in the application"
    end
  end

  test "once analyzed, the invitation is gone", %{conn: conn, finding: finding} do
    finding |> Ecto.Changeset.change(evidence: "Not reachable.") |> Repo.update!()

    {:ok, view, _} = live(conn, "/")
    refute render(view) =~ "No analysis yet"
  end
end
