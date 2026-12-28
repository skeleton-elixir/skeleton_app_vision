defmodule App.Repo.Migrations.AddSolutionToFindings do
  use Ecto.Migration

  def change do
    alter table(:findings) do
      # How to fix it, written by an agent. The OSV match never touches this.
      add :solution, :text
      add :solution_by, :string
      add :solution_at, :utc_datetime
    end
  end
end
