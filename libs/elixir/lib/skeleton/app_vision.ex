defmodule Skeleton.AppVision do
  @moduledoc """
  Cliente do skeleton-app-vision: ao subir, envia o inventário da aplicação (dependências, runtime,
  sistema operacional) e mantém um heartbeat leve.

  ## Instalação

      {:skeleton_app_vision, github: "skeleton-elixir/skeleton_app_vision", sparse: "libs/elixir", tag: "v0.1.0"}

  ## Configuração

      # config/runtime.exs
      config :skeleton_app_vision,
        otp_app: :minha_app,                       # obrigatório: o app que será inventariado
        token: System.get_env("SKELETON_APP_VISION_TOKEN")  # token avt_... da aplicação

  O `token` também é lido de `SKELETON_APP_VISION_TOKEN`, e o endereço do seu servidor vem de `url:` ou de
  `SKELETON_APP_VISION_URL`. Sem os dois (ou com `enabled: false`) a lib não faz nada, o que é o certo em dev e teste.

  O **ambiente** (`dev`, `staging`, `production`...) é informado pela própria lib, então **um token só
  serve para todos os ambientes** da aplicação. Ela descobre sozinha (`dev` rodando com `mix`,
  `production` num release) e dá para forçar com `config :skeleton_app_vision, environment: "staging"` ou com a
  variável `SKELETON_APP_VISION_ENV`.

  A lib nunca derruba a aplicação: falhas de rede viram log e nova tentativa.
  Nada além de nomes e versões é enviado: nunca código-fonte, variáveis de ambiente ou config.
  """

  @doc "O inventário que seria enviado agora (útil para depurar)."
  def inventory(otp_app \\ nil) do
    config = Skeleton.AppVision.Config.load()
    Skeleton.AppVision.Collector.collect(otp_app || config.otp_app, config.environment)
  end

  @doc "Reenvia o inventário imediatamente (síncrono). Devolve `:ok` ou `{:error, motivo}`."
  def report_now, do: Skeleton.AppVision.Reporter.report_now()
end
