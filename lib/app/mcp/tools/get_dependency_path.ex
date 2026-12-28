defmodule App.Mcp.Tools.GetDependencyPath do
  @moduledoc """
  Explains WHY a package is in an application: a direct dependency, or the path through what
  brought it in. Use it to say which direct dependency to upgrade to fix a transitive package.
  """
  use Anubis.Server.Component, type: :tool

  alias App.Inventory
  alias App.Mcp.Tool

  schema do
    field :application, :string, required: true, description: "Application name"
    field :package, :string, required: true, description: "Package name"
    field :environment, :string, description: "Environment, if the name exists in more than one"
  end

  @impl true
  def execute(params, frame) do
    with {:ok, project} <- Tool.fetch_project(params.application, Map.get(params, :environment)),
         paths when is_list(paths) <- Inventory.dependency_path(project, params.package) do
      {:ok, %{application: project.name, package: params.package, occurrences: paths}}
    else
      nil ->
        {:error,
         "The package \"#{params.package}\" is not in the inventory of #{params.application}."}

      {:error, _} = error ->
        error
    end
    |> Tool.reply(frame)
  end
end
