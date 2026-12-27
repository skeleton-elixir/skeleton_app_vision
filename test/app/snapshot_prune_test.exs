defmodule App.SnapshotPruneTest do
  use App.DataCase, async: false

  import App.InventoryFixtures

  alias App.{Inventory, Repo, Settings}
  alias App.Inventory.{Change, Component, History, Snapshot}

  defp payload(version) do
    valid_payload(%{
      "components" => [%{"ecosystem" => "hex", "name" => "plug", "version" => version}]
    })
  end

  defp report(project, version) do
    {:ok, _} = Inventory.record_snapshot(Inventory.get_project!(project.id), payload(version))
  end

  # Moves the history into the past, as if it had happened `days` ago.
  defp age(days) do
    at = DateTime.utc_now() |> DateTime.add(-days, :day) |> DateTime.truncate(:second)
    Repo.update_all(Change, set: [changed_at: at])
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

  test "expires after one month by default", %{project: project} do
    for v <- ~w(1.0.0 1.0.1), do: report(project, v)
    age(31)
    report(project, "1.0.2")

    # 1.0.1 stays: it is how things were before the change made today.
    assert versions(project) == ~w(1.0.1 1.0.2)
    assert length(History.list(project.id)) == 1
  end

  test "the period can be configured", %{project: project} do
    Settings.put("history_days", 90)
    for v <- ~w(1.0.0 1.0.1), do: report(project, v)
    age(60)
    report(project, "1.0.2")

    assert versions(project) == ~w(1.0.0 1.0.1 1.0.2)
  end
end
