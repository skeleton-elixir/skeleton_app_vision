defmodule App.Repo.Migrations.AddRepositoryUrlToSources do
  use Ecto.Migration

  def change do
    alter table(:sources) do
      add :repository_url, :string
    end
  end
end
