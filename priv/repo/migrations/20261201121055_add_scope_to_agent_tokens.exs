defmodule App.Repo.Migrations.AddScopeToAgentTokens do
  use Ecto.Migration

  def change do
    alter table(:agent_tokens) do
      # "write": consulta, grava e descarta achados (o que já existia). "read": só consulta.
      add :scope, :string, null: false, default: "write"
    end
  end
end
