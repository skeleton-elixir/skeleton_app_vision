defmodule App.Repo.Migrations.AddNotifyToProjects do
  use Ecto.Migration

  def change do
    alter table(:projects) do
      # Per-environment alert switch: false silences the "stopped reporting" and the new-finding alerts.
      add :notify, :boolean, null: false, default: true
    end
  end
end
