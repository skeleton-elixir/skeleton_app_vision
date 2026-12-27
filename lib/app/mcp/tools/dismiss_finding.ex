defmodule App.Mcp.Tools.DismissFinding do
  @moduledoc """
  Descarta um achado que NÃO é um problema real (falso positivo, função não alcançável, risco aceito).
  O motivo é obrigatório e fica registrado em seu nome. Para algo que foi corrigido, não use: o status
  `resolved` vem sozinho quando a aplicação sobe com a versão nova.
  """
  use Anubis.Server.Component, type: :tool

  alias App.Findings
  alias App.Mcp.Tool

  schema do
    field :application, :string, required: true, description: "Nome da aplicação"
    field :environment, :string, description: "Ambiente, se o nome existir em mais de um"
    field :finding_id, :string, required: true, description: "id do achado (veja list_findings)"

    field :reason, :string,
      required: true,
      min_length: 5,
      max_length: 1000,
      description: "Por que descartar"
  end

  @impl true
  def execute(params, frame) do
    with :ok <- Tool.require_write(frame),
         {:ok, project} <- Tool.fetch_project(params.application, Map.get(params, :environment)),
         %{} = finding <- Findings.get(project, params.finding_id),
         {:ok, finding} <- Findings.dismiss(finding, Tool.agent_name(frame), params.reason) do
      {:ok, Findings.summary(finding)}
    else
      nil -> {:error, "Achado não encontrado nesta aplicação."}
      {:error, %Ecto.Changeset{}} -> {:error, "Não foi possível descartar o achado."}
      {:error, _} = error -> error
    end
    |> Tool.reply(frame)
  end
end
