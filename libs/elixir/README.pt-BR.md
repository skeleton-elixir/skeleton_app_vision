[English](README.md) | [Português (Brasil)](README.pt-BR.md)

# skeleton_app_vision

Envia o inventário da sua aplicação (dependências Hex, Elixir, Erlang/OTP e pacotes Linux) para um servidor
[skeleton-app-vision](https://github.com/skeleton-elixir/skeleton_app_vision), que aponta o que está vulnerável. O servidor é seu.

## Instalação

```elixir
# mix.exs
{:skeleton_app_vision, "~> 0.1"}

# config/config.exs
config :skeleton_app_vision, otp_app: :nome_do_seu_app
```

```
SKELETON_APP_VISION_URL=https://vision.seu-dominio.com
SKELETON_APP_VISION_TOKEN=avt_...
```

Só vão nomes e versões. Se o servidor cair, a sua aplicação continua funcionando.

Como subir o servidor e todas as opções: [repositório](https://github.com/skeleton-elixir/skeleton_app_vision), [guia da lib](https://github.com/skeleton-elixir/skeleton_app_vision/blob/master/docs/elixir.pt-BR.md).
