[English](reference.md) | [Português (Brasil)](reference.pt-BR.md)

# Reference: API, variables and common problems

For integrating a stack that has no lib, or for diagnosing something.

## Any other stack: the API

The Elixir lib and `skeleton-app-vision-report` use the same API, so anything that sends this JSON works:

```
curl --silent --show-error --max-time 10 -X POST https://YOUR-ADDRESS/api/ingest \
  -H "Authorization: Bearer $SKELETON_APP_VISION_TOKEN" \
  -H "Content-Type: application/json" \
  -d @inventory.json || echo "skeleton-app-vision unavailable, continuing without sending"
```

```json
{
  "environment": "production",
  "started_at": "2026-12-01T10:00:00Z",
  "os": { "name": "Ubuntu 24.04 LTS", "release": "noble", "kernel": "6.8.0-45", "id": "ubuntu", "version_id": "24.04" },
  "runtime": [{ "name": "Node.js", "version": "20.17.0" }],
  "components": [
    { "ecosystem": "npm", "name": "react", "version": "18.3.1", "direct": true },
    { "ecosystem": "npm", "name": "scheduler", "version": "0.23.2", "direct": false, "via": ["react-dom"] }
  ]
}
```

| Field | Rule |
|---|---|
| `os.name` | required |
| `components[]` | `ecosystem`, `name` and `version` required; `direct` (default `true`), `via` (who brought it in, at most 20) and `loaded` optional; at most 5,000 |
| `environment` | optional (default `production`); lowercase, digits and `- _ .`, up to 50 characters. Invalid values are rejected; at most 10 environments per application |
| response | `201` (new inventory), `200` (same as the previous one, nothing duplicated), `401` (token), `422` (invalid field, with the reason) |

The heartbeat is `POST /api/heartbeat` with `{"fingerprint": "<the one returned by the send>", "environment": "..."}`.
If the response has `"resend": true`, the server does not know that inventory and it must be sent again.
(`skeleton-app-vision-report` does not use heartbeats: it runs on every build.)

## Environment variables (Elixir lib and `skeleton-app-vision-report`)

| Variable | What for | Default |
|---|---|---|
| `SKELETON_APP_VISION_TOKEN` | the application's `avt_…` token | without it the lib stays inactive |
| `SKELETON_APP_VISION_URL` | your server's address (**required**; e.g. `http://localhost:4000` for testing) | without it the lib stays inactive |
| `SKELETON_APP_VISION_ENV` | environment to report (`staging`, `qa`…) | Elixir: `dev` with `mix`, `production` in a release. `skeleton-app-vision-report`: `production` |
| `SKELETON_APP_VISION_GIT_SHA` | running commit (optional). Links the version in production to the commit the AI will fix; the panel shows the commit with a link to the repository | the Elixir lib also reads `GIT_SHA`, `SOURCE_COMMIT`, `GITHUB_SHA` and `COMMIT_SHA` (in Docker: `ARG GIT_SHA` + `ENV GIT_SHA=$GIT_SHA`). `skeleton-app-vision-report` reads `GIT_SHA`, `GITHUB_SHA`, `CI_COMMIT_SHA`, `COMMIT_SHA` and `VERCEL_GIT_COMMIT_SHA` and, without them, runs `git rev-parse HEAD` |

In the Elixir lib you can also configure it in code: `config :skeleton_app_vision, environment: "staging"` and `token:`.
`skeleton-app-vision-report` reads the same variables (and accepts `--env`, `--token` and `--url` on the command line).

On the server, `APP_LOCALE=pt_BR` switches the panel and server-generated texts to Brazilian Portuguese (default: English).

## If something goes wrong

| What you see | Cause | What to do |
|---|---|---|
| `[skeleton_app_vision] inactive: SKELETON_APP_VISION_TOKEN is missing` | variable not set | set it and restart |
| `inactive: missing config :skeleton_app_vision, otp_app:` | step 2 was skipped | add `otp_app` |
| `could not reach the server (HTTP 401)` | wrong token, or already rotated | copy it again or rotate the token on the Tokens screen |
| `could not reach the server (HTTP 422)` | invalid environment, or 10 environments already used | see the reason in the response body |
| `could not reach the server (...)` | skeleton-app-vision down or no network access | the application carries on; the lib retries on its own |
| nothing in the log | `mix` was still compiling the dependencies the first time | wait for boot; the send happens ~5 s later |
