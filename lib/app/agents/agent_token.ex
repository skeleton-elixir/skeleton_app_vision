defmodule App.Agents.AgentToken do
  @moduledoc "Token Bearer de um agente externo (Claude, GPT, interno...) que acessa o MCP. Só o hash é guardado."
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "agent_tokens" do
    field :name, :string
    field :token_hash, :string
    field :token_prefix, :string
    field :last_used_at, :utc_datetime
    field :revoked_at, :utc_datetime
    field :scope, :string, default: "write"
    # Só nos acessos autorizados por OAuth (ver `App.OAuth`).
    field :client_id, :string
    field :expires_at, :utc_datetime
    field :refresh_hash, :string
    field :previous_refresh_hash, :string
    field :refresh_expires_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  @scopes ~w(read write)

  def scopes, do: @scopes

  def changeset(token, attrs) do
    token
    |> cast(attrs, [:name, :scope])
    |> validate_required([:name], message: "obrigatório")
    |> validate_inclusion(:scope, @scopes, message: "permissão inválida")
    |> validate_length(:name, max: 100, message: "no máximo 100 caracteres")
  end
end
