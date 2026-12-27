defmodule App.Mcp.Tools.FindPackage do
  @moduledoc """
  Em quais aplicações um pacote está e em qual versão. Responde "quem usa o axios 1.7.2?" e dimensiona o
  impacto de uma vulnerabilidade na frota inteira.
  """
  use Anubis.Server.Component, type: :tool

  alias App.Inventory
  alias App.Mcp.Tool

  schema do
    field :package, :string, required: true, description: "Nome exato do pacote"
    field :version, :string, description: "Versão exata, para filtrar"
  end

  @impl true
  def execute(params, frame) do
    matches =
      params.package
      |> Inventory.find_package(Map.get(params, :version))
      |> Enum.map(fn {project, c} ->
        %{
          application: project.name,
          environment: project.environment,
          stack: project.stack,
          ecosystem: c.ecosystem,
          version: c.version,
          direct: c.direct,
          via: c.via
        }
      end)

    Tool.reply(
      {:ok, %{package: params.package, found_in: matches, count: length(matches)}},
      frame
    )
  end
end
