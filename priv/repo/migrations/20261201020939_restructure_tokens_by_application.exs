defmodule App.Repo.Migrations.RestructureTokensByApplication do
  use Ecto.Migration

  # Before: there was one token per (name + environment). Now: the token belongs to the application ("source"), and
  # each environment it reports becomes a project. Existing data is preserved: each name becomes an
  # application with the token of the first project of that name.
  def up do
    create table(:sources, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :name, :string, null: false
      add :stack, :string, null: false
      add :token_hash, :string, null: false
      add :token_prefix, :string, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:sources, [:name])
    create unique_index(:sources, [:token_hash])

    alter table(:projects) do
      add :source_id, references(:sources, type: :binary_id, on_delete: :delete_all)
    end

    execute """
    INSERT INTO sources (id, name, stack, token_hash, token_prefix, inserted_at, updated_at)
    SELECT id, name, stack, token_hash, token_prefix, inserted_at, updated_at
    FROM projects
    WHERE rowid IN (SELECT MIN(rowid) FROM projects GROUP BY name)
    """

    execute "UPDATE projects SET source_id = (SELECT s.id FROM sources s WHERE s.name = projects.name)"

    drop unique_index(:projects, [:token_hash])

    alter table(:projects) do
      remove :token_hash
      remove :token_prefix
    end

    create unique_index(:projects, [:source_id, :environment])
  end

  def down do
    raise Ecto.MigrationError, message: "restructure_tokens_by_application cannot be rolled back"
  end
end
