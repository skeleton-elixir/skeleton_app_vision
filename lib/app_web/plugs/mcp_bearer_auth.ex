defmodule AppWeb.Plugs.McpBearerAuth do
  @moduledoc """
  Authenticates the external MCP agent by `Authorization: Bearer <token>`. The agent
  ends up in `conn.assigns.agent_token`, which Anubis merges into `frame.assigns`.
  """
  import Plug.Conn

  alias App.Agents

  def init(opts), do: opts

  def call(conn, _opts) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         %{} = agent_token <- Agents.authenticate(token) do
      assign(conn, :agent_token, agent_token)
    else
      _ ->
        conn
        |> put_resp_header(
          "www-authenticate",
          ~s(Bearer realm="skeleton-app-vision", resource_metadata="#{App.OAuth.resource_metadata_url()}", scope="read")
        )
        |> put_resp_content_type("application/json")
        |> send_resp(401, Jason.encode!(%{error: "unauthorized"}))
        |> halt()
    end
  end
end
