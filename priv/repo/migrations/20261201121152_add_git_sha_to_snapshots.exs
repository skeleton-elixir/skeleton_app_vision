defmodule App.Repo.Migrations.AddGitShaToSnapshots do
  use Ecto.Migration

  def change do
    alter table(:snapshots) do
      # Commit que estava rodando quando a aplicação reportou (opcional; vem da lib).
      add :git_sha, :string
    end
  end
end
