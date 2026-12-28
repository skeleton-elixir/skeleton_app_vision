defmodule App.Mcp.Tools.ListApplications do
  @moduledoc """
  Lists every monitored application (stack, environment, when it was deployed, when the last
  heartbeat came) and how many components each has. Starting point of any analysis.
  """
  use Anubis.Server.Component, type: :tool

  alias App.Inventory
  alias App.Mcp.Tool

  schema do
    %{}
  end

  @impl true
  def execute(_params, frame) do
    apps =
      Enum.map(Inventory.list_projects_overview(), fn %{project: p, components: n} ->
        %{
          name: p.name,
          stack: p.stack,
          environment: p.environment,
          repository: p.source && p.source.repository_url,
          last_seen_at: p.last_seen_at,
          started_at: p.current_snapshot && p.current_snapshot.started_at,
          components: n,
          has_inventory: p.current_snapshot_id != nil
        }
      end)

    Tool.reply({:ok, %{applications: apps}}, frame)
  end
end
