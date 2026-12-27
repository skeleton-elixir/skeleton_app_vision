defmodule App.OAuth.Client do
  @moduledoc "Cliente MCP que se registrou sozinho (RFC 7591). Público: não tem segredo, só PKCE."
  use Ecto.Schema

  @primary_key {:client_id, :string, autogenerate: false}
  schema "oauth_clients" do
    field :client_name, :string
    field :redirect_uris, {:array, :string}

    timestamps(type: :utc_datetime)
  end
end
