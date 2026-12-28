defmodule AppWeb.OAuthTest do
  use AppWeb.ConnCase, async: false

  alias App.{Agents, Repo}
  alias App.Agents.AgentToken

  @redirect "http://localhost:5555/callback"
  @verifier String.duplicate("v", 50)

  defp register(uris \\ [@redirect]) do
    build_conn()
    |> post("/oauth/register", %{"client_name" => "Claude", "redirect_uris" => uris})
  end

  defp request(client_id) do
    %{
      "client_id" => client_id,
      "redirect_uri" => @redirect,
      "response_type" => "code",
      "code_challenge" => Base.url_encode64(:crypto.hash(:sha256, @verifier), padding: false),
      "code_challenge_method" => "S256",
      "state" => "xyz"
    }
  end

  defp authorize(client_id, extra) do
    conn = post(build_conn(), "/oauth/authorize", Map.merge(request(client_id), extra))
    URI.decode_query(URI.parse(redirected_to(conn)).query)
  end

  defp exchange(params), do: post(build_conn(), "/oauth/token", params)

  defp code_params(client_id, code) do
    %{
      "grant_type" => "authorization_code",
      "client_id" => client_id,
      "code" => code,
      "redirect_uri" => @redirect,
      "code_verifier" => @verifier
    }
  end

  test "the MCP 401 says where to authorize", %{conn: conn} do
    [header] = conn |> post("/mcp", %{}) |> get_resp_header("www-authenticate")
    assert header =~ "/.well-known/oauth-protected-resource/mcp"

    assert %{"authorization_endpoint" => _} =
             build_conn() |> get("/.well-known/oauth-authorization-server") |> json_response(200)
  end

  test "registration, authorization, token, renewal and revocation" do
    %{"client_id" => id} = register() |> json_response(201)

    assert build_conn() |> get("/oauth/authorize", request(id)) |> html_response(200) =~
             "Authorize"

    %{"code" => code, "state" => "xyz", "iss" => _} = authorize(id, %{"decision" => "allow"})

    tokens = exchange(code_params(id, code)) |> json_response(200)
    assert tokens["scope"] == "read"

    assert %AgentToken{scope: "read", name: "Claude (OAuth)"} =
             Agents.authenticate(tokens["access_token"])

    # the code cannot be used twice
    assert exchange(code_params(id, code)) |> json_response(400)

    refresh = %{
      "grant_type" => "refresh_token",
      "client_id" => id,
      "refresh_token" => tokens["refresh_token"]
    }

    renewed = exchange(refresh) |> json_response(200)
    refute Agents.authenticate(tokens["access_token"])
    assert Agents.authenticate(renewed["access_token"])

    # reusing the old refresh token kills the access
    assert exchange(refresh) |> json_response(400)
    refute Agents.authenticate(renewed["access_token"])
  end

  test "write only when checked, and an expired token does not get in" do
    %{"client_id" => id} = register() |> json_response(201)
    %{"code" => code} = authorize(id, %{"decision" => "allow", "write" => "true"})
    tokens = exchange(code_params(id, code)) |> json_response(200)
    assert tokens["scope"] == "write"

    Repo.update_all(AgentToken, set: [expires_at: ~U[2020-01-01 00:00:00Z]])
    refute Agents.authenticate(tokens["access_token"])
  end

  test "refusals: wrong PKCE, deny, foreign redirect and insecure address" do
    %{"client_id" => id} = register() |> json_response(201)

    %{"code" => code} = authorize(id, %{"decision" => "allow"})
    wrong = %{code_params(id, code) | "code_verifier" => "other"}
    assert exchange(wrong) |> json_response(400)

    assert %{"error" => "access_denied"} = authorize(id, %{"decision" => "deny"})

    params = %{request(id) | "redirect_uri" => "https://evil.example/steal"}
    assert build_conn() |> get("/oauth/authorize", params) |> html_response(400)

    assert register(["http://evil.example/cb"]) |> json_response(400)
  end
end
