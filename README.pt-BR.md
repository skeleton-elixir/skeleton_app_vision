[English](README.md) | [Português (Brasil)](README.pt-BR.md)

# skeleton-app-vision

Mostra quais dependências, versões, sistema e runtime cada aplicação da empresa (Elixir, React, React Native)
está rodando, e deixa uma IA pesquisar vulnerabilidades e registrar o que achou.
Você sobe o seu próprio servidor (há um `Dockerfile` na raiz).

```
sua aplicação ──(lib)──▶ skeleton-app-vision ◀──(MCP)── IA (Claude, GPT…)
   envia o inventário       guarda e mostra        consulta e grava achados
```

## Começar em 3 passos

**1. Cadastre a aplicação.** No painel, abra **Tokens**, digite o nome, escolha a stack e clique em
**Criar e gerar token**. Copie o token (`avt_…`): ele aparece **uma vez só**. Um token serve para todos os
ambientes (dev, staging, production). Se quiser, informe também o **link do repositório** (só o link: o
skeleton-app-vision não guarda senha nem token do GitHub); isso ajuda a IA a achar o código certo.

**2. Instale a lib na aplicação**, informando o endereço do seu servidor em `SKELETON_APP_VISION_URL`.

<details>
<summary><strong>Elixir</strong></summary>

```elixir
# mix.exs
{:skeleton_app_vision, github: "skeleton-elixir/skeleton_app_vision", sparse: "libs/elixir"}
```

```elixir
# config/config.exs  (o nome do seu app)
config :skeleton_app_vision, otp_app: :nome_do_seu_app
```

```
SKELETON_APP_VISION_URL=https://vision.seu-dominio.com
SKELETON_APP_VISION_TOKEN=avt_...   # variável de ambiente (produção: nas variáveis do serviço)
```

Detalhes, Docker e o que a lib faz: [docs/elixir.pt-BR.md](docs/elixir.pt-BR.md).
</details>

<details>
<summary><strong>React / React Native</strong> (roda no build, nunca dentro do app)</summary>

```
pnpm add -D "git+https://github.com/skeleton-elixir/skeleton_app_vision.git#path:/libs/js"
```

No CI, depois de instalar as dependências, com `SKELETON_APP_VISION_URL` e `SKELETON_APP_VISION_TOKEN` (segredo) no CI:

```
pnpm exec skeleton-app-vision-report --env production
```

Com npm ou yarn, copie [`libs/js/skeleton-app-vision-report.mjs`](libs/js/skeleton-app-vision-report.mjs) para o repositório.
Detalhes, GitHub Actions, Docker e opções: [docs/javascript.pt-BR.md](docs/javascript.pt-BR.md).
</details>

**3. Confira.** Suba a aplicação (Elixir) ou rode o CI (React). Em poucos segundos o ambiente aparece sob a
aplicação em **Tokens**, e a aplicação entra no mapa da página inicial.

> **O skeleton-app-vision fora do ar nunca quebra a sua aplicação.** A lib só registra uma linha de erro no log (que o
> Sentry/AppSignal capturam) e segue. No React, o build continua passando.

## Conectar uma IA

Em **Tokens → Acesso de IA**, crie um acesso (`avm_…`), escolha **Leitura e gravação** ou **Somente leitura**
e copie o exemplo de configuração para Claude Code, Cursor ou Claude Desktop. O endereço do MCP é
`https://SEU-ENDERECO/mcp`. A IA consulta o inventário e grava achados; um achado vale para todas as
aplicações com o mesmo pacote. Mais em [docs/ai-and-alerts.pt-BR.md](docs/ai-and-alerts.pt-BR.md).

## Conectar uma IA pelo navegador (OAuth)

Sem copiar token: adicione o endereço e autorize na tela que abre no navegador (pede a senha do painel).

```
claude mcp add --transport http app-vision https://SEU-ENDERECO/mcp
# depois, dentro do Claude Code: /mcp → app-vision → Authenticate
```

