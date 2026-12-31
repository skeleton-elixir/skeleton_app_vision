[English](README.md) | [Português (Brasil)](README.pt-BR.md)

# skeleton-app-vision

Veja o que cada aplicação está rodando, o que está vulnerável, e deixe a sua IA corrigir.

Funciona com Elixir, React, React Native, Python e Ruby. Você roda o próprio servidor (`Dockerfile` incluído).

## Início rápido

**1. Suba o painel**

```
git clone https://github.com/skeleton-elixir/skeleton_app_vision.git
cd skeleton_app_vision
docker compose up
```

**2. Crie um token.** Abra http://localhost:4500 (`admin` / `admin`) → **Tokens** → nome → **Criar e gerar token** → copie.

**3. Adicione a lib no seu app** (`mix.exs` e `config/config.exs`):

```elixir
{:skeleton_app_vision, "~> 0.1"}
```

```elixir
config :skeleton_app_vision, otp_app: :nome_do_seu_app
```

**4. Inicie o seu app**

```
export SKELETON_APP_VISION_URL=http://localhost:4500
export SKELETON_APP_VISION_TOKEN=avt_seu_token
mix deps.get && mix phx.server
```

Em alguns segundos ele aparece no mapa. React ou React Native? Use [isto](#instalação) no lugar dos passos 3 e 4.

**5. Deixe a IA corrigir**

```
claude mcp add --transport http app-vision http://localhost:4500/mcp
```

Abra o Claude Code no seu projeto, rode `/mcp` → **app-vision** → **Authenticate** e peça:

```
Veja os achados do app-vision para este projeto e resolva todos.
```

> Os valores padrão são só para a sua máquina: o painel escuta apenas em localhost. Num servidor, defina o seu `PANEL_PASSWORD` e `SECRET_KEY_BASE`, use HTTPS e mude o [docker-compose.yml](docker-compose.yml) como preferir. A imagem está no [Dockerfile](Dockerfile).

![Mapa das aplicações e suas vulnerabilidades](docs/images/map.pt-BR.png)

```
sua aplicação ──(lib)──▶ skeleton-app-vision ◀──(MCP)── sua IA ──▶ seu código
   envia o inventário       acha o que está vulnerável     lê os achados, corrige o projeto
```

## A sua IA corrige o que foi encontrado

Conecte uma IA (Claude Code, Cursor...) ao **skeleton-app-vision** e abra-a **dentro do projeto**. Ela passa a ter
os dois lados: a lista de problemas e o código. Peça:

```
Veja os achados do app-vision para este projeto e resolva todos. Atualize as dependências, rode os testes e
grave o que você fez.
```

Ela consegue passar por todos os achados: verificar se o seu código chega à falha, atualizar o pacote, rodar os testes e
gravar a análise. O que ainda não tem correção publicada, ou está na imagem do servidor, ela avisa.

O achado vira **resolvido** sozinho, quando você publica a versão corrigida. A IA só altera o projeto quando você
pede, e nunca executa nada nos seus servidores.

## O que você vê

**Cada aplicação:** sistema, runtime, pacotes, o relatório da IA e todas as vulnerabilidades.

![Aplicação com o relatório do agente e as vulnerabilidades](docs/images/application.pt-BR.png)

**Cada achado:** a versão corrigida e os comandos para chegar nela. Exporta em PDF.

![Achados com os comandos para corrigir](docs/images/findings.pt-BR.png)

## Instalação

**1. Crie um token.** No painel: **Tokens** → nome e stack → **Criar e gerar token**. Copie (`avt_…`), ele aparece
uma vez só. Um token serve para todos os ambientes.

**2. Instale a lib** na sua aplicação.

Elixir ([detalhes](docs/elixir.pt-BR.md)):

```elixir
# mix.exs
{:skeleton_app_vision, "~> 0.1"}

# config/config.exs
config :skeleton_app_vision, otp_app: :nome_do_seu_app
```

```
SKELETON_APP_VISION_URL=https://vision.seu-dominio.com
SKELETON_APP_VISION_TOKEN=avt_...
```

React / React Native ([detalhes](docs/javascript.pt-BR.md)), no CI, com as mesmas duas variáveis:

```
pnpm add -D skeleton-app-vision-report
pnpm exec skeleton-app-vision-report --env production
```

Roda no build, nunca dentro do app. Com npm ou yarn: `npm install -D` ou `yarn add -D`.

Python e Ruby: veja [libs/python](libs/python/README.pt-BR.md) e [libs/ruby](libs/ruby/README.pt-BR.md).

**3. Publique.** A aplicação aparece no mapa. Se o skeleton-app-vision estiver fora do ar, a sua aplicação e o seu
build continuam funcionando.

## Conectar a IA

Pelo navegador, sem copiar token:

```
claude mcp add --transport http app-vision https://SEU-ENDERECO/mcp
# dentro do Claude Code: /mcp → app-vision → Authenticate
```

Ou com token: **Tokens → Acesso de IA** cria um acesso `avm_…`, com **leitura e gravação** ou **somente leitura**,
e mostra a configuração para Claude Code, Cursor e Claude Desktop.

Para preencher o relatório de um projeto no painel, rode `/mcp__app-vision__fill_report` no Claude Code.

Todo acesso de IA enxerga todas as aplicações. O acesso por projeto está previsto para a V2.
Mais em [docs/ai-and-alerts.pt-BR.md](docs/ai-and-alerts.pt-BR.md).

## Cruzamento de vulnerabilidades (sem IA)

A cada inventário novo, e a cada 12 horas, as versões são cruzadas com o [OSV.dev](https://osv.dev).

- **Cobre:** pacotes Hex e npm, Erlang/OTP e pacotes Debian, Ubuntu e Alpine (só quando há correção publicada).
- **Não cobre:** o kernel, outras distribuições e programas instalados fora do gerenciador de pacotes.
- **Vai para o OSV:** ecossistema, nome e versão, inclusive de pacotes privados. Use `ignore` para segurar.

```elixir
# config/runtime.exs do servidor
config :app, :advisories, enabled: true, include_unfixed: false, ignore: ["meu_pacote_interno"]
```

## Telas

| Tela | Para quê |
|---|---|
| **Mapa** (`/`) | aplicações e achados em aberto |
| **Achados** (`/findings`) | todos os achados, exportação em PDF |
| **Histórico** (`/history`) | o que mudou entre publicações e as vulnerabilidades de cada versão (últimas 10 por padrão; dá para excluir as antigas) |
| **Tokens** (`/tokens`) | aplicações, acessos de IA, silenciar avisos |
| **Configurações** (`/settings`) | avisos para Slack, Discord ou n8n |
| `/up` | saúde, sem login |

O painel vem em inglês. Defina `APP_LOCALE=pt_BR` para português.

## Documentação

- [Lib Elixir](docs/elixir.pt-BR.md)
- [Lib JavaScript](docs/javascript.pt-BR.md)
- [Referência](docs/reference.pt-BR.md): API para outras stacks, variáveis de ambiente, problemas comuns
- [IA e avisos](docs/ai-and-alerts.pt-BR.md)

## Desenvolvimento

```
mix setup && mix phx.server               # http://localhost:4000, SQLite
mix run priv/repo/demo_seed.exs           # aplicações de demonstração
mix precommit                             # compila, formata e testa
cd libs/elixir && mix test                # lib Elixir
cd libs/js && node --test                 # lib JavaScript
cd libs/python && PYTHONPATH=. python3 -m unittest discover -s tests   # lib Python
cd libs/ruby && ruby -Ilib test/lib_test.rb                            # lib Ruby
```

Cada tag `v*` publica a imagem em `ghcr.io/skeleton-elixir/skeleton_app_vision`.

## Licença

[MIT](LICENSE)
