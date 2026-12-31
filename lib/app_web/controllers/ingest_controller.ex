defmodule AppWeb.IngestController do
  @moduledoc "Protected route where the libs send the inventory and the heartbeat."
  use AppWeb, :controller

  alias App.Inventory

  def create(conn, params) do
    case Inventory.ingest(conn.assigns.source, params) do
      {:ok, project, {snapshot, status}} ->
        # New inventory: check the agents' open findings against it.
        if status == :new do
          App.Findings.reconcile(project)
          # And what the agents already confirmed in other applications with the same packages.
          App.Findings.propagate_to(project)
          # Match against the official advisories (OSV.dev), in the background.
          App.Advisories.check_later(project)
        end

        conn
        |> put_status(if status == :new, do: :created, else: :ok)
        |> json(%{
          status: status,
          environment: project.environment,
          fingerprint: snapshot.reported_fingerprint
        })

      {:error, :too_many_environments} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{
          errors: %{
            environment: [
              gettext("this application already has the maximum number of environments")
            ]
          }
        })

      {:error, :invalid_environment} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{errors: %{environment: [gettext("is invalid")]}})

      {:error, errors} when is_map(errors) ->
        conn |> put_status(:unprocessable_entity) |> json(%{errors: errors})
    end
  end

  def heartbeat(conn, params) do
    case Inventory.heartbeat_for_source(
           conn.assigns.source,
           params["environment"],
           params["fingerprint"]
         ) do
      :ok -> json(conn, %{status: "ok", resend: false})
      :resend -> json(conn, %{status: "unknown_fingerprint", resend: true})
    end
  end
end
