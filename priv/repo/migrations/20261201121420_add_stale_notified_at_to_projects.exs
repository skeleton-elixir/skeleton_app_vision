defmodule App.Repo.Migrations.AddStaleNotifiedAtToProjects do
  use Ecto.Migration

  def change do
    alter table(:projects) do
      # Quando avisamos que a aplicação parou de reportar (some quando ela volta). Evita avisar toda hora.
      add :stale_notified_at, :utc_datetime
    end
  end
end
