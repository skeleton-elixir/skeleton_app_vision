[English](reference.md) | [Português (Brasil)](reference.pt-BR.md)

# Referência: API, variáveis e problemas comuns

Para quem integra uma stack sem lib, ou precisa diagnosticar algo.

## Qualquer outra stack: a API

A lib Elixir e o `skeleton-app-vision-report` usam a mesma API, então qualquer coisa que envie este JSON serve:

```
curl --silent --show-error --max-time 10 -X POST https://SEU-ENDERECO/api/ingest \
  -H "Authorization: Bearer $SKELETON_APP_VISION_TOKEN" \
  -H "Content-Type: application/json" \
  -d @inventario.json || echo "skeleton-app-vision indisponível, seguindo sem enviar"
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

| Campo | Regra |
|---|---|
| `os.name` | obrigatório |
| `components[]` | `ecosystem`, `name` e `version` obrigatórios; `direct` (padrão `true`), `via` (quem trouxe, no máximo 20) e `loaded` opcionais; no máximo 5.000 |
| `environment` | opcional (padrão `production`); minúsculas, números e `- _ .`, até 50 caracteres. Inválido é recusado; no máximo 10 ambientes por aplicação |
| resposta | `201` (inventário novo), `200` (igual ao anterior, nada duplicado), `401` (token), `422` (campo inválido, com o motivo) |

O sinal de vida é `POST /api/heartbeat` com `{"fingerprint": "<o devolvido pelo envio>", "environment": "..."}`.
Se a resposta trouxer `"resend": true`, o servidor não conhece aquele inventário e ele deve ser reenviado.
(O `skeleton-app-vision-report` não usa heartbeat: ele roda a cada build.)

## Variáveis de ambiente (lib Elixir e `skeleton-app-vision-report`)

| Variável | Para quê | Padrão |
|---|---|---|
| `SKELETON_APP_VISION_TOKEN` | token `avt_…` da aplicação | sem ele a lib fica inativa |
| `SKELETON_APP_VISION_URL` | endereço do seu servidor (**obrigatório**; ex.: `http://localhost:4000` para testar) | sem ele a lib fica inativa |
| `SKELETON_APP_VISION_ENV` | ambiente a reportar (`staging`, `qa`…) | Elixir: `dev` com `mix`, `production` num release. `skeleton-app-vision-report`: `production` |
| `SKELETON_APP_VISION_GIT_SHA` | commit em execução (opcional). Liga a versão em produção ao commit que a IA vai corrigir; o painel mostra o commit com link para o repositório | a lib Elixir também lê `GIT_SHA`, `SOURCE_COMMIT`, `GITHUB_SHA` e `COMMIT_SHA` (no Docker: `ARG GIT_SHA` + `ENV GIT_SHA=$GIT_SHA`). O `skeleton-app-vision-report` lê `GIT_SHA`, `GITHUB_SHA`, `CI_COMMIT_SHA`, `COMMIT_SHA` e `VERCEL_GIT_COMMIT_SHA` e, sem elas, roda `git rev-parse HEAD` |

Na lib Elixir também dá para configurar em código: `config :skeleton_app_vision, environment: "staging"` e `token:`.
O `skeleton-app-vision-report` lê as mesmas variáveis (e aceita `--env`, `--token` e `--url` na linha de comando).

## Se algo der errado

| O que aparece | Causa | O que fazer |
|---|---|---|
| `[skeleton_app_vision] inactive: SKELETON_APP_VISION_TOKEN is missing` | variável não definida | defina e reinicie |
| `inactive: missing config :skeleton_app_vision, otp_app:` | faltou o passo 2 | adicione o `otp_app` |
| `could not reach the server (HTTP 401)` | token errado, ou já renovado | copie de novo ou renove o token na tela Tokens |
| `could not reach the server (HTTP 422)` | ambiente inválido, ou 10 ambientes já usados | veja o motivo no corpo da resposta |
| `could not reach the server (...)` | skeleton-app-vision fora do ar ou sem acesso de rede | a aplicação segue normal; a lib tenta de novo sozinha |
| nada no log | o `mix` ainda estava compilando as dependências na primeira vez | espere o boot; o envio ocorre ~5 s depois |
