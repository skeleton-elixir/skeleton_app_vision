[English](ai-and-alerts.md) | [Português (Brasil)](ai-and-alerts.pt-BR.md)

# AI (MCP), findings, alerts and limits

How to connect an AI and what skeleton-app-vision does with findings and alerts.

On the **Tokens → AI access (MCP)** screen, create an access (a separate token, `avm_…`, distinct from the
application token). The screen itself shows configuration examples for Claude Code, Cursor, Claude Desktop and
generic clients. The endpoint is `https://YOUR-ADDRESS/mcp` (Streamable HTTP, `Authorization: Bearer avm_…`).

The AI gets tools to query the inventory (`list_applications`, `list_components`, `find_package`,
`get_dependency_path`, `find_application_by_repository`…), to record and compare findings (`list_findings`,
`submit_findings`, `dismiss_finding`) and the `skeleton-app-vision-security-review` skill, which teaches the
security review flow.

**A finding applies to every application with the same package.** When an AI records a finding,
skeleton-app-vision copies it on its own to the other applications and environments that use the package
(`origin: "propagated"`): `exact` if the version is the same, `probable` if it is below the fixed one (use
`affected_from` to limit the range). It also applies to applications that report later. Reachability does not
propagate: the AI confirms app by app, and the finding becomes `confirmed`. Dismissing and resolving stay per
application.

**Claude Code inside the project.** If the application is developed with Claude Code, it can work straight in the
repository: it runs `git remote get-url origin`, calls `find_application_by_repository` and finds out which
skeleton-app-vision application that folder is (with the address written in any form: https, ssh, with or without
`.git`). Then it reads the open findings, checks reachability **in the code itself**, applies the update and runs
the tests. The finding only becomes "resolved" when the application boots again with the new version.

## Findings screen, alerts and limits

- **Findings** (`/findings`): every finding of every application, in tabs (open, resolved, dismissed) and with a
  filter by application. Shows what was propagated from another application and how each resolved one was
  resolved. You can **reopen** there a finding the AI **dismissed**.
- **AI access permission:** when creating the access in **Tokens**, choose *Read and write* or *Read only*. Read
  only queries everything but neither records nor dismisses findings. The AI never deletes a finding: dismissing
  only changes the status and stores the reason.
- **Active alert (optional), on the header gear → Settings:** paste the incoming webhook URL of Slack, Discord
  or n8n, choose what to be told about and use **Send test message**. skeleton-app-vision alerts when a
  **critical or high** finding appears (propagated ones included) and when an **Elixir** application goes more
  than N hours (default 6) without reporting; each stop produces a single alert. The URL holds the channel's
  secret, so once saved it is shown masked. You can instead set `NOTIFY_WEBHOOK_URL` and `STALE_AFTER_HOURS` in
  the stack (what is saved on the screen takes precedence). A failing webhook never affects anything else.
- **Muting an environment:** in **Tokens**, each environment has a bell. Turned off, it raises no alert for new
  findings or for "stopped reporting". The `dev`, `development`, `test` and `local` environments start muted
  (a closed laptop is not an application outage); `staging` and `production` start with alerts on.
- **Health:** `GET /up` answers without login (`{"status":"ok"}`, or 503 if the database does not respond). Use it
  in the uptime monitor.
- **Limits:** `/api/ingest` accepts 60 requests per minute per token (300 per IP) and `/mcp` accepts 300 per
  minute per token (600 per IP); above that it answers `429` with `retry-after`. The libs treat it as a
  connection failure: log and retry, without affecting the application.
- **History:** skeleton-app-vision keeps the 20 most recent inventories of each environment (the current one is
  never deleted).
