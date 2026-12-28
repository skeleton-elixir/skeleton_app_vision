defmodule App.Mcp.Tools.ListFindings do
  @moduledoc """
  The findings already reported (by you or other agents) on an application, with their CURRENT status:
  `open`, `resolved` (the application was deployed with the fix) or `dismissed`. Call it before analysing
  again, to compare with what is already known and not repeat what was resolved. `current_version` is the
  version the inventory shows now; `reported_version`, the one that was analysed.

  Open ones carry `how_to_fix`: commands for a person to run. `origin: "osv"` is an official osv.dev advisory
  matched automatically, with no reachability analysis.

  Findings with `origin: "propagated"` were not analysed in this application: skeleton-app-vision copied them
  from `propagated_from` because the package appears here (`confidence: "exact"` for the same version,
  `"probable"` below `fixed_in`). Confirm it in this application's code and resend with `submit_findings`.
  """
  use Anubis.Server.Component, type: :tool

  alias App.Findings
  alias App.Mcp.Tool

  schema do
    field :application, :string, required: true, description: "Application name"
    field :environment, :string, description: "Environment, if the name exists in more than one"

    field :status, :enum,
      values: ["open", "resolved", "dismissed"],
      description: "Omit for all"
  end

  @impl true
  def execute(params, frame) do
    with {:ok, project} <- Tool.fetch_project(params.application, Map.get(params, :environment)) do
      findings = Findings.list(project, Map.get(params, :status))

      {:ok,
       %{
         application: project.name,
         inventory_last_seen_at: project.last_seen_at,
         total: length(findings),
         findings: Enum.map(findings, &Findings.summary/1)
       }}
    end
    |> Tool.reply(frame)
  end
end
