# skeleton-app-vision-report

Sends a JavaScript application's dependency inventory (React, React Native, Next, Vite...) to a
[skeleton-app-vision](https://github.com/skeleton-elixir/skeleton_app_vision) server, which tells you what is
vulnerable. Reads `package.json` and the npm, pnpm or yarn lockfile. No dependencies.

[Português](README.pt-BR.md)

```bash
pnpm add -D skeleton-app-vision-report   # or npm install -D / yarn add -D
```

Run it in CI, after the install, with the token of the application (never put the token in the app code):

```bash
SKELETON_APP_VISION_URL=https://vision.example.com SKELETON_APP_VISION_TOKEN=avt_... \
  pnpm exec skeleton-app-vision-report --env production
```

`--dry-run` only prints the inventory. If the server is down, your build does not fail (`--strict` changes that).
