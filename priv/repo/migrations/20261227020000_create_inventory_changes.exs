defmodule App.Repo.Migrations.CreateInventoryChanges do
  use Ecto.Migration

  def up do
    create table(:inventory_changes, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :project_id, references(:projects, type: :binary_id, on_delete: :delete_all),
        null: false

      add :snapshot_id, references(:snapshots, type: :binary_id, on_delete: :delete_all),
        null: false

      add :previous_snapshot_id,
          references(:snapshots, type: :binary_id, on_delete: :nilify_all)

      add :changed_at, :utc_datetime, null: false
    end

    create index(:inventory_changes, [:project_id, :changed_at])

    # Existing snapshots become history too, in the order they arrived.
    execute """
    INSERT INTO inventory_changes (id, project_id, snapshot_id, previous_snapshot_id, changed_at)
    SELECT lower(hex(randomblob(4)) || '-' || hex(randomblob(2)) || '-4' || substr(hex(randomblob(2)), 2)
                 || '-a' || substr(hex(randomblob(2)), 2) || '-' || hex(randomblob(6))),
           project_id, id,
           lag(id) OVER (PARTITION BY project_id ORDER BY inserted_at, id),
           inserted_at
    FROM snapshots
    """
  end

  def down, do: drop(table(:inventory_changes))
end
