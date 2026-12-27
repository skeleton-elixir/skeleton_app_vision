defmodule App.OAuth.Code do
  @moduledoc "Código de autorização: vale poucos minutos, uma única vez, e só o hash é guardado."
  use Ecto.Schema

  @primary_key {:code_hash, :string, autogenerate: false}
  schema "oauth_codes" do
    field :client_id, :string
    field :redirect_uri, :string
    field :code_challenge, :string
    field :scope, :string
    field :expires_at, :utc_datetime
  end
end
