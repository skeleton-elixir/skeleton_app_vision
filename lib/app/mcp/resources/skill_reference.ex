defmodule App.Mcp.Resources.SkillReference do
  @moduledoc "Arquivo de apoio de uma skill (`skill://<skill>/references/<arquivo>`), lido por `resources/read`."
  use Anubis.Server.Component,
    type: :resource,
    uri_template: "skill://{skill}/references/{file}",
    mime_type: "text/markdown"

  alias Anubis.MCP.Error
  alias Anubis.Server.Response

  @impl true
  def read(%{"params" => %{"skill" => skill, "file" => file}}, frame) do
    case App.Skills.read(skill, "references/" <> file) do
      {:ok, text} ->
        {:reply, Response.text(Response.resource(), text), frame}

      :error ->
        {:error, Error.resource(:not_found, %{uri: "skill://#{skill}/references/#{file}"}), frame}
    end
  end
end
