defmodule App.Mcp.Tools.GetDependencyPath do
  @moduledoc """
  Explica POR QUE um pacote está numa aplicação: dependência direta, ou o caminho
  de quem a trouxe. Use para dizer qual dependência direta atualizar para corrigir um pacote transitivo.
  """
  use Anubis.Server.Component, type: :tool

  alias App.Inventory
  alias App.Mcp.Tool

  schema do
    field :application, :string, required: true, description: "Nome da aplicação"
    field :package, :string, required: true, description: "Nome do pacote"
    field :environment, :string, description: "Ambiente, se o nome existir em mais de um"
  end

  @impl true
  def execute(params, frame) do
    with {:ok, project} <- Tool.fetch_project(params.application, Map.get(params, :environment)),
         paths when is_list(paths) <- Inventory.dependency_path(project, params.package) do
      {:ok, %{application: project.name, package: params.package, occurrences: paths}}
    else
      nil ->
        {:error,
         "O pacote \"#{params.package}\" não está no inventário de #{params.application}."}

      {:error, _} = error ->
        error
    end
    |> Tool.reply(frame)
  end
end
