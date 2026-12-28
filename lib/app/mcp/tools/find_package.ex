defmodule App.Mcp.Tools.FindPackage do
  @moduledoc """
  Which applications have a package and at which version. Answers "who uses axios 1.7.2?" and sizes the
  impact of a vulnerability across the whole fleet.
  """
  use Anubis.Server.Component, type: :tool

  alias App.Inventory
  alias App.Mcp.Tool

  schema do
    field :package, :string, required: true, description: "Exact package name"
    field :version, :string, description: "Exact version, to filter by"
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
