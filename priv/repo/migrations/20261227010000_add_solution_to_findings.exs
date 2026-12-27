defmodule App.Repo.Migrations.AddSolutionToFindings do
  use Ecto.Migration

  def change do
    alter table(:findings) do
      # Como resolver, escrito por um agente. O cruzamento com o OSV nunca mexe aqui.
      add :solution, :text
      add :solution_by, :string
      add :solution_at, :utc_datetime
    end
  end
end
