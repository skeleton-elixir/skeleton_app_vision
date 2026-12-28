defmodule App.Repo.Migrations.AddStaleNotifiedAtToProjects do
  use Ecto.Migration

  def change do
    alter table(:projects) do
      # When we alerted that the application stopped reporting (cleared when it comes back). Avoids repeated alerts.
      add :stale_notified_at, :utc_datetime
    end
  end
end
