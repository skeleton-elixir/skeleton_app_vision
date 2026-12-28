defmodule AppWeb.OAuthController do
  @moduledoc "Endpoints of the MCP OAuth. See `App.OAuth`."
  use AppWeb, :controller

  alias App.OAuth

  def protected_resource(conn, _params) do
    json(conn, %{
      resource: OAuth.resource(),
      authorization_servers: [OAuth.issuer()],
      scopes_supported: ["read", "write"],
      bearer_methods_supported: ["header"]
    })
  end

  def authorization_server(conn, _params) do
    issuer = OAuth.issuer()

    json(conn, %{
      issuer: issuer,
      authorization_endpoint: issuer <> "/oauth/authorize",
      token_endpoint: issuer <> "/oauth/token",
      registration_endpoint: issuer <> "/oauth/register",
      scopes_supported: ["read", "write"],
      response_types_supported: ["code"],
      grant_types_supported: ["authorization_code", "refresh_token"],
      code_challenge_methods_supported: ["S256"],
      token_endpoint_auth_methods_supported: ["none"],
      authorization_response_iss_parameter_supported: true
    })
  end

  def register(conn, params) do
    case OAuth.register(params) do
      {:ok, client} ->
        conn
        |> put_status(:created)
        |> json(%{
          client_id: client.client_id,
          client_name: client.client_name,
          redirect_uris: client.redirect_uris,
          grant_types: ["authorization_code", "refresh_token"],
          response_types: ["code"],
          token_endpoint_auth_method: "none"
        })

      {:error, error} ->
        conn |> put_status(:bad_request) |> json(%{error: error})
    end
  end

  def token(conn, params) do
    conn = put_resp_header(conn, "cache-control", "no-store")

    case OAuth.token(params) do
      {:ok, tokens} -> json(conn, tokens)
      {:error, error} -> conn |> put_status(:bad_request) |> json(%{error: error})
    end
  end

  def authorize(conn, params) do
    with_request(conn, params, fn client ->
      render_consent(conn,
        client: client,
        destination: URI.parse(params["redirect_uri"]).host,
        params: Map.take(params, ~w(client_id redirect_uri response_type code_challenge
                                    code_challenge_method state resource))
      )
    end)
  end

  def decide(conn, params) do
    with_request(conn, params, fn client ->
      if params["decision"] == "allow" do
        scope = if params["write"] == "true", do: "write", else: "read"
        back(conn, params, code: OAuth.create_code(client, params, scope))
      else
        back(conn, params, error: "access_denied")
      end
    end)
  end

  defp with_request(conn, params, fun) do
    case OAuth.validate_request(params) do
      {:ok, client} ->
        fun.(client)

      {:error, :redirect, error} ->
        back(conn, params, error: error)

      {:error, :page, message} ->
        conn |> put_status(:bad_request) |> render_consent(error: message)
    end
  end

  defp render_consent(conn, assigns) do
    conn
    |> put_view(AppWeb.OAuthHTML)
    |> render(:authorize, Keyword.merge([error: nil], assigns))
  end

  defp back(conn, params, result) do
    query =
      result
      |> Keyword.merge(iss: OAuth.issuer())
      |> then(&if(is_binary(params["state"]), do: &1 ++ [state: params["state"]], else: &1))

    uri = URI.parse(params["redirect_uri"])

    merged =
      Map.merge(URI.decode_query(uri.query || ""), Map.new(query, fn {k, v} -> {"#{k}", v} end))

    redirect(conn, external: URI.to_string(%{uri | query: URI.encode_query(merged)}))
  end
end
