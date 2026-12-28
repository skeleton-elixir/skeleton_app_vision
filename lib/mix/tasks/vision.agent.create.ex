defmodule Mix.Tasks.Vision.Agent.Create do
  @shortdoc "Creates a token for an external agent to access MCP"
  @moduledoc """
  Creates an agent's Bearer token (Claude, GPT, in-house...) and prints it.

      mix vision.agent.create "Claude"
  """
  use Mix.Task

  @requirements ["app.start"]

  @impl true
  def run([name | _]) do
    case App.Agents.create_token(%{name: name}) do
      {:ok, agent, token} ->
        Mix.shell().info("""
        Agent created: #{agent.name}

        Token (save it now, it will not be shown again):

            #{token}

        MCP endpoint (Streamable HTTP): http://localhost:4000/mcp
        Header: Authorization: Bearer #{token}
        """)

      {:error, changeset} ->
        Mix.raise("Could not create: #{inspect(changeset.errors)}")
    end
  end

  def run(_), do: Mix.raise(~s(Usage: mix vision.agent.create "Agent name"))
end
