defmodule App.Agents.AgentToken do
  @moduledoc "Bearer token of an external agent (Claude, GPT, in-house...) that accesses MCP. Only the hash is stored."
  use Ecto.Schema
  use Gettext, backend: AppWeb.Gettext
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
    # Only for accesses authorized through OAuth (see `App.OAuth`).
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
    |> validate_required([:name], message: dgettext_noop("errors", "is required"))
    |> validate_inclusion(:scope, @scopes,
      message: dgettext_noop("errors", "is not a valid permission")
    )
    |> validate_length(:name, max: 100, message: max_length_message())
  end

  defp max_length_message do
    {msgid, _plural} =
      dngettext_noop(
        "errors",
        "must be at most %{count} characters",
        "must be at most %{count} characters"
      )

    msgid
  end
end
