defmodule App.FindingsTest do
  use App.DataCase, async: true

  import App.InventoryFixtures

  alias Anubis.Server.Frame
  alias App.{Findings, Inventory}
  alias App.Mcp.Tools

  defp payload(plug_version, extra \\ []) do
    valid_payload(%{
      "components" =>
        [
          %{"ecosystem" => "hex", "name" => "phoenix", "version" => "1.7.14"},
          %{
            "ecosystem" => "hex",
            "name" => "plug",
            "version" => plug_version,
            "direct" => false,
            "via" => ["phoenix"]
          }
        ] ++ extra
    })
  end

  defp finding(overrides \\ %{}) do
    Map.merge(
      %{
        advisory_id: "CVE-2026-21044",
        package: "plug",
        ecosystem: "hex",
        installed_version: "1.16.0",
        fixed_in: "1.16.2",
        severity: "high",
        title: "Malformed multipart consumes memory",
        recommendation: "mix deps.update plug"
      },
      overrides
    )
  end

  setup do
    {project, _token} = project_fixture()
    {:ok, _} = Inventory.record_snapshot(project, payload("1.16.0"))
    %{project: project}
  end

  describe "submit/3" do
    test "creates the finding and returns the current status", %{project: project} do
      assert {:ok, %{results: [result], counts: counts}} =
               Findings.submit(project, "Claude", [finding()])

      assert result.action == "created"
      assert result.status == "open"
      assert counts == %{"open" => 1, "resolved" => 0, "dismissed" => 0}
    end

    test "sending the same finding again updates it, without duplicating", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding()])

      {:ok, %{results: [result]}} =
        Findings.submit(project, "Claude", [finding(%{severity: "critical"})])

      assert result.action == "updated"
      [stored] = Findings.list(project)
      assert stored.report_count == 2
      assert stored.severity == "critical"
      assert length(Findings.list(project)) == 1
    end

    test "rejects an empty submission and one above the limit", %{project: project} do
      assert {:error, _} = Findings.submit(project, "Claude", [])
      assert {:error, msg} = Findings.submit(project, "Claude", List.duplicate(finding(), 101))
      assert msg =~ "100"
    end
  end

  describe "reconciliation with the inventory" do
    test "app deployed with the fixed version → finding resolves itself", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding()])

      {:ok, _} = Inventory.record_snapshot(project, payload("1.16.2"))
      Findings.reconcile(project)

      [f] = Findings.list(project)
      assert f.status == "resolved"
      assert f.resolution == "auto_version_changed"
      assert f.current_version == "1.16.2"
      assert f.resolved_snapshot_id != nil
    end

    test "version changed but still below the fixed one → stays open", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding()])

      {:ok, _} = Inventory.record_snapshot(project, payload("1.16.1"))
      Findings.reconcile(project)

      [f] = Findings.list(project)
      assert f.status == "open"
      assert f.current_version == "1.16.1"
    end

    test "same version → stays open", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding()])
      Findings.reconcile(project)
      assert [%{status: "open"}] = Findings.list(project)
    end

    test "package removed → resolved", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding()])

      only_phoenix =
        valid_payload(%{
          "components" => [%{"ecosystem" => "hex", "name" => "phoenix", "version" => "1.7.14"}]
        })

      {:ok, _} = Inventory.record_snapshot(project, only_phoenix)

      [f] = Findings.list(project)
      assert f.status == "resolved"
      assert f.resolution == "auto_package_removed"
    end

    test "without fixed_in, any version change resolves", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding(%{fixed_in: nil})])
      {:ok, _} = Inventory.record_snapshot(project, payload("1.17.0"))

      assert [%{status: "resolved"}] = Findings.list(project)
    end

    test "non-semver versions (1.16 vs 1.16.2) compare without breaking", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding(%{fixed_in: "1.16"})])
      {:ok, _} = Inventory.record_snapshot(project, payload("1.16.1"))

      assert [%{status: "resolved"}] = Findings.list(project)
    end

    test "an application without inventory never resolves blindly" do
      {project, _} = project_fixture(%{name: "no-inventory"})
      {:ok, _} = Findings.submit(project, "Claude", [finding()])

      assert [%{status: "open"}] = Findings.list(project)
    end
  end

  describe "comparing with what was sent before" do
    test "the next call shows what was resolved since the last submission", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding()])

      {:ok, _} = Inventory.record_snapshot(project, payload("1.16.2"))
      Findings.reconcile(project)

      other =
        finding(%{
          advisory_id: "CVE-2026-9",
          package: "phoenix",
          installed_version: "1.7.14",
          severity: "medium",
          title: "Other"
        })

      {:ok, %{resolved_since_last_report: resolved, counts: counts}} =
        Findings.submit(project, "Claude", [other])

      assert [%{package: "plug", status: "resolved", current_version: "1.16.2"}] = resolved
      assert counts == %{"open" => 1, "resolved" => 1, "dismissed" => 0}
    end

    test "what was already resolved before the last submission does not come back", %{
      project: project
    } do
      {:ok, _} = Findings.submit(project, "Claude", [finding()])
      {:ok, _} = Inventory.record_snapshot(project, payload("1.16.2"))
      Findings.reconcile(project)

      {:ok, %{resolved_since_last_report: first}} =
        Findings.submit(project, "Claude", [
          finding(%{advisory_id: "CVE-A", package: "phoenix", installed_version: "1.7.14"})
        ])

      assert length(first) == 1

      {:ok, %{resolved_since_last_report: second}} =
        Findings.submit(project, "Claude", [
          finding(%{advisory_id: "CVE-A", package: "phoenix", installed_version: "1.7.14"})
        ])

      assert second == []
    end

    test "reporting something the inventory already disproves comes back as resolved", %{
      project: project
    } do
      {:ok, _} = Findings.submit(project, "Claude", [finding()])
      {:ok, _} = Inventory.record_snapshot(project, payload("1.16.2"))
      Findings.reconcile(project)

      # the agent, with stale data, reports the old version again
      {:ok, %{results: [r]}} = Findings.submit(project, "Claude", [finding()])
      assert r.action == "reopened"
      assert r.status == "resolved"
      assert r.current_version == "1.16.2"
    end

    test "dismissed by the agent does not reopen", %{project: project} do
      {:ok, %{results: [r]}} = Findings.submit(project, "Claude", [finding()])
      f = Findings.get(project, r.id)
      {:ok, _} = Findings.dismiss(f, "Claude", "function not reachable")

      {:ok, %{results: [again]}} = Findings.submit(project, "GPT", [finding()])
      assert again.action == "ignored_dismissed"
      assert [%{status: "dismissed", resolution_note: note}] = Findings.list(project)
      assert note =~ "Claude"
    end

    test "each agent has its own 'last submission'", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding()])
      {:ok, _} = Inventory.record_snapshot(project, payload("1.16.2"))
      Findings.reconcile(project)

      # GPT never reported anything: it sees everything already resolved
      other = finding(%{advisory_id: "CVE-B", package: "phoenix", installed_version: "1.7.14"})
      {:ok, %{resolved_since_last_report: resolved}} = Findings.submit(project, "GPT", [other])
      assert [%{package: "plug"}] = resolved
    end
  end

  describe "the same vulnerability under different ids (aliases)" do
    test "one agent's CVE and another's GHSA become a single finding", %{project: project} do
      {:ok, %{results: [a]}} =
        Findings.submit(project, "Claude", [
          finding(%{advisory_id: "CVE-2026-21044", aliases: ["GHSA-aaaa-bbbb-cccc"]})
        ])

      {:ok, %{results: [b]}} =
        Findings.submit(project, "GPT", [
          finding(%{advisory_id: "GHSA-aaaa-bbbb-cccc", aliases: []})
        ])

      assert a.action == "created"
      assert b.action == "updated"
      assert a.id == b.id
      assert [one] = Findings.list(project)
      assert one.advisory_id == "CVE-2026-21044"
      assert one.report_count == 2
      assert one.reported_by == "GPT"
    end

    test "the CVE becomes the main id and the ids accumulate", %{project: project} do
      {:ok, _} = Findings.submit(project, "GPT", [finding(%{advisory_id: "GHSA-aaaa-bbbb-cccc"})])

      {:ok, _} =
        Findings.submit(project, "Claude", [
          finding(%{
            advisory_id: "CVE-2026-21044",
            aliases: ["ghsa-aaaa-bbbb-cccc", "OSV-2026-1"]
          })
        ])

      assert [f] = Findings.list(project)
      assert f.advisory_id == "CVE-2026-21044"
      assert Enum.sort(f.aliases) == ["CVE-2026-21044", "GHSA-AAAA-BBBB-CCCC", "OSV-2026-1"]
    end

    test "different vulnerabilities in the same package stay separate", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding(%{advisory_id: "CVE-2026-1"})])

      {:ok, _} =
        Findings.submit(project, "Claude", [
          finding(%{advisory_id: "CVE-2026-2", title: "Another"})
        ])

      assert length(Findings.list(project)) == 2
    end

    test "the same id in different packages is not mixed", %{project: project} do
      {:ok, _} =
        Findings.submit(project, "Claude", [
          finding(%{advisory_id: "CVE-2026-1", package: "plug"})
        ])

      {:ok, _} =
        Findings.submit(project, "Claude", [
          finding(%{advisory_id: "CVE-2026-1", package: "phoenix", installed_version: "1.7.14"})
        ])

      assert length(Findings.list(project)) == 2
    end

    test "the summary for the agent carries the aliases", %{project: project} do
      {:ok, _} = Findings.submit(project, "Claude", [finding(%{aliases: ["GHSA-x-y-z"]})])
      assert [%{aliases: aliases}] = project |> Findings.list() |> Enum.map(&Findings.summary/1)
      assert "GHSA-X-Y-Z" in aliases
    end
  end

  describe "propagation to other applications" do
    setup do
      {other, _} = project_fixture(%{name: "acme-billing"})
      %{other: other}
    end

    defp open_for(project), do: Findings.list(project, "open")

    test "the same version in another application becomes an exact propagated finding", %{
      project: project,
      other: other
    } do
      {:ok, _} = Inventory.record_snapshot(other, payload("1.16.0"))
      {:ok, _} = Findings.submit(project, "claude", [finding()])

      assert [propagated] = open_for(other)
      assert propagated.origin == "propagated"
      assert propagated.confidence == "exact"
      assert propagated.propagated_from == "acme-api (production)"
      assert propagated.reported_by == "skeleton-app-vision"
      assert propagated.reachability == nil
      assert propagated.installed_version == "1.16.0"
    end

    test "a version below the fixed one is probable; without an affected range it is not certain",
         %{
           project: project,
           other: other
         } do
      {:ok, _} = Inventory.record_snapshot(other, payload("1.15.3"))
      {:ok, _} = Findings.submit(project, "claude", [finding()])

      assert [%{confidence: "probable", installed_version: "1.15.3"}] = open_for(other)
    end

    test "affected_from excludes versions before the affected range", %{
      project: project,
      other: other
    } do
      {:ok, _} = Inventory.record_snapshot(other, payload("1.15.3"))
      {:ok, _} = Findings.submit(project, "claude", [finding(%{affected_from: "1.16.0"})])

      assert open_for(other) == []
    end

    test "an already fixed version or a missing package get nothing", %{
      project: project,
      other: other
    } do
      {:ok, _} = Inventory.record_snapshot(other, payload("1.16.2"))
      {third, _} = project_fixture(%{name: "acme-web"})

      {:ok, _} =
        Inventory.record_snapshot(
          third,
          valid_payload(%{
            "components" => [%{"ecosystem" => "hex", "name" => "phoenix", "version" => "1.7.14"}]
          })
        )

      {:ok, _} = Findings.submit(project, "claude", [finding()])

      assert open_for(other) == []
      assert open_for(third) == []
    end

    test "an application that arrives later is flagged right away", %{
      project: project,
      other: other
    } do
      {:ok, _} = Findings.submit(project, "claude", [finding()])
      assert open_for(other) == []

      {:ok, _} = Inventory.record_snapshot(other, payload("1.16.0"))
      assert Findings.propagate_to(other) == 1
      assert [%{origin: "propagated", confidence: "exact"}] = open_for(other)

      # repeating does not duplicate
      assert Findings.propagate_to(other) == 0
      assert length(open_for(other)) == 1
    end

    test "other environments of the same application get it too", %{project: project} do
      staging = environment_fixture(project, "staging")
      {:ok, _} = Inventory.record_snapshot(staging, payload("1.16.0"))
      {:ok, _} = Findings.submit(project, "claude", [finding()])

      assert [%{propagated_from: "acme-api (production)"}] = open_for(staging)
    end

    test "a propagated finding resolves itself when the application is deployed with the fixed version",
         %{
           project: project,
           other: other
         } do
      {:ok, _} = Inventory.record_snapshot(other, payload("1.16.0"))
      {:ok, _} = Findings.submit(project, "claude", [finding()])
      assert [_] = open_for(other)

      {:ok, _} = Inventory.record_snapshot(other, payload("1.16.2"))
      assert open_for(other) == []
      assert [%{status: "resolved", origin: "propagated"}] = Findings.list(other, "resolved")
    end

    test "dismissing at the target does not affect the source, and propagation does not reopen dismissed ones",
         %{
           project: project,
           other: other
         } do
      {:ok, _} = Inventory.record_snapshot(other, payload("1.16.0"))
      {:ok, _} = Findings.submit(project, "claude", [finding()])
      [propagated] = open_for(other)
      {:ok, _} = Findings.dismiss(propagated, "claude", "we do not use multipart")

      {:ok, _} = Findings.submit(project, "claude", [finding()])

      assert open_for(other) == []
      assert [%{status: "dismissed"}] = Findings.list(other, "dismissed")
      assert [%{status: "open", origin: "agent"}] = open_for(project)
    end

    test "the agent confirms a propagated one: it becomes confirmed and gains reachability", %{
      project: project,
      other: other
    } do
      {:ok, _} = Inventory.record_snapshot(other, payload("1.16.0"))
      {:ok, _} = Findings.submit(project, "claude", [finding()])

      {:ok, %{results: [%{action: "updated"}]}} =
        Findings.submit(other, "gpt", [finding(%{reachability: "unreachable"})])

      assert [%{origin: "agent", confidence: "confirmed", propagated_from: nil} = f] =
               open_for(other)

      assert f.reachability == "unreachable"
    end

    test "a propagated finding does not propagate again", %{project: project, other: other} do
      {third, _} = project_fixture(%{name: "acme-web"})
      {:ok, _} = Inventory.record_snapshot(other, payload("1.16.0"))
      {:ok, _} = Findings.submit(project, "claude", [finding()])

      {:ok, _} = Inventory.record_snapshot(third, payload("1.16.0"))
      assert Findings.propagate_to(third) == 1
      assert [%{propagated_from: "acme-api (production)"}] = open_for(third)
    end

    test "the summary shows origin and confidence to the agent", %{project: project, other: other} do
      {:ok, _} = Inventory.record_snapshot(other, payload("1.15.3"))
      {:ok, _} = Findings.submit(project, "claude", [finding()])

      assert %{
               origin: "propagated",
               confidence: "probable",
               propagated_from: "acme-api (production)"
             } =
               other |> open_for() |> hd() |> Findings.summary()
    end
  end

  describe "MCP tools" do
    setup %{project: project} do
      frame = Frame.assign(%Frame{}, %{agent_token: %{name: "Claude"}})
      %{frame: frame, project: project}
    end

    defp decode(%{content: [%{"text" => text}]}), do: Jason.decode!(text)

    test "submit_findings and list_findings close the cycle", %{frame: frame, project: project} do
      {:reply, %{isError: false} = submitted, _} =
        Tools.SubmitFindings.execute(%{application: project.name, findings: [finding()]}, frame)

      assert %{"results" => [%{"action" => "created"}]} = decode(submitted)

      {:ok, _} = Inventory.record_snapshot(project, payload("1.16.2"))

      {:reply, listed, _} = Tools.ListFindings.execute(%{application: project.name}, frame)
      assert %{"total" => 1, "findings" => [f]} = decode(listed)
      assert f["status"] == "resolved"
      assert f["reported_version"] == "1.16.0"
      assert f["current_version"] == "1.16.2"
      assert f["reported_by"] == "Claude"

      {:reply, only_open, _} =
        Tools.ListFindings.execute(%{application: project.name, status: "open"}, frame)

      assert %{"total" => 0} = decode(only_open)
    end

    test "a read-only access queries, but does not record or dismiss", %{project: project} do
      read_frame = Frame.assign(%Frame{}, %{agent_token: %{name: "Reader", scope: "read"}})
      {:ok, %{results: [r]}} = Findings.submit(project, "Claude", [finding()])

      {:reply, listed, _} = Tools.ListFindings.execute(%{application: project.name}, read_frame)
      assert %{"total" => 1} = decode(listed)

      {:reply, %{isError: true} = denied, _} =
        Tools.SubmitFindings.execute(
          %{application: project.name, findings: [finding(%{package: "other"})]},
          read_frame
        )

      assert [%{"text" => text}] = denied.content
      assert text =~ "read only"
      assert length(Findings.list(project)) == 1

      {:reply, %{isError: true}, _} =
        Tools.DismissFinding.execute(
          %{application: project.name, finding_id: r.id, reason: "false positive"},
          read_frame
        )

      assert [%{status: "open"}] = Findings.list(project)
    end

    test "an access with write permission keeps working", %{project: project} do
      write_frame = Frame.assign(%Frame{}, %{agent_token: %{name: "Writer", scope: "write"}})

      assert {:reply, %{isError: false}, _} =
               Tools.SubmitFindings.execute(
                 %{application: project.name, findings: [finding()]},
                 write_frame
               )
    end

    test "dismiss_finding requires a finding of the application itself", %{
      frame: frame,
      project: project
    } do
      {:ok, %{results: [r]}} = Findings.submit(project, "Claude", [finding()])

      {other, _} = project_fixture(%{name: "other-app"})

      assert {:reply, %{isError: true}, _} =
               Tools.DismissFinding.execute(
                 %{application: other.name, finding_id: r.id, reason: "access test"},
                 frame
               )

      assert {:reply, %{isError: false}, _} =
               Tools.DismissFinding.execute(
                 %{application: project.name, finding_id: r.id, reason: "false positive"},
                 frame
               )
    end

    test "the submit_findings schema requires the finding fields" do
      schema = Tools.SubmitFindings.input_schema()
      assert "findings" in schema["required"]
      item = schema["properties"]["findings"]["items"]
      assert "package" in item["required"]
      assert "severity" in item["required"]
    end
  end
end
