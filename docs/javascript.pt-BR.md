[English](javascript.md) | [Português (Brasil)](javascript.pt-BR.md)

# React e React Native (`skeleton-app-vision-report`)

Instalação, CI, opções e limitações. Resumo no [README](../README.pt-BR.md).

Para JavaScript a lib é o comando **`skeleton-app-vision-report`** (`libs/js`): um arquivo só, sem dependências, que lê o
`package.json` e o lockfile e envia o inventário. Serve para React (Next, Vite…) e para React Native (Expo ou
não).

> **Roda no build/CI, nunca dentro do app.** O token não pode ir num pacote que o usuário final baixa (site
> ou app de loja): quem baixa consegue extraí-lo e gravar inventário falso. Por isso o comando roda na
> máquina de build, e o token fica como **segredo do CI**.

## Mesma aplicação, mais de uma linguagem

Uma aplicação Elixir com pacotes npm (o `assets/` do Phoenix) é **uma aplicação com um token só**: rode este
comando dentro de `assets/` com o mesmo token e o mesmo ambiente que a lib Elixir usa. O servidor guarda o
último envio de cada lib e mostra a soma, com uma linha no mapa por linguagem. Sistema operacional e runtime vêm
da lib que roda dentro da aplicação, não da máquina de build. Uma lib que para de enviar mantém os últimos
pacotes; exclua a aplicação (ou o ambiente) para começar de novo.

**1. Instale** (no projeto da aplicação):

```
pnpm add -D skeleton-app-vision-report   # ou npm install -D / yarn add -D
```

**2. Defina no CI** `SKELETON_APP_VISION_URL` (o endereço do seu servidor) e, como segredo, o token (`SKELETON_APP_VISION_TOKEN`, o `avt_…` da tela Tokens). Nunca no código.

**3. Rode no CI, depois da instalação das dependências:**

```
pnpm exec skeleton-app-vision-report --env production
```

Por exemplo, no GitHub Actions:

```yaml
- run: pnpm install --frozen-lockfile
- name: Inventário no skeleton-app-vision (não quebra o build)
  run: pnpm exec skeleton-app-vision-report --env production
  env:
    SKELETON_APP_VISION_URL: ${{ vars.SKELETON_APP_VISION_URL }}
    SKELETON_APP_VISION_TOKEN: ${{ secrets.SKELETON_APP_VISION_TOKEN }}
```

Num `Dockerfile` (BuildKit), com o token como *secret* de build (nunca `ARG`, que fica no histórico da imagem):

```dockerfile
RUN --mount=type=secret,id=skeleton_app_vision_token \
    SKELETON_APP_VISION_URL=https://vision.seu-dominio.com SKELETON_APP_VISION_TOKEN="$(cat /run/secrets/skeleton_app_vision_token)" pnpm exec skeleton-app-vision-report --env production
```

```
docker build --secret id=skeleton_app_vision_token,env=SKELETON_APP_VISION_TOKEN .
```

**React Native:** é o mesmo comando, na raiz do projeto, num passo do CI depois da instalação (no EAS Build,
pode ser o hook `eas-build-post-install` do `package.json`, mas confira na documentação do EAS, que eu não testei; guarde o token como segredo do EAS). Use `--env production`
nos builds de loja e, por exemplo, `--env staging` nos internos. Cada ambiente aparece sozinho na tela Tokens.

**4. Confira.** Deve imprimir:

```
skeleton-app-vision: inventory sent (new, 87 components, environment production, pnpm-lock.yaml)
```

e a aplicação ganha o ambiente na tela **Tokens**. Para ver o que seria enviado sem enviar (e sem token):
`pnpm exec skeleton-app-vision-report --dry-run`.

**O que ele lê e envia:**
- Lockfiles: **pnpm 8 e 9** (`pnpm-lock.yaml`), **yarn 1** e **yarn 2+** (`yarn.lock`) e **npm 7+**
  (`package-lock.json`). Foram testados com lockfiles reais de cada gerenciador, e os quatro primeiros dão
  exatamente o mesmo resultado para o mesmo `package.json`.
- Cada dependência com **versão**, se é **direta** ou **transitiva** e **quem a trouxe** (`via`, ex.:
  `follow-redirects ← axios`). `loaded` é `true` para o que está em `dependencies` (e suas filhas) e `false`
  para o que só existe por `devDependencies` (ferramentas de build).
- Runtime: Node.js (o do build; use `--node-version` se o seu runtime for outro), React, React Native, Expo
  e Next.js, quando presentes. Sistema operacional: o da máquina de build.
- **Só nomes e versões.** Nunca código-fonte, variáveis de ambiente nem o conteúdo do `package.json`.

**Se o skeleton-app-vision estiver fora do ar, o seu build não falha:** o comando avisa em uma linha e termina com
código 0 (timeout de 10 s e uma nova tentativa). Quem quiser o contrário usa `--strict`.

| Opção | Para quê |
|---|---|
| `--env <nome>` | ambiente (padrão: `SKELETON_APP_VISION_ENV`, ou `production`) |
| `--dry-run` | imprime o inventário e não envia |
| `--strict` | sai com erro (código 1) se não conseguir enviar |
| `--lockfile <arquivo>` | força um lockfile (padrão: detecta `pnpm-lock.yaml`, `yarn.lock` ou `package-lock.json`) |
| `--node-version <v>` | versão do Node a reportar |
| `--timeout <ms>` | tempo máximo por requisição (padrão 10000) |
| `--url <endereço>` | endereço do seu servidor (obrigatório; ou `SKELETON_APP_VISION_URL`) |

**Limitações conhecidas:** monorepos com *workspaces* (o comando espera o lockfile na pasta do app, ao lado do
`package.json`); `npm` com lockfile v1, `pnpm` 7 ou anterior e `bun.lockb` (a mensagem diz o que atualizar);
dependências por git, arquivo ou workspace não entram no inventário (o comando avisa quais ficaram de fora).
