defmodule App.Mcp.Tool do
  @moduledoc """
  Helpers shared by the MCP tools: they standardize the response (success becomes JSON,
  a business error becomes a tool result with `isError`) and resolve the application by name.
  """
  alias Anubis.Server.Response
  alias App.Inventory

  def reply({:ok, data}, frame), do: {:reply, Response.json(Response.tool(), data), frame}

  def reply({:error, message}, frame) when is_binary(message),
    do: {:reply, Response.error(Response.tool(), message), frame}

  @doc """
  Resolves the application by name. If it exists in more than one environment, requires
  `environment` (never picks one itself: answering about the wrong environment is worse than asking).
  """
  def fetch_project(name, environment \\ nil) do
    case Inventory.find_projects(name, environment) do
      [project] ->
        {:ok, project}

      [] ->
        {:error,
         "Application \"#{name}\" not found. Use list_applications to see the available ones."}

      many ->
        envs = many |> Enum.map(& &1.environment) |> Enum.join(", ")

        {:error,
         "\"#{name}\" exists in more than one environment (#{envs}). Pass the environment parameter."}
    end
  end

  @doc "Name of the authenticated agent (injected by the Bearer plug into `frame.assigns`)."
  def agent_name(frame) do
    case frame.assigns[:agent_token] do
      %{name: name} -> name
      _ -> "agent"
    end
  end

  @doc """
  Checks whether the access may write (add, update or dismiss findings). A read-only access gets a clear
  business error, so the AI knows the problem is the token's permission.
  """
  def require_write(frame) do
    case frame.assigns[:agent_token] do
      %{scope: "read"} ->
        {:error,
         "This access is read only: it queries the inventory but cannot record or dismiss findings. " <>
           "Ask whoever administers skeleton-app-vision for an access with write permission."}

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
