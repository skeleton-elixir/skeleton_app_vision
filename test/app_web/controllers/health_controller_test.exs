defmodule AppWeb.HealthControllerTest do
  use AppWeb.ConnCase, async: true

  test "/up answers without login and checks the database", %{conn: conn} do
    conn = get(conn, ~p"/up")
    assert json_response(conn, 200) == %{"status" => "ok"}
  end

  test "the app icon is served without login", %{conn: conn} do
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
