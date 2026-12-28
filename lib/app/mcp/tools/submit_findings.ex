defmodule App.Mcp.Tools.SubmitFindings do
  @moduledoc """
  Records the findings (vulnerabilities, risks, bad versions) you identified in an application.

  BEFORE analysing again, call `list_findings` to see what was already reported and what was
  resolved. Sending the same finding again (same advisory_id + package) updates it, it does not duplicate.
  The response gives the result of each finding (`created`, `updated`, `reopened`, `ignored_dismissed`), the
  current status, and `resolved_since_last_report`: what was resolved since your last submission on this
  application. What decides something was resolved is the inventory (the application was deployed with
  another version), not you.
  """
  use Anubis.Server.Component, type: :tool

  alias App.Findings
  alias App.Mcp.Tool

  schema do
    field :application, :string, required: true, description: "Application name"
    field :environment, :string, description: "Environment, if the name exists in more than one"

    embeds_many :findings, required: true do
      field :package, :string, required: true, description: "Name of the affected package"

      field :installed_version, :string,
        required: true,
        description: "Package version you analysed"

      field :severity, :enum,
        values: ["critical", "high", "medium", "low", "info"],
        required: true

      field :title, :string, required: true, max_length: 200

      field :advisory_id, :string,
        max_length: 100,
        description: "Main identifier; prefer the CVE"

      field :aliases, {:list, :string},
        description:
          "ALL the other ids of the same vulnerability (GHSA-..., OSV-...). Prevents duplicate findings"

      field :ecosystem, :string, max_length: 30, description: "hex, npm, debian, alpine..."
      field :fixed_in, :string, max_length: 100, description: "First fixed version"

      field :affected_from, :string,
        max_length: 100,
        description:
          "First affected version, if known. Without it, only the exact same version is propagated as certain to other applications"

      field :detail, :string, max_length: 4000

      field :recommendation, :string,
        max_length: 2000,
        description: "What to do, in an actionable way"

      field :reachability, :enum, values: ["reachable", "unreachable", "unknown"]
      field :evidence, :string, max_length: 1000, description: "Why it is (or is not) reachable"
    end
  end

  @impl true
  def execute(params, frame) do
    with :ok <- Tool.require_write(frame),
         {:ok, project} <- Tool.fetch_project(params.application, Map.get(params, :environment)) do
      Findings.submit(project, Tool.agent_name(frame), params.findings)
    end
    |> Tool.reply(frame)
  end
end
