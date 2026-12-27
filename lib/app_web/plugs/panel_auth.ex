defmodule AppWeb.Plugs.PanelAuth do
  @moduledoc """
  Basic Auth do painel (a parte que mostra o inventário). Só vale quando
  `config :app, :panel_auth, username: ..., password: ...` está definido: em produção
  é obrigatório (`PANEL_USER` e `PANEL_PASSWORD`), em dev e teste fica desligado.

  As rotas `/api` e `/mcp` NÃO passam por aqui: têm token próprio.
  """
  def init(opts), do: opts

  def call(conn, _opts) do
    case Application.get_env(:app, :panel_auth) do
      nil -> conn
      credentials -> Plug.BasicAuth.basic_auth(conn, credentials)
    end
  end
end
