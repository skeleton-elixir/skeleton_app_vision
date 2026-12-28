[English](elixir.md) | [Português (Brasil)](elixir.pt-BR.md)

# Elixir lib (`skeleton_app_vision`)

The full walkthrough, what the lib sends and what happens if skeleton-app-vision goes down. The 3-step summary
is in the [README](../README.md).

**1. Add the dependency** to your app's `mix.exs`. The repository is public:

```elixir
defp deps do
  [
    {:skeleton_app_vision, github: "skeleton-elixir/skeleton_app_vision", sparse: "libs/elixir"}
  ]
end
```

```
mix deps.get
```

**2. Say which app is yours** in `config/config.exs` (the `app:` name in your `mix.exs`):

```elixir
config :skeleton_app_vision, otp_app: :your_app_name
```

Your server's address goes in `SKELETON_APP_VISION_URL`, along with the token:

```
SKELETON_APP_VISION_URL=https://vision.your-domain.com
SKELETON_APP_VISION_TOKEN=avt_...
```

**3. Run the app** with it:

```
SKELETON_APP_VISION_URL=http://localhost:4000 SKELETON_APP_VISION_TOKEN=avt_... mix phx.server
```

About 5 seconds after boot, the log shows:

```
[skeleton_app_vision] inventory sent (new, 87 components)
```

**4. Check.** At `https://YOUR-ADDRESS/tokens`, a label with the environment (`dev`, when running with `mix`)
and "just now" appears under the application's name.

**In production (Docker…):** put `SKELETON_APP_VISION_TOKEN` in the service's variables. The environment
becomes `production` on its own, because a release has no `mix`.

**What the lib does, and what it does not:**
- Sends the inventory **when the app boots** and then a heartbeat every 15 minutes. Versions do not change
  while the process runs, so there is no continuous sending.
- On Linux, it also sends the installed packages (read from `/var/lib/dpkg/status` or `/lib/apk/db/installed`,
  without running commands) and the distribution (`ID` and `VERSION_ID`), so the server can match them against
  the official advisories.
- Sends **only names and versions**: Hex dependencies (with the path that brought each one in), Elixir, OTP,
  operating system and OpenSSL. Never source code, environment variables or configuration values.
- **Never takes the app down.** If the server is down, it logs a warning and tries again.
- Without `SKELETON_APP_VISION_TOKEN`, it **stays inactive** and only logs why. It is safe to leave the
  dependency installed in development.

## If skeleton-app-vision is down

**Your application is not affected.** The only sign is **one `Logger.error` line** (which Sentry and AppSignal
capture), and nothing else:

- Everything runs in the lib's own process. The application never waits for it, and boot is not delayed.
- Errors, `exit` and `throw` inside the lib are caught. If the lib's process dies, the supervisor does **not**
  restart it (in a release, too many restarts could take the VM down); the lib just goes quiet.
- Server down, nonexistent DNS, a connection that never answers or an HTML proxy response: each becomes a
  failure with a retry (30 s, 1 min, 2 min… up to 15 min), with a short timeout.
- To avoid flooding the error tracker, the error is logged on the **1st failure and then every 10th**; the
  others stay at `debug` level. When the server comes back, an `info` line says so.

This is covered by tests of real failures (closed port, a server that accepts and never answers, invalid
response, errors inside the request) and was measured on a real application: it carried on with no noticeable
delay while the server was down.
