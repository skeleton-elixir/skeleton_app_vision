defmodule AppWeb.Plugs.PanelAuth do
  @moduledoc """
  Sends people who are not signed in to the panel login page, and remembers where they
  were going. See `AppWeb.PanelSession`.

  `/api` and `/mcp` do NOT go through here: they have their own tokens.
  """
  import Plug.Conn

  def init(opts), do: opts

  def call(conn, _opts) do
    if AppWeb.PanelSession.signed_in?(get_session(conn)) do
      conn
    else
      conn
      |> remember_destination()
      |> Phoenix.Controller.redirect(to: "/login")
      |> halt()
    end
  end

  # Only our own request path is stored, so it cannot redirect to another site.
  defp remember_destination(%{method: "GET"} = conn) do
    query = if conn.query_string == "", do: "", else: "?" <> conn.query_string
    put_session(conn, :return_to, conn.request_path <> query)
  end

  defp remember_destination(conn), do: conn
end
