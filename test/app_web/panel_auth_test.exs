defmodule AppWeb.PanelAuthTest do
  use AppWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  setup do
    Application.put_env(:app, :panel_auth, username: "admin", password: "segredo")
    on_exit(fn -> Application.delete_env(:app, :panel_auth) end)
  end

  defp sign_in(conn, password \\ "segredo"),
    do: post(conn, ~p"/login", %{"username" => "admin", "password" => password})

  test "the panel redirects to the login page instead of asking for Basic Auth", %{conn: conn} do
    conn = get(conn, ~p"/")

    assert redirected_to(conn) == "/login"
    assert get_resp_header(conn, "www-authenticate") == []
  end

  test "the login form can be filled by password managers", %{conn: conn} do
    html = conn |> get(~p"/login") |> html_response(200)

    assert html =~ ~s(autocomplete="username")
    assert html =~ ~s(autocomplete="current-password")
    assert html =~ "Entrar"
  end

  test "a wrong password does not sign in", %{conn: conn} do
    conn = sign_in(conn, "errada")

    assert html_response(conn, 401) =~ "Usuário ou senha incorretos."
    assert conn |> get(~p"/") |> redirected_to() == "/login"
  end

  test "signing in goes back to the requested page", %{conn: conn} do
    conn = get(conn, ~p"/findings?x=1")
    conn = sign_in(conn)

    assert redirected_to(conn) == "/findings?x=1"
    assert {:ok, _view, _html} = live(conn, ~p"/tokens")
  end

  test "signing out closes the panel", %{conn: conn} do
    conn = conn |> sign_in() |> delete(~p"/logout")

    assert redirected_to(conn) == "/login"
    assert conn |> get(~p"/") |> redirected_to() == "/login"
  end

  test "changing the password signs people out", %{conn: conn} do
    conn = sign_in(conn)
    Application.put_env(:app, :panel_auth, username: "admin", password: "outra")

    assert conn |> get(~p"/") |> redirected_to() == "/login"
  end

  test "/api and /mcp do not use the panel login (they have their own tokens)", %{conn: conn} do
    assert conn |> post("/api/ingest", %{}) |> json_response(401) == %{"error" => "unauthorized"}

    assert ["Bearer" <> _] = conn |> post("/mcp", %{}) |> get_resp_header("www-authenticate")
  end
end
