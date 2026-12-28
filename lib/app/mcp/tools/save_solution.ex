defmodule App.Mcp.Tools.SaveSolution do
  @moduledoc """
  Records HOW TO FIX a finding: what you found out (steps, commands, code changes, upgrade caveats,
  source link). It is recorded under your name, shows up on screen and in `list_findings`, and applies to
  the same package and vulnerability in the other applications. Sending again replaces the text.
  Do not record passwords, tokens or configuration values. Requires an access with write permission.
  """
  use Anubis.Server.Component, type: :tool

  alias App.Findings
  alias App.Mcp.Tool

  schema do
    field :application, :string, required: true, description: "Application name"
    field :environment, :string, description: "Environment, if the name exists in more than one"
    field :finding_id, :string, required: true, description: "Finding id (see list_findings)"

    field :solution, :string,
      required: true,
      min_length: 10,
      max_length: 4000,
      description: "How to fix it, in the user's language"
  end

  @impl true
  def execute(params, frame) do
    with :ok <- Tool.require_write(frame),
         {:ok, project} <- Tool.fetch_project(params.application, Map.get(params, :environment)),
         %{} = finding <- Findings.get(project, params.finding_id),
         {:ok, finding, total} <-
           Findings.save_solution(finding, Tool.agent_name(frame), params.solution) do
      {:ok, Map.put(Findings.summary(finding), :applied_to_findings, total)}
    else
      nil -> {:error, "Finding not found in this application."}
      {:error, _} = error -> error
    end
    |> Tool.reply(frame)
  end
end
