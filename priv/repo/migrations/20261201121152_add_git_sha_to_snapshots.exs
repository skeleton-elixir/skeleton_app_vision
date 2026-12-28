defmodule App.Repo.Migrations.AddGitShaToSnapshots do
  use Ecto.Migration

  def change do
    alter table(:snapshots) do
      # Commit that was running when the application reported (optional; comes from the lib).
      add :git_sha, :string
    end
  end
end
