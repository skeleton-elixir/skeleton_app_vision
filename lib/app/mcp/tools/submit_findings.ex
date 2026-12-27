defmodule App.Mcp.Tools.SubmitFindings do
  @moduledoc """
  Grava os achados (vulnerabilidades, riscos, versões ruins) que você identificou numa aplicação.

  ANTES de analisar de novo, chame `list_findings` para ver o que já foi reportado e o que foi
  resolvido. Reenviar o mesmo achado (mesmo advisory_id + pacote) atualiza o existente, não duplica.
  A resposta traz o resultado de cada achado (`created`, `updated`, `reopened`, `ignored_dismissed`), o
  status atual, e `resolved_since_last_report`: o que foi resolvido desde o seu último envio nesta aplicação.
  Quem decide que algo foi resolvido é o inventário (a aplicação subiu com outra versão), não você.
  """
  use Anubis.Server.Component, type: :tool

  alias App.Findings
  alias App.Mcp.Tool

  schema do
    field :application, :string, required: true, description: "Nome da aplicação"
    field :environment, :string, description: "Ambiente, se o nome existir em mais de um"

    embeds_many :findings, required: true do
      field :package, :string, required: true, description: "Nome do pacote afetado"

      field :installed_version, :string,
        required: true,
        description: "Versão do pacote que você analisou"

      field :severity, :enum,
        values: ["critical", "high", "medium", "low", "info"],
        required: true

      field :title, :string, required: true, max_length: 200

      field :advisory_id, :string,
        max_length: 100,
        description: "Identificador principal; prefira o CVE"

      field :aliases, {:list, :string},
        description:
          "TODOS os outros ids da mesma vulnerabilidade (GHSA-..., OSV-...). Evita achado duplicado"

      field :ecosystem, :string, max_length: 30, description: "hex, npm, debian, alpine..."
      field :fixed_in, :string, max_length: 100, description: "Primeira versão corrigida"

      field :affected_from, :string,
        max_length: 100,
        description:
          "Primeira versão afetada, se souber. Sem ela, só a mesma versão exata é propagada como certa para outras aplicações"

      field :detail, :string, max_length: 4000

      field :recommendation, :string,
        max_length: 2000,
        description: "O que fazer, de forma acionável"

      field :reachability, :enum, values: ["reachable", "unreachable", "unknown"]
      field :evidence, :string, max_length: 1000, description: "Por que é (ou não) alcançável"
    end
  end

  @impl true
  def execute(params, frame) do
    with :ok <- Tool.require_write(frame),
         {:ok, project} <- Tool.fetch_project(params.application, Map.get(params, :environment)) do
      Findings.submit(project, Tool.agent_name(frame), params.findings)
    end
    |> Tool.reply(frame)
  end
end
