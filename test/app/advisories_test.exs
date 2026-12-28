defmodule App.AdvisoriesTest do
  use App.DataCase, async: false

  import App.InventoryFixtures

  alias App.{Advisories, Findings}
  alias App.Advisories.{CVSS, OSV}

  @hex %{
    "id" => "EEF-CVE-2026-0001",
    "aliases" => ["CVE-2026-0001", "GHSA-aaaa"],
    "summary" => "Flaw in plug",
    "severity" => [
      %{"type" => "CVSS_V3", "score" => "CVSS:3.1/AV:N/AC:L/PR:N/UI:N/S:U/C:H/I:H/A:H"}
    ],
    "affected" => [
      %{
        "package" => %{"ecosystem" => "Hex", "name" => "plug"},
        "ranges" => [%{"events" => [%{"introduced" => "0"}, %{"fixed" => "1.16.2"}]}]
      }
    ]
  }

  # The same flaw, coming from the other database.
  @ghsa %{
    "id" => "GHSA-aaaa",
    "aliases" => ["CVE-2026-0001"],
    "database_specific" => %{"severity" => "HIGH"}
  }

  defp deb(id, events) do
    %{
      "id" => "DEBIAN-#{id}",
      "upstream" => [id],
      "affected" => [
        %{
          "package" => %{"ecosystem" => "Debian:12", "name" => "openssl"},
          "ranges" => [%{"events" => events}]
        }
      ]
    }
  end

  defp stub_osv(by_name) do
    Req.Test.stub(OSV, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)

      response =
        case Jason.decode!(body) do
          %{"queries" => queries} ->
            %{
              "results" =>
                Enum.map(
                  queries,
                  &if(by_name[&1["package"]["name"]], do: %{"vulns" => [%{}]}, else: %{})
                )
            }

          %{"package" => %{"name" => name}} ->
            %{"vulns" => by_name[name]}
        end

      Req.Test.json(conn, response)
    end)
  end

  defp project(components) do
    {project, _} = project_fixture(%{name: "shop"})

    params = %{
      "os" => %{"name" => "Debian", "id" => "debian", "version_id" => "12"},
      "components" => components
    }

    source = App.Repo.get!(App.Inventory.Source, project.source_id)
    {:ok, project, _} = App.Inventory.ingest(source, params)
    project
  end

  defp component(ecosystem, name, version),
    do: %{"ecosystem" => ecosystem, "name" => name, "version" => version}

  test "matches hex and OS packages, merges duplicates and sets aside what has no fix" do
    stub_osv(%{
      "plug" => [@hex, @ghsa],
      "openssl" => [
        deb("CVE-2026-0002", [%{"introduced" => "0"}, %{"fixed" => "3.0.13-1~deb12u1"}]),
        deb("CVE-2026-0003", [%{"introduced" => "0"}])
      ]
    })

    project =
      project([
        component("hex", "plug", "1.16.0"),
        component("deb", "openssl", "3.0.11-1~deb12u2")
      ])

    assert {:ok, %{found: 2, unfixed: 1}} = Advisories.check(project)

    assert [ssl, plug] = project |> Findings.list("open") |> Enum.sort_by(& &1.package)
    assert plug.advisory_id == "CVE-2026-0001"
    assert plug.severity == "high"
    assert plug.fixed_in == "1.16.2"
    assert plug.origin == "osv"
    assert ssl.advisory_id == "CVE-2026-0002"
    assert ssl.fixed_in == "3.0.13-1~deb12u1"

    # Repeating does not duplicate.
    assert {:ok, _} = Advisories.check(project)
    assert length(Findings.list(project, "open")) == 2
  end

  test "resolves when the advisory no longer applies, without touching anything if OSV fails" do
    stub_osv(%{"plug" => [@hex]})
    project = project([component("hex", "plug", "1.16.0")])
    assert {:ok, _} = Advisories.check(project)

    Req.Test.stub(OSV, &Plug.Conn.send_resp(&1, 500, "error"))
    assert {:error, {:http, 500}} = Advisories.check(project)
    assert [_] = Findings.list(project, "open")

    stub_osv(%{})
    assert {:ok, %{found: 0}} = Advisories.check(project)
    assert [] = Findings.list(project, "open")
    assert [%{resolution: "auto_version_changed"}] = Findings.list(project, "resolved")
  end

  test "a dismissed finding stays dismissed" do
    stub_osv(%{"plug" => [@hex]})
    project = project([component("hex", "plug", "1.16.0")])
    {:ok, _} = Advisories.check(project)
    [finding] = Findings.list(project, "open")
    {:ok, _} = Findings.dismiss(finding, "ana", "we do not use it")

    {:ok, _} = Advisories.check(project)
    assert [] = Findings.list(project, "open")
  end

  test "an AI-recorded solution survives the match and applies to the other applications" do
    stub_osv(%{"plug" => [@hex]})
    first = project([component("hex", "plug", "1.16.0")])
    {:ok, _} = Advisories.check(first)
    [finding] = Findings.list(first, "open")
    {:ok, _, 1} = Findings.save_solution(finding, "Claude", "Upgrade plug and run the tests.")

    {:ok, _} =
      Findings.submit(first, "Claude", [
        %{
          package: "plug",
          ecosystem: "hex",
          installed_version: "1.16.0",
          severity: "high",
          title: "Flaw in plug",
          advisory_id: "CVE-2026-0001",
          reachability: "reachable"
        }
      ])

    {:ok, _} = Advisories.check(first)

    assert [
             %{
               origin: "osv",
               reachability: "reachable",
               solution_by: "Claude",
               fixed_in: "1.16.2"
             }
           ] =
             Findings.list(first, "open")

    {other, _} = project_fixture(%{name: "other"})
    source = App.Repo.get!(App.Inventory.Source, other.source_id)

    {:ok, other, _} =
      App.Inventory.ingest(source, %{
        "os" => %{"name" => "Linux"},
        "components" => [component("hex", "plug", "1.16.0")]
      })

    {:ok, _} = Advisories.check(other)
    assert [%{solution: "Upgrade plug" <> _}] = Findings.list(other, "open")
  end

  test "Erlang/OTP: the fixed version comes from the installed branch" do
    ssh = %{
      "id" => "CVE-2026-0009",
      "affected" => [
        %{
          "ranges" => [
            %{
              "type" => "GIT",
              "events" => [%{"fixed" => String.duplicate("a", 40)}],
              "database_specific" => %{
                "extracted_events" => [
                  %{"range" => [%{"introduced" => "0"}, %{"fixed" => "26.2.5.11"}]},
                  %{"range" => [%{"introduced" => "27.0"}, %{"fixed" => "27.3.3"}]}
                ]
              }
            }
          ]
        }
      ]
    }

    stub_osv(%{"github.com/erlang/otp" => [ssh]})
    project = project([component("hex", "jason", "1.4.4")])
    source = App.Repo.get!(App.Inventory.Source, project.source_id)

    {:ok, project, _} =
      App.Inventory.ingest(source, %{
        "os" => %{"name" => "Linux"},
        "runtime" => [%{"name" => "Erlang/OTP", "version" => "27.0"}],
        "components" => [component("hex", "jason", "1.4.4")]
      })

    assert {:ok, %{found: 1}} = Advisories.check(project)
    assert [%{package: "Erlang/OTP", fixed_in: "27.3.3"}] = Findings.list(project, "open")
  end

  test "distribution ecosystem" do
    assert Advisories.distro(%{"id" => "debian", "version_id" => "12"}) == "Debian:12"
    assert Advisories.distro(%{"id" => "ubuntu", "version_id" => "24.04"}) == "Ubuntu:24.04:LTS"
    assert Advisories.distro(%{"id" => "ubuntu", "version_id" => "25.10"}) == "Ubuntu:25.10"
    assert Advisories.distro(%{"id" => "alpine", "version_id" => "3.19.1"}) == "Alpine:v3.19"
    assert Advisories.distro(%{"name" => "macOS"}) == nil
  end

  test "severity from the CVSS vector" do
    v3 = &CVSS.severity(%{"severity" => [%{"type" => "CVSS_V3", "score" => &1}]})
    assert v3.("CVSS:3.1/AV:N/AC:L/PR:N/UI:N/S:U/C:H/I:H/A:H") == "critical"
    assert v3.("CVSS:3.1/AV:N/AC:L/PR:N/UI:N/S:U/C:N/I:N/A:L") == "medium"
    assert CVSS.severity(%{}) == "medium"
  end
end
