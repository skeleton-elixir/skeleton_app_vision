defmodule App.Repo.Migrations.CreateInventory do
  use Ecto.Migration

  def change do
    create table(:projects, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :name, :string, null: false
      add :stack, :string, null: false
      add :environment, :string, null: false, default: "production"
      add :token_hash, :string, null: false
      add :token_prefix, :string, null: false
      add :last_seen_at, :utc_datetime

      # no FK: projects and snapshots reference each other and SQLite cannot alter constraints later
      add :current_snapshot_id, :binary_id

      timestamps(type: :utc_datetime)
    end

    create unique_index(:projects, [:token_hash])
    create unique_index(:projects, [:name, :environment])

    create table(:snapshots, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :project_id, references(:projects, type: :binary_id, on_delete: :delete_all),
        null: false

      add :fingerprint, :string, null: false
      add :lib_name, :string
      add :lib_version, :string
      add :started_at, :utc_datetime
      add :received_at, :utc_datetime, null: false
      add :os, :map, null: false
      add :runtime, {:array, :map}, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:snapshots, [:project_id, :fingerprint])

    create table(:components, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :snapshot_id, references(:snapshots, type: :binary_id, on_delete: :delete_all),
        null: false

      add :ecosystem, :string, null: false
      add :name, :string, null: false
      add :version, :string, null: false
      add :direct, :boolean, null: false, default: true
      add :via, {:array, :string}, null: false
      add :loaded, :boolean
    end

    create index(:components, [:snapshot_id])
    create index(:components, [:ecosystem, :name])
  end
end
