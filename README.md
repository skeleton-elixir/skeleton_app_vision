[English](README.md) | [Português (Brasil)](README.pt-BR.md)

# skeleton-app-vision

Shows which dependencies, versions, operating system and runtime each of your company's applications (Elixir,
React, React Native) is running, and lets an AI research vulnerabilities and record what it finds.
You run your own server (there is a `Dockerfile` at the root).

```
your application ──(lib)──▶ skeleton-app-vision ◀──(MCP)── AI (Claude, GPT…)
   sends the inventory        stores and shows      queries and records findings
```

## Getting started in 3 steps

**1. Register the application.** In the panel, open **Tokens**, type the name, choose the stack and click
**Create and generate token**. Copy the token (`avt_…`): it is shown **only once**. One token serves every
environment (dev, staging, production). You can also give the **repository link** (only the link:
skeleton-app-vision stores no GitHub password or token); it helps the AI find the right code.

**2. Install the lib in the application**, pointing `SKELETON_APP_VISION_URL` at your server.

<details>
<summary><strong>Elixir</strong></summary>

```elixir
# mix.exs
{:skeleton_app_vision, github: "skeleton-elixir/skeleton_app_vision", sparse: "libs/elixir"}
```

```elixir
# config/config.exs  (your app's name)
config :skeleton_app_vision, otp_app: :your_app_name
```

```
SKELETON_APP_VISION_URL=https://vision.your-domain.com
SKELETON_APP_VISION_TOKEN=avt_...   # environment variable (production: in the service's variables)
```

Details, Docker and what the lib does: [docs/elixir.md](docs/elixir.md).
</details>

<details>
<summary><strong>React / React Native</strong> (runs at build time, never inside the app)</summary>

```
pnpm add -D "git+https://github.com/skeleton-elixir/skeleton_app_vision.git#path:/libs/js"
```

In CI, after installing the dependencies, with `SKELETON_APP_VISION_URL` and `SKELETON_APP_VISION_TOKEN` (secret) set in CI:

```
pnpm exec skeleton-app-vision-report --env production
```

With npm or yarn, copy [`libs/js/skeleton-app-vision-report.mjs`](libs/js/skeleton-app-vision-report.mjs) into your repository.
Details, GitHub Actions, Docker and options: [docs/javascript.md](docs/javascript.md).
</details>

**3. Check.** Start the application (Elixir) or run CI (React). Within a few seconds the environment shows up
under the application in **Tokens**, and the application joins the map on the home page.

> **skeleton-app-vision being down never breaks your application.** The lib only writes one error line to the
> log (which Sentry/AppSignal capture) and moves on. In React, the build keeps passing.

## Connecting an AI

In **Tokens → AI access**, create an access (`avm_…`), choose **Read and write** or **Read only** and copy the
configuration example for Claude Code, Cursor or Claude Desktop. The MCP address is
`https://YOUR-ADDRESS/mcp`. The AI queries the inventory and records findings; a finding applies to every
application with the same package. More in [docs/ai-and-alerts.md](docs/ai-and-alerts.md).

## Connecting an AI through the browser (OAuth)

No token to copy: add the address and authorise on the screen that opens in the browser (it asks for the
panel password).

```
claude mcp add --transport http app-vision https://YOUR-ADDRESS/mcp
# then, inside Claude Code: /mcp → app-vision → Authenticate
```

The access can **write** solutions and findings (untick the box for read only), appears in **Tokens** as
`Client name (OAuth)` and is revoked there. The token lasts 1 h and renews itself for up to 30 days without
use. The manual token (`avm_…`) keeps working.

## How to fix

Every open finding shows, on the **Findings** screen and over MCP (`how_to_fix`), the commands that fix it. A
person runs them: app-vision executes nothing on your applications. For an AI that only queries, create the
access as **Read only**. Today every AI access sees every application (per-project control is planned for V2).

## Automatic vulnerability matching (no AI)

On every new inventory, and every 12 hours, the server matches the reported versions against
[OSV.dev](https://osv.dev), the public database that gathers advisories from the Erlang Ecosystem Foundation
(Hex), GitHub (npm), Debian, Ubuntu and Alpine. Each match becomes an "Official advisory (osv.dev)" finding and
triggers the same alerts.

- **Elixir**: Hex dependencies, Erlang/OTP and the Linux packages (dpkg/apk) the application runs on.
- **React / React Native**: npm dependencies.
- **Linux packages** only become findings when a fix is already published (updating the image solves it).
- **Not covered**: the kernel, other distributions (Red Hat, Amazon Linux...) and packages installed outside the
  package manager. When there is a "fix published" finding, a person or the AI confirms whether it is exploitable.
- **Privacy**: only ecosystem, name and version are sent to OSV. Private package names are sent too: use
  `ignore` to hold them back.

```elixir
# config/runtime.exs of the server
config :app, :advisories, enabled: true, include_unfixed: false, ignore: ["my_internal_package"]
```

## Language

The panel and the texts generated by the server are in English by default. For Brazilian Portuguese, set the
`APP_LOCALE=pt_BR` environment variable on the server. The MCP texts and the skill are in English; the AI is
instructed to reply in the user's language. The libs (Elixir and JavaScript) log in English.

## Day to day

| Where | What for |
|---|---|
| **Map** (`/`) | one line per application and environment, with its open findings |
| **Findings** (`/findings`) | every finding; reopen a dismissed one |
| **Tokens** (`/tokens`) | applications, AI accesses, muting alerts per environment |
| **Gear** (`/settings`) | alerts to Slack, Discord or n8n |
| `/up` | health, for the uptime monitor (no login) |

## More

- [docs/elixir.md](docs/elixir.md): the Elixir lib in detail
- [docs/javascript.md](docs/javascript.md): `skeleton-app-vision-report` (React and React Native)
- [docs/reference.md](docs/reference.md): API for other stacks, environment variables, common problems
- [docs/ai-and-alerts.md](docs/ai-and-alerts.md): MCP, findings, alerts, limits

## Development

```
mix setup && mix phx.server     # http://localhost:4000 (SQLite, no database to install)
mix precommit                   # compiles without warnings, formats and runs the tests
cd libs/elixir && mix test      # Elixir lib
cd libs/js && node --test       # JavaScript lib
```

GitHub Actions publishes the image to `ghcr.io/skeleton-elixir/skeleton_app_vision` on every `v*` tag (or manually).
`priv/repo/demo_seed.exs` creates `demo-*` applications so you can see the panel filled.

## License

Released under the [MIT License](LICENSE).
