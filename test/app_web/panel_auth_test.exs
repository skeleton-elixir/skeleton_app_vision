defmodule AppWeb.PanelAuthTest do
  use AppWeb.ConnCase, async: false

  setup do
    Application.put_env(:app, :panel_auth, username: "admin", password: "segredo")
    on_exit(fn -> Application.delete_env(:app, :panel_auth) end)
  end

  test "painel sem credenciais → 401 com desafio", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert response(conn, 401)
    assert get_resp_header(conn, "www-authenticate") != []
  end

  test "senha errada → 401", %{conn: conn} do
    conn =
      conn
      |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("admin", "errada"))
      |> get(~p"/")

    assert response(conn, 401)
  end

  test "credenciais certas abrem o painel", %{conn: conn} do
    conn =
      conn
      |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("admin", "segredo"))
      |> get(~p"/")

    assert html_response(conn, 200) =~ "skeleton-app-vision"
  end

  test "/api e /mcp não usam Basic Auth (têm token próprio)", %{conn: conn} do
    assert conn |> post("/api/ingest", %{}) |> json_response(401) == %{"error" => "unauthorized"}

    assert ["Bearer" <> _] = conn |> post("/mcp", %{}) |> get_resp_header("www-authenticate")
  end
end
