# skeleton-app-vision-report

Envia o inventário de dependências de uma aplicação JavaScript (React, React Native, Next, Vite...) a um
servidor [skeleton-app-vision](https://github.com/skeleton-elixir/skeleton_app_vision), que diz o que está
vulnerável. Lê o `package.json` e o lockfile do npm, pnpm ou yarn. Sem dependências.

[English](README.md)

```bash
pnpm add -D skeleton-app-vision-report   # ou npm install -D / yarn add -D
```

Rode no CI, depois do install, com o token da aplicação (nunca coloque o token no código do app):

```bash
SKELETON_APP_VISION_URL=https://vision.exemplo.com SKELETON_APP_VISION_TOKEN=avt_... \
  pnpm exec skeleton-app-vision-report --env production
```

`--dry-run` só imprime o inventário. Se o servidor estiver fora, o build não falha (`--strict` muda isso).
