defmodule App.OAuth.Code do
  @moduledoc "Authorization code: valid for a few minutes, only once, and only the hash is stored."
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
