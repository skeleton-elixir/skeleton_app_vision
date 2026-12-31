defmodule AppWeb.HealthController do
  @moduledoc "Health route without login, for the proxy and uptime monitors. Checks that the database answers."
  use AppWeb, :controller

  def show(conn, _params) do
    # Lets a CI step check, before sending, that this server sums the reports of several libs.
    conn = put_resp_header(conn, "x-vision-features", "multiple-libs")

    case Ecto.Adapters.SQL.query(App.Repo, "SELECT 1", []) do
      {:ok, _} -> json(conn, %{status: "ok"})
      _ -> conn |> put_status(:service_unavailable) |> json(%{status: "database_unavailable"})
    end
  end
end
