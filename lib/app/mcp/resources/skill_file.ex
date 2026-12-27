defmodule App.Mcp.Resources.SkillFile do
  @moduledoc "Arquivo na raiz de uma skill (`skill://<skill>/SKILL.md`), lido por `resources/read`."
  use Anubis.Server.Component,
    type: :resource,
    uri_template: "skill://{skill}/{file}",
    mime_type: "text/markdown"

  alias Anubis.MCP.Error
  alias Anubis.Server.Response

  @impl true
  def read(%{"params" => %{"skill" => skill, "file" => file}}, frame) do
    case App.Skills.read(skill, file) do
      {:ok, text} -> {:reply, Response.text(Response.resource(), text), frame}
      :error -> {:error, Error.resource(:not_found, %{uri: "skill://#{skill}/#{file}"}), frame}
    end
  end
end
