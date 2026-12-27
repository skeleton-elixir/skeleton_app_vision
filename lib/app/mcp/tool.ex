defmodule App.Mcp.Tool do
  @moduledoc """
  Helpers compartilhados pelas tools do MCP: padronizam a resposta (sucesso vira
  JSON, erro de negócio vira tool com `isError`) e resolvem a aplicação pelo nome.
  """
  alias Anubis.Server.Response
  alias App.Inventory

  def reply({:ok, data}, frame), do: {:reply, Response.json(Response.tool(), data), frame}

  def reply({:error, message}, frame) when is_binary(message),
    do: {:reply, Response.error(Response.tool(), message), frame}

  @doc """
  Resolve a aplicação pelo nome. Se existir em mais de um ambiente, exige o
  `environment` (nunca escolhe sozinho: responder sobre o ambiente errado seria pior que perguntar).
  """
  def fetch_project(name, environment \\ nil) do
    case Inventory.find_projects(name, environment) do
      [project] ->
        {:ok, project}

      [] ->
        {:error,
         "Aplicação \"#{name}\" não encontrada. Use list_applications para ver as disponíveis."}

      many ->
        envs = many |> Enum.map(& &1.environment) |> Enum.join(", ")

        {:error,
         "\"#{name}\" existe em mais de um ambiente (#{envs}). Informe o parâmetro environment."}
    end
  end

  @doc "Nome do agente autenticado (injetado pelo plug de Bearer em `frame.assigns`)."
  def agent_name(frame) do
    case frame.assigns[:agent_token] do
      %{name: name} -> name
      _ -> "agente"
    end
  end

  @doc """
  Confere se o acesso pode gravar (incluir, atualizar ou descartar achados). Acesso somente leitura recebe
  um erro de negócio claro, para a IA saber que o problema é a permissão do token.
  """
  def require_write(frame) do
    case frame.assigns[:agent_token] do
      %{scope: "read"} ->
        {:error,
         "Este acesso é somente leitura: ele consulta o inventário, mas não grava nem descarta achados. " <>
           "Peça a quem administra o skeleton-app-vision um acesso com permissão de gravação."}

      _ ->
        :ok
    end
  end

  def snapshot_summary(nil), do: nil

  def snapshot_summary(snapshot) do
    %{
      started_at: snapshot.started_at,
      received_at: snapshot.received_at,
      fingerprint: snapshot.fingerprint,
      git_sha: snapshot.git_sha,
      lib: %{name: snapshot.lib_name, version: snapshot.lib_version},
      os: snapshot.os,
      runtime: snapshot.runtime
    }
  end
end
