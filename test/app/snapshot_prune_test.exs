defmodule App.SnapshotPruneTest do
  use App.DataCase, async: false

  import App.InventoryFixtures

  alias App.Inventory
  alias App.Inventory.{Component, Snapshot}
  alias App.Repo

  defp payload(version) do
    valid_payload(%{
      "components" => [%{"ecosystem" => "hex", "name" => "plug", "version" => version}]
    })
  end

  defp snapshot_count(project),
    do: Repo.aggregate(from(s in Snapshot, where: s.project_id == ^project.id), :count)

  setup do
    Application.put_env(:app, :snapshots_keep, 3)
    on_exit(fn -> Application.delete_env(:app, :snapshots_keep) end)

    {project, _} = project_fixture()
    %{project: project}
  end

  test "mantém só os mais recentes e sempre o atual", %{project: project} do
    for v <- ~w(1.0.0 1.0.1 1.0.2 1.0.3 1.0.4 1.0.5) do
      {:ok, _} = Inventory.record_snapshot(project, payload(v))
    end

    assert snapshot_count(project) == 3
    current = Inventory.get_project!(project.id)
    assert Repo.get!(Snapshot, current.current_snapshot_id)
  end

  test "os componentes dos snapshots apagados saem junto", %{project: project} do
    for v <- ~w(1.0.0 1.0.1 1.0.2 1.0.3 1.0.4) do
      {:ok, _} = Inventory.record_snapshot(project, payload(v))
    end

    snapshot_ids = Repo.all(from s in Snapshot, where: s.project_id == ^project.id, select: s.id)
    assert Repo.aggregate(Component, :count) == length(snapshot_ids)
  end

  test "voltar a uma versão já apagada cria o snapshot de novo, sem erro", %{project: project} do
    for v <- ~w(1.0.0 1.0.1 1.0.2 1.0.3 1.0.0) do
      assert {:ok, _} = Inventory.record_snapshot(project, payload(v))
    end

    assert snapshot_count(project) == 3
  end

  test "outro ambiente não é afetado", %{project: project} do
    other = environment_fixture(project, "staging")
    {:ok, _} = Inventory.record_snapshot(other, payload("9.9.9"))

    for v <- ~w(1.0.0 1.0.1 1.0.2 1.0.3 1.0.4) do
      {:ok, _} = Inventory.record_snapshot(project, payload(v))
    end

    assert snapshot_count(other) == 1
  end
end
