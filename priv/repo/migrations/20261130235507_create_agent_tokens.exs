defmodule App.Repo.Migrations.CreateAgentTokens do
  use Ecto.Migration

  def change do
    create table(:agent_tokens, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :name, :string, null: false
      add :token_hash, :string, null: false
      add :token_prefix, :string, null: false
      add :last_used_at, :utc_datetime
      add :revoked_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:agent_tokens, [:token_hash])
  end
end
