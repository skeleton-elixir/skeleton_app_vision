defmodule App.Repo.Migrations.AddScopeToAgentTokens do
  use Ecto.Migration

  def change do
    alter table(:agent_tokens) do
      # "write": queries, records and dismisses findings (what already existed). "read": queries only.
      add :scope, :string, null: false, default: "write"
    end
  end
end
