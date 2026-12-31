[English](README.md) | [Português (Brasil)](README.pt-BR.md)

# skeleton-app-vision

See what every application is running, what is vulnerable, and let your AI fix it.

Works with Elixir, React, React Native, Python and Ruby. Self-hosted (`Dockerfile` included).

## Quick start

**1. Start the panel**

```
git clone https://github.com/skeleton-elixir/skeleton_app_vision.git
cd skeleton_app_vision
docker compose up
```

**2. Create a token.** Open http://localhost:4500 (`admin` / `admin`) → **Tokens** → name → **Create and generate token** → copy it.

**3. Add the lib to your app** (`mix.exs` and `config/config.exs`):

```elixir
{:skeleton_app_vision, "~> 0.1"}
```

```elixir
config :skeleton_app_vision, otp_app: :your_app_name
```

**4. Start your app**

```
export SKELETON_APP_VISION_URL=http://localhost:4500
export SKELETON_APP_VISION_TOKEN=avt_your_token
mix deps.get && mix phx.server
```

In a few seconds it shows up on the map. React or React Native? Use [this instead](#install) of steps 3 and 4.

**5. Let the AI fix it**

```
claude mcp add --transport http app-vision http://localhost:4500/mcp
```

Open Claude Code in your project, run `/mcp` → **app-vision** → **Authenticate**, and ask:

```
Look at the app-vision findings for this project and fix all of them.
```

> The defaults are for your machine only: the panel listens on localhost. On a server, set your own `PANEL_PASSWORD` and `SECRET_KEY_BASE`, use HTTPS, and change [docker-compose.yml](docker-compose.yml) as you like. The image is in the [Dockerfile](Dockerfile).

![Map of applications and their vulnerabilities](docs/images/map.en.png)

```
your application ──(lib)──▶ skeleton-app-vision ◀──(MCP)── your AI ──▶ your code
   sends the inventory        finds what is vulnerable       reads the findings, fixes the project
```

## Your AI fixes what was found

Connect an AI (Claude Code, Cursor...) to **skeleton-app-vision** and open it **inside your project**. It now has
both sides: the list of problems and the code. Ask:

```
Look at the app-vision findings for this project and fix all of them. Update the dependencies, run the tests
and record what you did.
```

It can go through every finding: check whether your code reaches the flaw, update the package, run the tests
and record the analysis. What has no published fix yet, or lives in the server image, it reports to you.

A finding turns **resolved** on its own, when you deploy the fixed version. The AI changes the project only when
you ask, and never runs anything on your servers.

## What you see

**Each application:** system, runtime, packages, the AI's report and every vulnerability.

![Application with the agent report and vulnerabilities](docs/images/application.en.png)

**Each finding:** the fixed version and the commands to get there. Exports to PDF.

![Findings with the commands to fix them](docs/images/findings.en.png)

## Install

**1. Create a token.** In the panel: **Tokens** → name and stack → **Create and generate token**. Copy it
(`avt_…`), it is shown once. One token serves all environments.

**2. Add the lib** to your application.

Elixir ([details](docs/elixir.md)):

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

React / React Native ([details](docs/javascript.md)), in CI, with the same two variables:

```
pnpm add -D skeleton-app-vision-report
pnpm exec skeleton-app-vision-report --env production
```

It runs at build time, never inside the app. With npm or yarn: `npm install -D` or `yarn add -D`.

Python and Ruby: see [libs/python](libs/python/README.md) and [libs/ruby](libs/ruby/README.md).

**3. Deploy.** The application shows up on the map. If skeleton-app-vision is down, your application and your
build keep working.

## Connect the AI

In the browser, with no token to copy:

```
claude mcp add --transport http app-vision https://YOUR-ADDRESS/mcp
# inside Claude Code: /mcp → app-vision → Authenticate
```

Or with a token: **Tokens → AI access** creates an `avm_…` access, **read and write** or **read only**, and
shows the configuration for Claude Code, Cursor and Claude Desktop.

To fill the panel report for a project, run `/mcp__app-vision__fill_report` in Claude Code.

Every AI access sees every application. Per-project access is planned for V2.
More: [docs/ai-and-alerts.md](docs/ai-and-alerts.md).

## Vulnerability matching (no AI needed)

On every new inventory, and every 12 hours, versions are matched against [OSV.dev](https://osv.dev).

- **Covers:** Hex and npm packages, Erlang/OTP, and Debian, Ubuntu and Alpine packages (only when a fix is published).
- **Does not cover:** the kernel, other distributions, and software installed outside the package manager.
- **Sent to OSV:** ecosystem, name and version, private package names included. Use `ignore` to hold them back.

```elixir
# config/runtime.exs of the server
config :app, :advisories, enabled: true, include_unfixed: false, ignore: ["my_internal_package"]
```

## Pages

| Page | For |
|---|---|
| **Map** (`/`) | applications and their open findings |
| **Findings** (`/findings`) | every finding, PDF export |
| **History** (`/history`) | what changed between deploys and the vulnerabilities of each version (last 10 by default; old ones can be deleted) |
| **Tokens** (`/tokens`) | applications, AI accesses, muting alerts |
| **Settings** (`/settings`) | alerts to Slack, Discord or n8n |
| `/up` | health check, no login |

The panel is in English. Set `APP_LOCALE=pt_BR` for Brazilian Portuguese.

## Docs

- [Elixir lib](docs/elixir.md)
- [JavaScript lib](docs/javascript.md)
- [Reference](docs/reference.md): API for other stacks, environment variables, common problems
- [AI and alerts](docs/ai-and-alerts.md)

## Development

```
mix setup && mix phx.server               # http://localhost:4000, SQLite
mix run priv/repo/demo_seed.exs           # demo applications
mix precommit                             # compile, format, test
cd libs/elixir && mix test                # Elixir lib
cd libs/js && node --test                 # JavaScript lib
cd libs/python && PYTHONPATH=. python3 -m unittest discover -s tests   # Python lib
cd libs/ruby && ruby -Ilib test/lib_test.rb                            # Ruby lib
```

Every `v*` tag publishes the image to `ghcr.io/skeleton-elixir/skeleton_app_vision`.

## License

[MIT](LICENSE)
