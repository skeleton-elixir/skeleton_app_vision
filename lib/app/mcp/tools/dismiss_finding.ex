defmodule App.Mcp.Tools.DismissFinding do
  @moduledoc """
  Dismisses a finding that is NOT a real problem (false positive, unreachable function, accepted risk).
  The reason is required and is recorded under your name. Do not use it for something that was fixed: the
  `resolved` status comes on its own when the application is deployed with the new version.
  """
  use Anubis.Server.Component, type: :tool

  alias App.Findings
  alias App.Mcp.Tool

  schema do
    field :application, :string, required: true, description: "Application name"
    field :environment, :string, description: "Environment, if the name exists in more than one"
    field :finding_id, :string, required: true, description: "Finding id (see list_findings)"

    field :reason, :string,
      required: true,
      min_length: 5,
      max_length: 1000,
      description: "Why it is being dismissed"
  end

  @impl true
  def execute(params, frame) do
    with :ok <- Tool.require_write(frame),
         {:ok, project} <- Tool.fetch_project(params.application, Map.get(params, :environment)),
         %{} = finding <- Findings.get(project, params.finding_id),
         {:ok, finding} <- Findings.dismiss(finding, Tool.agent_name(frame), params.reason) do
      {:ok, Findings.summary(finding)}
    else
      nil -> {:error, "Finding not found in this application."}
      {:error, %Ecto.Changeset{}} -> {:error, "Could not dismiss the finding."}
      {:error, _} = error -> error
    end
    |> Tool.reply(frame)
  end
end
