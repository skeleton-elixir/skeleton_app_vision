defmodule App.Mcp.Tools.ListComponents do
  @moduledoc """
  Components (dependencies and OS packages) an application was running when it was deployed,
  with version and, when transitive, the path that brought them in (`via`).
  """
  use Anubis.Server.Component, type: :tool

  alias App.Inventory
  alias App.Mcp.Tool

  schema do
    field :application, :string, required: true, description: "Application name"
    field :environment, :string, description: "Environment, if the name exists in more than one"

    field :scope, :enum,
      values: ["all", "direct", "transitive"],
      description: "all (default), direct or transitive"

    field :query, :string, description: "Filters by part of the package name"
    field :limit, :integer, description: "Maximum number of items (default 100, cap 500)"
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
