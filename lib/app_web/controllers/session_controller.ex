defmodule AppWeb.SessionController do
  @moduledoc "Panel login and logout."
  use AppWeb, :controller

  alias AppWeb.PanelSession

  def new(conn, _params) do
    if PanelSession.signed_in?(get_session(conn)),
      do: redirect(conn, to: "/"),
      else: render_form(conn, nil, "")
  end

  def create(conn, params) do
    if PanelSession.valid_credentials?(params["username"], params["password"]) do
      return_to = get_session(conn, :return_to) || "/"
      conn |> PanelSession.sign_in() |> redirect(to: return_to)
    else
      conn
      |> put_status(:unauthorized)
      |> render_form(gettext("Wrong user or password."), params["username"])
    end
  end

  def delete(conn, _params) do
    conn |> PanelSession.sign_out() |> redirect(to: "/login")
  end

  defp render_form(conn, error, username) do
    conn
    |> put_view(AppWeb.SessionHTML)
    |> render(:new, error: error, username: username, page_title: gettext("Sign in"))
  end
end
