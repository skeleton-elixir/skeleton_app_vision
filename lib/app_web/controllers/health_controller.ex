defmodule AppWeb.HealthController do
  @moduledoc "Rota de saúde sem login, para proxy e monitores de uptime. Confere que o banco responde."
  use AppWeb, :controller

  def show(conn, _params) do
    case Ecto.Adapters.SQL.query(App.Repo, "SELECT 1", []) do
      {:ok, _} -> json(conn, %{status: "ok"})
      _ -> conn |> put_status(:service_unavailable) |> json(%{status: "database_unavailable"})
    end
  end
end
