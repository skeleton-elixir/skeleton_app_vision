defmodule App.SnapshotPruneTest do
  use App.DataCase, async: false

  import App.InventoryFixtures

  alias App.{Findings, Inventory, Repo, Settings}
  alias App.Inventory.{Component, History, Snapshot}

  defp payload(version) do
    valid_payload(%{
      "components" => [%{"ecosystem" => "hex", "name" => "plug", "version" => version}]
    })
  end

  defp report(project, version) do
    {:ok, _} = Inventory.record_snapshot(Inventory.get_project!(project.id), payload(version))
  end

  defp versions(project) do
    ids = Repo.all(from s in Snapshot, where: s.project_id == ^project.id, select: s.id)

    Repo.all(
      from c in Component,
        where: c.snapshot_id in ^ids,
        order_by: c.version,
        select: c.version
    )
  end

  setup do
    {project, _} = project_fixture()
    %{project: project}
  end

  test "keeps every previous state inside the period", %{project: project} do
    for v <- ~w(1.0.0 1.0.1 1.0.2), do: report(project, v)

    assert versions(project) == ~w(1.0.0 1.0.1 1.0.2)

    assert [%{diff: %{changed: [{{"hex", "plug"}, "1.0.1", "1.0.2"}]}}, _, %{diff: nil}] =
             History.list(project.id)
  end

  test "going back to an earlier version is recorded too", %{project: project} do
    for v <- ~w(1.0.0 1.0.1 1.0.0), do: report(project, v)

    assert length(History.list(project.id)) == 3
    assert versions(project) == ~w(1.0.0 1.0.1)
  end

  test "reporting the same inventory again records nothing", %{project: project} do
    for v <- ~w(1.0.0 1.0.0), do: report(project, v)

    assert length(History.list(project.id)) == 1
  end

  test "keeps the last 10 versions by default", %{project: project} do
    for patch <- 10..22, do: report(project, "1.0.#{patch}")

    assert versions(project) == Enum.map(13..22, &"1.0.#{&1}")
    assert [%{current?: true} | _] = list = History.list(project.id)
    assert length(list) == 10
    assert List.last(list).diff == nil
  end

  test "the number of versions can be configured", %{project: project} do
    Settings.put("history_versions", 2)
    for v <- ~w(1.0.0 1.0.1 1.0.2), do: report(project, v)

    assert versions(project) == ~w(1.0.1 1.0.2)
  end

  test "an old version can be deleted, the current one cannot", %{project: project} do
    for v <- ~w(1.0.0 1.0.1 1.0.2), do: report(project, v)
    [current, middle, _] = History.list(project.id)

    assert History.delete(project.id, current.id) == {:error, :current}
    assert History.delete(project.id, Ecto.UUID.generate()) == {:error, :not_found}
    assert History.delete(project.id, middle.id) == :ok

    assert versions(project) == ~w(1.0.0 1.0.2)

    assert [%{diff: %{changed: [{{"hex", "plug"}, "1.0.0", "1.0.2"}]}}, _] =
             History.list(project.id)
  end

  test "each version keeps the vulnerabilities it had", %{project: project} do
    report(project, "1.0.0")

    {:ok, _} =
      Findings.submit(Inventory.get_project!(project.id), "agent", [
        %{
          package: "plug",
          ecosystem: "hex",
          installed_version: "1.0.0",
          fixed_in: "1.0.1",
          advisory_id: "CVE-2026-1",
          severity: "high",
          title: "Header injection"
        }
      ])

    report(project, "1.0.1")
    Findings.reconcile(Inventory.get_project!(project.id))

    assert [new, old] = History.list(project.id)
    assert [%{"advisory_id" => "CVE-2026-1", "version" => "1.0.0"}] = old.vulnerabilities
    # The new one was never checked against the advisories: nothing can be claimed.
    assert new.vulnerabilities == nil
    assert new.gone == []

    Repo.update_all(Snapshot, set: [checked_at: DateTime.utc_now() |> DateTime.truncate(:second)])

    assert [%{vulnerabilities: [], gone: [%{"package" => "plug"}]}, _] = History.list(project.id)
  end
end
