defmodule App.Mcp.Tools.SaveSolution do
  @moduledoc """
  Grava COMO RESOLVER um achado: o que você descobriu (passos, comandos, mudanças no código, cuidados na
  atualização, link da fonte). Fica registrado em seu nome, aparece na tela e em `list_findings`, e vale
  para o mesmo pacote e vulnerabilidade nas outras aplicações. Enviar de novo substitui o texto.
  Não grave senhas, tokens nem valores de configuração. Exige acesso com permissão de gravação.
  """
  use Anubis.Server.Component, type: :tool

  alias App.Findings
  alias App.Mcp.Tool

  schema do
    field :application, :string, required: true, description: "Nome da aplicação"
    field :environment, :string, description: "Ambiente, se o nome existir em mais de um"
    field :finding_id, :string, required: true, description: "id do achado (veja list_findings)"

    field :solution, :string,
      required: true,
      min_length: 10,
      max_length: 4000,
      description: "Como resolver, em português"
  end

  @impl true
  def execute(params, frame) do
    with :ok <- Tool.require_write(frame),
         {:ok, project} <- Tool.fetch_project(params.application, Map.get(params, :environment)),
         %{} = finding <- Findings.get(project, params.finding_id),
         {:ok, finding, total} <-
           Findings.save_solution(finding, Tool.agent_name(frame), params.solution) do
      {:ok, Map.put(Findings.summary(finding), :applied_to_findings, total)}
    else
      nil -> {:error, "Achado não encontrado nesta aplicação."}
      {:error, _} = error -> error
    end
    |> Tool.reply(frame)
  end
end
