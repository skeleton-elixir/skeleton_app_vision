defmodule App.Repo.Migrations.CreateInventoryParts do
  use Ecto.Migration

  def change do
    # The last report of each lib in an environment; the inventory is the sum of them.
    create table(:inventory_parts, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :project_id, references(:projects, type: :binary_id, on_delete: :delete_all),
        null: false

      add :lib, :string, null: false
      add :fingerprint, :string, null: false
      add :data, :map, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:inventory_parts, [:project_id, :lib])
  end
end
