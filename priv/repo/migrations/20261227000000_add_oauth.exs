defmodule App.Repo.Migrations.AddOauth do
  use Ecto.Migration

  def change do
    create table(:oauth_clients, primary_key: false) do
      add :client_id, :string, primary_key: true
      add :client_name, :string, null: false
      add :redirect_uris, {:array, :string}, null: false

      timestamps(type: :utc_datetime)
    end

    create table(:oauth_codes, primary_key: false) do
      add :code_hash, :string, primary_key: true
      add :client_id, :string, null: false
      add :redirect_uri, :string, null: false
      add :code_challenge, :string, null: false
      add :scope, :string, null: false
      add :expires_at, :utc_datetime, null: false
    end

    # An access authorized through OAuth is an agent_token that expires and renews itself.
    alter table(:agent_tokens) do
      add :client_id, :string
      add :expires_at, :utc_datetime
      add :refresh_hash, :string
      add :previous_refresh_hash, :string
      add :refresh_expires_at, :utc_datetime
    end

    create index(:agent_tokens, [:refresh_hash])
    create index(:agent_tokens, [:previous_refresh_hash])
  end
end
