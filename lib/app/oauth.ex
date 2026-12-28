defmodule App.OAuth do
  @moduledoc """
  OAuth 2.1 authorization server for MCP: it is what makes the client (Claude, Cursor...) open the browser,
  ask for authorization and receive a token, with nobody copying and pasting anything.

  1. The client calls `/mcp` without a token and gets a `401` pointing to the metadata.
  2. It registers at `/oauth/register` and opens `/oauth/authorize` in the browser (PKCE S256 required).
  3. Whoever has the panel password authorizes (read only, unless write is checked).
  4. The client exchanges the code at `/oauth/token`. The token lasts 1 h and is renewed with the refresh token.

  The authorized access is an `App.Agents.AgentToken`: it shows up under **Tokens** and is revoked there.
  """
  use Gettext, backend: AppWeb.Gettext
  import Ecto.Query

  alias App.Agents.AgentToken
  alias App.OAuth.{Client, Code}
  alias App.Repo

  @access_ttl 3_600
  @refresh_ttl 30 * 86_400
  @code_ttl 300
  @max_clients 200
  @loopback ~w(localhost 127.0.0.1 ::1)

  def issuer, do: AppWeb.Endpoint.url()
  def resource, do: issuer() <> "/mcp"
  def resource_metadata_url, do: issuer() <> "/.well-known/oauth-protected-resource/mcp"

  # ── registration ────────────────────────────────────────────────────────

  def register(params) do
    prune_clients()
    name = params["client_name"]
    uris = params["redirect_uris"]

    cond do
      not (is_binary(name) and String.trim(name) != "" and String.length(name) <= 80) ->
        {:error, "invalid_client_metadata"}

      not (is_list(uris) and uris != [] and length(uris) <= 10 and
               Enum.all?(uris, &redirect_ok?/1)) ->
        {:error, "invalid_redirect_uri"}

      Repo.aggregate(Client, :count) >= @max_clients ->
        {:error, "temporarily_unavailable"}

      true ->
        {:ok,
         Repo.insert!(%Client{client_id: random("avc_"), client_name: name, redirect_uris: uris})}
    end
  end

  # Registration is open: whatever spent a day without becoming an access is discarded.
  defp prune_clients do
    limit = DateTime.add(now(), -86_400)
    used = from t in AgentToken, where: not is_nil(t.client_id), select: t.client_id

    Repo.delete_all(
      from c in Client, where: c.inserted_at < ^limit and c.client_id not in subquery(used)
    )
  end

  # HTTPS or the machine itself: the code never travels in clear text over the network.
  defp redirect_ok?(uri) when is_binary(uri) and byte_size(uri) <= 500 do
    case URI.parse(uri) do
      %URI{fragment: f} when not is_nil(f) -> false
      %URI{scheme: "https", host: host} -> is_binary(host) and host != ""
      %URI{scheme: "http", host: host} -> host in @loopback
      _ -> false
    end
  end

  defp redirect_ok?(_), do: false

  # ── authorization ───────────────────────────────────────────────────────

  @doc """
  Validates the `/oauth/authorize` request. `{:error, :page, msg}` when the return address cannot be
  trusted (shown on screen); `{:error, :redirect, code}` when the error can be sent back to the client.
  """
  def validate_request(params) do
    client = is_binary(params["client_id"]) && Repo.get(Client, params["client_id"])

    cond do
      !client ->
        {:error, :page,
         gettext("Unknown client. Remove the connection in your program and connect again.")}

      not registered?(client, params["redirect_uri"]) ->
        {:error, :page, gettext("The return address is not the one this client registered.")}

      params["response_type"] != "code" ->
        {:error, :redirect, "unsupported_response_type"}

      params["code_challenge_method"] != "S256" or not is_binary(params["code_challenge"]) ->
        {:error, :redirect, "invalid_request"}

      params["resource"] && String.trim_trailing(params["resource"], "/") != resource() ->
        {:error, :redirect, "invalid_target"}

      true ->
        {:ok, client}
    end
  end

  # On loopback the port changes on every run (RFC 8252).
  defp registered?(client, uri) when is_binary(uri) do
    Enum.any?(client.redirect_uris, fn registered ->
      registered == uri or same_loopback?(URI.parse(registered), URI.parse(uri))
    end)
  end

  defp registered?(_, _), do: false

  defp same_loopback?(%URI{scheme: "http", host: host} = a, %URI{scheme: "http", host: host} = b)
       when host in @loopback,
       do: {a.path, a.query, a.userinfo} == {b.path, b.query, b.userinfo} and is_nil(b.fragment)

  defp same_loopback?(_, _), do: false

  @doc "Generates the code after the person has authorized."
  def create_code(client, params, scope) when scope in ~w(read write) do
    code = random("avz_")
    Repo.delete_all(from c in Code, where: c.expires_at < ^now())

    Repo.insert!(%Code{
      code_hash: hash(code),
      client_id: client.client_id,
      redirect_uri: params["redirect_uri"],
      code_challenge: params["code_challenge"],
      scope: scope,
      expires_at: DateTime.add(now(), @code_ttl)
    })

    code
  end

  # ── tokens ──────────────────────────────────────────────────────────────

  def token(%{"grant_type" => "authorization_code", "code" => code} = params)
      when is_binary(code) do
    query = from c in Code, where: c.code_hash == ^hash(code), select: c

    # Deleting is what guarantees single use.
    with {1, [grant]} <- Repo.delete_all(query),
         true <- DateTime.compare(grant.expires_at, now()) == :gt,
         true <- grant.client_id == params["client_id"],
         true <- grant.redirect_uri == params["redirect_uri"],
         true <- pkce?(grant.code_challenge, params["code_verifier"]),
         %Client{} = client <- Repo.get(Client, grant.client_id) do
      {tokens, changes} = new_tokens()

      %AgentToken{
        name: "#{client.client_name} (OAuth)",
        client_id: client.client_id,
        scope: grant.scope
      }
      |> Ecto.Changeset.change(changes)
      |> Repo.insert!()

      {:ok, Map.put(tokens, :scope, grant.scope)}
    else
      _ -> {:error, "invalid_grant"}
    end
  end

  def token(%{"grant_type" => "refresh_token", "refresh_token" => refresh} = params)
      when is_binary(refresh) do
    old = hash(refresh)

    case Repo.get_by(AgentToken, refresh_hash: old) do
      %AgentToken{revoked_at: nil} = grant ->
        if grant.client_id == params["client_id"] and
             DateTime.compare(grant.refresh_expires_at, now()) == :gt,
           do: rotate(grant, old),
           else: {:error, "invalid_grant"}

      _ ->
        # An already used refresh token showing up again indicates a leak: kill the access.
        Repo.update_all(
          from(t in AgentToken, where: t.previous_refresh_hash == ^old and is_nil(t.revoked_at)),
          set: [revoked_at: now()]
        )

        {:error, "invalid_grant"}
    end
  end

  def token(%{"grant_type" => type}) when type in ~w(authorization_code refresh_token),
    do: {:error, "invalid_request"}

  def token(_), do: {:error, "unsupported_grant_type"}

  defp rotate(grant, old) do
    {tokens, changes} = new_tokens()
    query = from t in AgentToken, where: t.id == ^grant.id and t.refresh_hash == ^old

    case Repo.update_all(query, set: [previous_refresh_hash: old] ++ Map.to_list(changes)) do
      {1, _} -> {:ok, Map.put(tokens, :scope, grant.scope)}
      _ -> {:error, "invalid_grant"}
    end
  end

  defp new_tokens do
    access = random("avm_")
    refresh = random("avr_")

    {%{
       access_token: access,
       token_type: "Bearer",
       expires_in: @access_ttl,
       refresh_token: refresh
     },
     %{
       token_hash: hash(access),
       token_prefix: String.slice(access, 0, 8),
       expires_at: DateTime.add(now(), @access_ttl),
       refresh_hash: hash(refresh),
       refresh_expires_at: DateTime.add(now(), @refresh_ttl)
     }}
  end

  defp pkce?(challenge, verifier) when is_binary(verifier) do
    Plug.Crypto.secure_compare(
      challenge,
      Base.url_encode64(:crypto.hash(:sha256, verifier), padding: false)
    )
  end

  defp pkce?(_, _), do: false

  defp random(prefix),
    do: prefix <> Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)

  defp hash(value), do: :crypto.hash(:sha256, value) |> Base.encode16(case: :lower)
  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
