defmodule App.Repo.Migrations.AddVulnerabilitiesToSnapshots do
  use Ecto.Migration

  def change do
    alter table(:snapshots) do
      # nil = not recorded for this version
      add :vulnerabilities, {:array, :map}
      add :checked_at, :utc_datetime
    end
  end
end
