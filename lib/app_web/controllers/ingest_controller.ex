defmodule AppWeb.IngestController do
  @moduledoc "Rota protegida onde as libs enviam o inventário e o heartbeat."
  use AppWeb, :controller

  alias App.Inventory

  def create(conn, params) do
    case Inventory.ingest(conn.assigns.source, params) do
      {:ok, project, {snapshot, status}} ->
        # Inventário novo: confere os achados abertos dos agentes contra ele.
        if status == :new do
          App.Findings.reconcile(project)
          # E o que os agentes já confirmaram em outras aplicações com os mesmos pacotes.
          App.Findings.propagate_to(project)
          # Cruzamento com os avisos oficiais (OSV.dev), em segundo plano.
          App.Advisories.check_later(project)
        end

        conn
        |> put_status(if status == :new, do: :created, else: :ok)
        |> json(%{
          status: status,
          environment: project.environment,
          fingerprint: snapshot.fingerprint
        })

      {:error, :too_many_environments} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{errors: %{environment: ["esta aplicação já tem o máximo de ambientes"]}})

      {:error, :invalid_environment} ->
        conn |> put_status(:unprocessable_entity) |> json(%{errors: %{environment: ["inválido"]}})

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
