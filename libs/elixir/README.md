[English](README.md) | [Português (Brasil)](README.pt-BR.md)

# skeleton_app_vision

Sends your application's inventory (Hex dependencies, Elixir, Erlang/OTP and Linux packages) to a
[skeleton-app-vision](https://github.com/skeleton-elixir/skeleton_app_vision) server, which finds what is vulnerable. You run the server yourself.

## 1. Run the server

With Docker:

```
git clone https://github.com/skeleton-elixir/skeleton_app_vision.git
cd skeleton_app_vision
docker compose up
```

Or locally, with Elixir 1.17+ (SQLite, no database to install):

```
git clone https://github.com/skeleton-elixir/skeleton_app_vision.git
cd skeleton_app_vision
mix setup
PORT=4500 mix phx.server
```

Open http://localhost:4500 → **Tokens** → name → **Create and generate token**. With Docker the login is `admin` / `admin`; locally there is no login.

## 2. Add the lib to your app

```elixir
# mix.exs
{:skeleton_app_vision, "~> 0.1"}

# config/config.exs
config :skeleton_app_vision, otp_app: :your_app_name
```

```
SKELETON_APP_VISION_URL=http://localhost:4500   # or your server
SKELETON_APP_VISION_TOKEN=avt_...
```

Start your app with these two variables (`mix deps.get && mix phx.server`) and it shows up on the map.

Only names and versions are sent. If the server is down, your application keeps working.

How to run the server, and every option: [repository](https://github.com/skeleton-elixir/skeleton_app_vision), [lib guide](https://github.com/skeleton-elixir/skeleton_app_vision/blob/master/docs/elixir.md).
