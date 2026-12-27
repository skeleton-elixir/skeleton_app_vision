defmodule App.Mcp.Tools.ListComponents do
  @moduledoc """
  Componentes (dependências e pacotes do SO) que uma aplicação estava rodando ao subir,
  com versão e, quando transitivos, o caminho que os trouxe (`via`).
  """
  use Anubis.Server.Component, type: :tool

  alias App.Inventory
  alias App.Mcp.Tool

  schema do
    field :application, :string, required: true, description: "Nome da aplicação"
    field :environment, :string, description: "Ambiente, se o nome existir em mais de um"

    field :scope, :enum,
      values: ["all", "direct", "transitive"],
      description: "all (padrão), direct ou transitive"

    field :query, :string, description: "Filtra por parte do nome do pacote"
    field :limit, :integer, description: "Máximo de itens (padrão 100, teto 500)"
  end

  @impl true
  def execute(params, frame) do
    with {:ok, project} <- Tool.fetch_project(params.application, Map.get(params, :environment)) do
      {components, total} =
        Inventory.list_components(project,
          scope: scope(Map.get(params, :scope)),
          query: Map.get(params, :query),
          limit: Map.get(params, :limit) || 100
        )

      {:ok,
       %{
         application: project.name,
         total: total,
         returned: length(components),
         components:
           Enum.map(components, fn c ->
             %{
               ecosystem: c.ecosystem,
               name: c.name,
               version: c.version,
               direct: c.direct,
               via: c.via,
               loaded: c.loaded
             }
           end)
       }}
    end
    |> Tool.reply(frame)
  end

  defp scope("direct"), do: :direct
  defp scope("transitive"), do: :transitive
  defp scope(_), do: :all
end
