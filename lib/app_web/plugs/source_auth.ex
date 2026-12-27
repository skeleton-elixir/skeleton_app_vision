defmodule AppWeb.Plugs.SourceAuth do
  @moduledoc """
  Autentica a lib de uma aplicação pelo `Authorization: Bearer <token>` e deixa a aplicação em
  `conn.assigns.source`. O ambiente não vem do token: a lib o informa no corpo da requisição.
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
