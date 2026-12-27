defmodule App.Mcp.Tools.ListFindings do
  @moduledoc """
  Os achados já reportados (por você ou por outros agentes) numa aplicação, com o status ATUAL:
  `open`, `resolved` (a aplicação subiu com a correção) ou `dismissed`. Chame antes de reanalisar,
  para comparar com o que já se sabe e não repetir o que já foi resolvido. `current_version` é a versão
  que o inventário mostra agora; `reported_version`, a que foi analisada.

  Os abertos trazem `how_to_fix`: comandos para uma pessoa rodar. `origin: "osv"` é aviso oficial do osv.dev
  cruzado automaticamente, sem análise de alcançabilidade.

  Achados com `origin: "propagated"` não foram analisados nesta aplicação: o skeleton-app-vision os copiou de
  `propagated_from` porque o pacote aparece aqui (`confidence: "exact"` na mesma versão, `"probable"`
  abaixo da `fixed_in`). Confirme no código desta aplicação e reenvie com `submit_findings`.
  """
  use Anubis.Server.Component, type: :tool

  alias App.Findings
  alias App.Mcp.Tool

  schema do
    field :application, :string, required: true, description: "Nome da aplicação"
    field :environment, :string, description: "Ambiente, se o nome existir em mais de um"

    field :status, :enum,
      values: ["open", "resolved", "dismissed"],
      description: "Omita para todos"
  end

  @impl true
  def execute(params, frame) do
    with {:ok, project} <- Tool.fetch_project(params.application, Map.get(params, :environment)) do
      findings = Findings.list(project, Map.get(params, :status))

      {:ok,
       %{
         application: project.name,
         inventory_last_seen_at: project.last_seen_at,
         total: length(findings),
         findings: Enum.map(findings, &Findings.summary/1)
       }}
    end
    |> Tool.reply(frame)
  end
end
