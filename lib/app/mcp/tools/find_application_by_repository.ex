defmodule App.Mcp.Tools.FindApplicationByRepository do
  @moduledoc """
  Descobre qual aplicação do skeleton-app-vision corresponde a um repositório. Útil quando você está DENTRO da pasta
  de uma aplicação (por exemplo, o Claude Code rodando no projeto): pegue o endereço com
  `git remote get-url origin` e passe aqui. Aceita https, ssh, com ou sem `.git`. Devolve o nome da
  aplicação e os ambientes, que você usa nas demais ferramentas (`list_findings`, `get_application`...).
  """
  use Anubis.Server.Component, type: :tool

  alias App.Inventory
  alias App.Mcp.Tool

  schema do
    field :repository, :string,
      required: true,
      description: "Endereço do repositório (saída de `git remote get-url origin`)"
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
          "Nenhuma aplicação cadastrada com esse repositório. Peça para registrar o link na tela Tokens, ou use list_applications."

    Tool.reply({:ok, %{repository: params.repository, matches: matches, hint: hint}}, frame)
  end
end
