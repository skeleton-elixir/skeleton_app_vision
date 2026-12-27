defmodule App.Repo.Migrations.AddNotifyToProjects do
  use Ecto.Migration

  def change do
    alter table(:projects) do
      # Interruptor de aviso por ambiente: false silencia o alerta de "parou de reportar" e os de achado novo.
      add :notify, :boolean, null: false, default: true
    end
  end
end
