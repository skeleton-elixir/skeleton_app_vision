[English](README.md) | [Português (Brasil)](README.pt-BR.md)

# skeleton_app_vision

Envia o inventário da sua aplicação (dependências Hex, Elixir, Erlang/OTP e pacotes Linux) para um servidor
[skeleton-app-vision](https://github.com/skeleton-elixir/skeleton_app_vision), que aponta o que está vulnerável. O servidor é seu.

## 1. Suba o servidor

Com Docker:

```
git clone https://github.com/skeleton-elixir/skeleton_app_vision.git
cd skeleton_app_vision
docker compose up
```

Ou local, com Elixir 1.17+ (SQLite, sem instalar banco):

```
git clone https://github.com/skeleton-elixir/skeleton_app_vision.git
cd skeleton_app_vision
mix setup
PORT=4500 mix phx.server
```

Abra http://localhost:4500 → **Tokens** → nome → **Criar e gerar token**. Com Docker o login é `admin` / `admin`; local não tem login.

## 2. Adicione a lib no seu app

```elixir
# mix.exs
{:skeleton_app_vision, "~> 0.1"}

# config/config.exs
config :skeleton_app_vision, otp_app: :nome_do_seu_app
```

```
SKELETON_APP_VISION_URL=http://localhost:4500   # ou o seu servidor
SKELETON_APP_VISION_TOKEN=avt_...
```

Inicie o app com essas duas variáveis (`mix deps.get && mix phx.server`) e ele aparece no mapa.

Só vão nomes e versões. Se o servidor cair, a sua aplicação continua funcionando.

Como subir o servidor e todas as opções: [repositório](https://github.com/skeleton-elixir/skeleton_app_vision), [guia da lib](https://github.com/skeleton-elixir/skeleton_app_vision/blob/master/docs/elixir.pt-BR.md).
