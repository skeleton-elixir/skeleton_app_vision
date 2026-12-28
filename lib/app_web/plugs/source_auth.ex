defmodule AppWeb.Plugs.SourceAuth do
  @moduledoc """
  Authenticates an application's lib by `Authorization: Bearer <token>` and leaves the application in
  `conn.assigns.source`. The environment does not come from the token: the lib sends it in the request body.
  """
  import Plug.Conn

  alias App.Inventory
  alias App.Inventory.Source

  def init(opts), do: opts

  def call(conn, _opts) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         %Source{} = source <- Inventory.get_source_by_token(token) do
      assign(conn, :source, source)
    else
      _ ->
        conn
        |> put_status(:unauthorized)
        |> Phoenix.Controller.json(%{error: "unauthorized"})
        |> halt()
    end
  end
end
