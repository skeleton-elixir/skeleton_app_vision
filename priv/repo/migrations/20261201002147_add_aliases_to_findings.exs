defmodule App.Repo.Migrations.AddAliasesToFindings do
  use Ecto.Migration

  def change do
    alter table(:findings) do
      add :aliases, {:array, :string}
    end
  end
end
