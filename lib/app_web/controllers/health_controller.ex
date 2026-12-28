defmodule AppWeb.HealthController do
  @moduledoc "Health route without login, for the proxy and uptime monitors. Checks that the database answers."
  use AppWeb, :controller

  def show(conn, _params) do
    case Ecto.Adapters.SQL.query(App.Repo, "SELECT 1", []) do
      {:ok, _} -> json(conn, %{status: "ok"})
      _ -> conn |> put_status(:service_unavailable) |> json(%{status: "database_unavailable"})
    end
  end
end
