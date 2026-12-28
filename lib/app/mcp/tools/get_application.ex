defmodule App.Mcp.Tools.GetApplication do
  @moduledoc """
  Details of an application: operating system, runtimes (Elixir/OTP, Node, Hermes...),
  collector lib version, when it was deployed and the last heartbeat.
  """
  use Anubis.Server.Component, type: :tool

  alias App.Mcp.Tool

  schema do
    field :application, :string,
      required: true,
      description: "Application name (see list_applications)"

    field :environment, :string, description: "Environment, if the name exists in more than one"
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
