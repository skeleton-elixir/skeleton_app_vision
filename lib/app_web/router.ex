defmodule AppWeb.Router do
  use AppWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {AppWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  # The panel shows the inventory of every application: it requires login.
  pipeline :panel do
    plug AppWeb.Plugs.PanelAuth
  end

  # Slows down password guessing.
  pipeline :login_limit do
    plug AppWeb.Plugs.RateLimit, scope: :login, by: :ip
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  # Rota protegida: só libs com token de aplicação enviam dados aqui.
  pipeline :ingest do
    plug :accepts, ["json"]
    plug AppWeb.Plugs.RateLimit, scope: :ingest, by: :ip
    plug AppWeb.Plugs.SourceAuth
    plug AppWeb.Plugs.RateLimit, scope: :ingest, by: :token
  end

  # OAuth do MCP chamado por programa: sem senha do painel (é onde o cliente descobre como se autorizar).
  pipeline :oauth_public do
    plug :accepts, ["json"]
    plug AppWeb.Plugs.RateLimit, scope: :oauth, by: :ip
  end

  scope "/", AppWeb do
    pipe_through :oauth_public

    get "/.well-known/oauth-protected-resource", OAuthController, :protected_resource
    get "/.well-known/oauth-protected-resource/mcp", OAuthController, :protected_resource
    get "/.well-known/oauth-authorization-server", OAuthController, :authorization_server
    post "/oauth/register", OAuthController, :register
    post "/oauth/token", OAuthController, :token
  end

  scope "/", AppWeb do
    pipe_through :browser

    get "/login", SessionController, :new
    delete "/logout", SessionController, :delete
  end

  scope "/", AppWeb do
    pipe_through [:login_limit, :browser]

    post "/login", SessionController, :create
  end

  # The authorization page requires the panel login.
  scope "/oauth", AppWeb do
    pipe_through [:browser, :panel]

    get "/authorize", OAuthController, :authorize
    post "/authorize", OAuthController, :decide
  end

  # Saúde: sem login e sem sessão, para o proxy e o monitor de uptime.
  scope "/", AppWeb do
    get "/up", HealthController, :show
  end

  scope "/", AppWeb do
    pipe_through [:browser, :panel]

    get "/findings/report", ReportController, :findings

    live_session :panel, on_mount: AppWeb.PanelSession do
      live "/", InventoryLive
      live "/findings", FindingsLive
      live "/history", HistoryLive
      live "/tokens", TokensLive
      live "/settings", SettingsLive
    end
  end

  # Endpoint MCP (agentes externos, somente leitura). Sem `:accepts`: o transporte
  # negocia JSON/SSE por conta própria. A autenticação é o Bearer token do agente.
  pipeline :mcp do
    plug AppWeb.Plugs.RateLimit, scope: :mcp, by: :ip
    plug AppWeb.Plugs.McpBearerAuth
    plug AppWeb.Plugs.RateLimit, scope: :mcp, by: :token
  end

  scope "/mcp" do
    pipe_through :mcp

    forward "/", Anubis.Server.Transport.StreamableHTTP.Plug, server: App.Mcp.Server
  end

  scope "/api", AppWeb do
    pipe_through :ingest

    post "/ingest", IngestController, :create
    post "/heartbeat", IngestController, :heartbeat
  end

  # Other scopes may use custom stacks.
  # scope "/api", AppWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:app, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: AppWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