O acesso pode **gravar** soluções e achados (desmarque a caixa para somente leitura), aparece em **Tokens** como
`Nome do cliente (OAuth)` e é revogado lá. O token vale 1 h e se renova sozinho por até 30 dias sem uso.
O token manual (`avm_…`) continua funcionando.

## Como resolver

Todo achado aberto traz, na tela **Achados** e no MCP (`how_to_fix`), os comandos para corrigir. Quem roda é
uma pessoa: o app-vision não executa nada nas aplicações. Para a IA que só consulta, crie o acesso como
**Somente leitura**. Hoje todo acesso de IA enxerga todas as aplicações (controle por projeto fica para a V2).

## Cruzamento automático de vulnerabilidades (sem IA)

A cada inventário novo, e de 12 em 12 horas, o servidor cruza as versões reportadas com o
[OSV.dev](https://osv.dev), a base pública que reúne os avisos da Erlang Ecosystem Foundation (Hex), GitHub
(npm), Debian, Ubuntu e Alpine. O que bater vira achado "Aviso oficial (osv.dev)" e dispara os mesmos avisos.

- **Elixir**: dependências Hex, Erlang/OTP e os pacotes do Linux (dpkg/apk) em que a aplicação roda.
- **React / React Native**: dependências npm.
- **Pacotes do Linux** só viram achado quando já existe correção publicada (atualizar a imagem resolve).
- **Não cobre**: kernel, outras distribuições (Red Hat, Amazon Linux...) e pacotes instalados fora do
  gerenciador. Quando há um achado "correção publicada", quem confirma se é explorável é uma pessoa ou a IA.
- **Privacidade**: saem para o OSV apenas ecossistema, nome e versão. Nome de pacote privado também sai:
  use `ignore` para não enviar.

```elixir
# config/runtime.exs do servidor
config :app, :advisories, enabled: true, include_unfixed: false, ignore: ["meu_pacote_interno"]
```

## Idioma

O painel e os textos gerados pelo servidor saem em inglês por padrão. Para português do Brasil, defina a
variável de ambiente `APP_LOCALE=pt_BR` no servidor. Os textos do MCP e a skill são em inglês; a IA é
instruída a responder no idioma de quem pergunta. As libs (Elixir e JavaScript) registram mensagens em inglês.

## No dia a dia

| Onde | Para quê |
|---|---|
| **Mapa** (`/`) | uma linha por aplicação e ambiente, com os achados abertos |
| **Achados** (`/findings`) | todos os achados; reabrir um descartado |
| **Tokens** (`/tokens`) | aplicações, acessos de IA, silenciar avisos por ambiente |
| **Engrenagem** (`/settings`) | avisos no Slack, Discord ou n8n |
| `/up` | saúde, para o monitor de uptime (sem login) |

## Mais informações

- [docs/elixir.pt-BR.md](docs/elixir.pt-BR.md): a lib Elixir em detalhe
- [docs/javascript.pt-BR.md](docs/javascript.pt-BR.md): `skeleton-app-vision-report` (React e React Native)
- [docs/reference.pt-BR.md](docs/reference.pt-BR.md): API para outras stacks, variáveis de ambiente, problemas comuns
- [docs/ai-and-alerts.pt-BR.md](docs/ai-and-alerts.pt-BR.md): MCP, achados, avisos, limites

## Desenvolvimento

```
mix setup && mix phx.server     # http://localhost:4000 (SQLite, sem instalar banco)
mix precommit                   # compila sem avisos, formata e roda os testes
cd libs/elixir && mix test      # lib Elixir
cd libs/js && node --test       # lib JavaScript
```

A imagem é publicada em `ghcr.io/skeleton-elixir/skeleton_app_vision` pelo GitHub Actions a cada tag `v*` (ou manualmente).
`priv/repo/demo_seed.exs` cria aplicações `demo-*` para ver o painel cheio.

## Licença

Distribuído sob a [licença MIT](LICENSE).
