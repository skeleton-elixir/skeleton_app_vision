defmodule App.OAuth.Client do
  @moduledoc "MCP client that registered itself (RFC 7591). Public: it has no secret, only PKCE."
  use Ecto.Schema

  @primary_key {:client_id, :string, autogenerate: false}
  schema "oauth_clients" do
    field :client_name, :string
    field :redirect_uris, {:array, :string}

    timestamps(type: :utc_datetime)
  end
end
