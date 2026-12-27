defmodule AppWeb.HealthControllerTest do
  use AppWeb.ConnCase, async: true

  test "/up responde sem login e confirma o banco", %{conn: conn} do
    conn = get(conn, ~p"/up")
    assert json_response(conn, 200) == %{"status" => "ok"}
  end

  test "o ícone do app é servido sem login", %{conn: conn} do
    for {path, type} <- [
          {"/favicon.svg", "image/svg+xml"},
          {"/favicon.ico", "image/"},
          {"/apple-touch-icon.png", "image/png"}
        ] do
      conn = get(conn, path)
      assert conn.status == 200
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ type
    end
  end
end
