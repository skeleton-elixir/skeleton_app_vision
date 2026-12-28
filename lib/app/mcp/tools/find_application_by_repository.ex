defmodule App.Mcp.Tools.FindApplicationByRepository do
  @moduledoc """
  Finds which skeleton-app-vision application corresponds to a repository. Useful when you are INSIDE an
  application's folder (for example, Claude Code running in the project): get the address with
  `git remote get-url origin` and pass it here. Accepts https, ssh, with or without `.git`. Returns the
  application name and the environments, which you use in the other tools (`list_findings`, `get_application`...).
  """
  use Anubis.Server.Component, type: :tool

  alias App.Inventory
  alias App.Mcp.Tool

  schema do
    field :repository, :string,
      required: true,
      description: "Repository address (output of `git remote get-url origin`)"
  end

  @impl true
  def execute(params, frame) do
    matches =
      params.repository
      |> Inventory.find_sources_by_repository()
      |> Enum.map(fn source ->
        %{
          application: source.name,
          stack: source.stack,
          repository: source.repository_url,
          environments: Enum.map(source.projects, & &1.environment)
        }
      end)

    hint =
      if matches == [],
        do:
          "No application is registered with this repository. Ask to register the link on the Tokens screen, or use list_applications."

    Tool.reply({:ok, %{repository: params.repository, matches: matches, hint: hint}}, frame)
  end
end
