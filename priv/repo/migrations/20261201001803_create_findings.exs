defmodule App.Repo.Migrations.CreateFindings do
  use Ecto.Migration

  def change do
    create table(:findings, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :project_id, references(:projects, type: :binary_id, on_delete: :delete_all),
        null: false

      add :key, :string, null: false
      add :reported_by, :string, null: false
      add :advisory_id, :string
      add :package, :string, null: false
      add :ecosystem, :string
      add :installed_version, :string, null: false
      add :current_version, :string
      add :fixed_in, :string
      add :severity, :string, null: false
      add :title, :string, null: false
      add :detail, :text
      add :recommendation, :text
      add :reachability, :string
      add :evidence, :text
      add :status, :string, null: false
      add :resolution, :string
      add :resolution_note, :text
      add :resolved_at, :utc_datetime_usec
      add :resolved_snapshot_id, :binary_id
      add :first_reported_at, :utc_datetime_usec, null: false
      add :last_reported_at, :utc_datetime_usec, null: false
      add :report_count, :integer, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:findings, [:project_id, :key])
    create index(:findings, [:project_id, :status])
  end
end
