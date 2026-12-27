defmodule AppWeb.ReportController do
  @moduledoc """
  Printable report of the findings. The browser saves it as PDF, so there is no PDF engine
  (nor headless browser) to install on the server.
  """
  use AppWeb, :controller

  alias App.{Findings, Inventory}

  def findings(conn, params) do
    status =
      if params["status"] in ~w(open resolved dismissed), do: params["status"], else: "open"

    project = Enum.find(Inventory.list_projects(), &(&1.id == params["app"]))

    conn
    |> put_root_layout(false)
    |> put_view(AppWeb.ReportHTML)
    |> render(:findings,
      layout: false,
      status: status,
      project: project,
      findings: Findings.list_all(status: status, project_id: project && project.id),
      generated_at: DateTime.utc_now()
    )
  end
end
