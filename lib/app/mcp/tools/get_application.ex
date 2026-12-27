defmodule App.Mcp.Tools.GetApplication do
  @moduledoc """
  Detalhes de uma aplicação: sistema operacional, runtimes (Elixir/OTP, Node, Hermes...),
  versão da lib de coleta, quando subiu e o último sinal de vida.
  """
  use Anubis.Server.Component, type: :tool

  alias App.Mcp.Tool

  schema do
    field :application, :string,
      required: true,
      description: "Nome da aplicação (veja list_applications)"

    field :environment, :string, description: "Ambiente, se o nome existir em mais de um"
  end

  @impl true
  def execute(params, frame) do
    case Tool.fetch_project(params.application, Map.get(params, :environment)) do
      {:ok, project} ->
        Tool.reply(
          {:ok,
           %{
             name: project.name,
             stack: project.stack,
             environment: project.environment,
             repository: project.source && project.source.repository_url,
             last_seen_at: project.last_seen_at,
             inventory: Tool.snapshot_summary(project.current_snapshot)
           }},
          frame
        )

      {:error, _} = error ->
        Tool.reply(error, frame)
    end
  end
end
