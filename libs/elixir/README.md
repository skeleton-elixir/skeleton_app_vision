[English](README.md) | [Português (Brasil)](README.pt-BR.md)

# skeleton_app_vision

Sends your application's inventory (Hex dependencies, Elixir, Erlang/OTP and Linux packages) to a
[skeleton-app-vision](https://github.com/skeleton-elixir/skeleton_app_vision) server, which finds what is vulnerable. You run the server yourself.

## Install

```elixir
# mix.exs
{:skeleton_app_vision, "~> 0.1"}

# config/config.exs
config :skeleton_app_vision, otp_app: :your_app_name
```

```
SKELETON_APP_VISION_URL=https://vision.your-domain.com
SKELETON_APP_VISION_TOKEN=avt_...
```

Only names and versions are sent. If the server is down, your application keeps working.

How to run the server, and every option: [repository](https://github.com/skeleton-elixir/skeleton_app_vision), [lib guide](https://github.com/skeleton-elixir/skeleton_app_vision/blob/master/docs/elixir.md).
