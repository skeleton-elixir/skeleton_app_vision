defmodule Mix.Tasks.Vision.Agent.Create do
  @shortdoc "Cria um token para um agente externo acessar o MCP"
  @moduledoc """
  Cria o token Bearer de um agente (Claude, GPT, interno...) e imprime o token.

      mix vision.agent.create "Claude"
  """
  use Mix.Task

  @requirements ["app.start"]

  @impl true
  def run([name | _]) do
    case App.Agents.create_token(%{name: name}) do
      {:ok, agent, token} ->
        Mix.shell().info("""
        Agente criado: #{agent.name}

        Token (guarde agora, não será mostrado de novo):

            #{token}

        Endpoint MCP (Streamable HTTP): http://localhost:4000/mcp
        Cabeçalho: Authorization: Bearer #{token}
        """)

      {:error, changeset} ->
        Mix.raise("Não foi possível criar: #{inspect(changeset.errors)}")
    end
  end

  def run(_), do: Mix.raise(~s(Use: mix vision.agent.create "Nome do agente"))
end
