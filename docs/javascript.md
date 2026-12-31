[English](javascript.md) | [Português (Brasil)](javascript.pt-BR.md)

# React and React Native (`skeleton-app-vision-report`)

Installation, CI, options and limitations. Summary in the [README](../README.md).

For JavaScript the lib is the **`skeleton-app-vision-report`** command (`libs/js`): a single file, with no
dependencies, that reads `package.json` and the lockfile and sends the inventory. It works for React (Next,
Vite…) and for React Native (Expo or not).

> **It runs at build/CI time, never inside the app.** The token cannot ship in a bundle the end user downloads
> (website or store app): anyone who downloads it can extract the token and record a fake inventory. So the
> command runs on the build machine, and the token stays a **CI secret**.

## Same application, more than one language

An Elixir application with npm packages (Phoenix `assets/`) is **one application with one token**: run this
command in `assets/` with the same token and environment the Elixir lib uses. The server keeps the last report
of each lib and shows their sum, one map line per language. Operating system and runtime come from the lib that
runs inside the application, not from the build machine. A lib that stops reporting keeps its last packages;
delete the application (or environment) to start over.

**1. Install** (in the application's project):

```
pnpm add -D skeleton-app-vision-report   # or npm install -D / yarn add -D
```

**2. Set in CI** `SKELETON_APP_VISION_URL` (your server's address) and, as a secret, the token
(`SKELETON_APP_VISION_TOKEN`, the `avt_…` from the Tokens screen). Never in the code.

**3. Run it in CI, after installing the dependencies:**

```
pnpm exec skeleton-app-vision-report --env production
```

For example, in GitHub Actions:

```yaml
- run: pnpm install --frozen-lockfile
- name: Inventory to skeleton-app-vision (does not break the build)
  run: pnpm exec skeleton-app-vision-report --env production
  env:
    SKELETON_APP_VISION_URL: ${{ vars.SKELETON_APP_VISION_URL }}
    SKELETON_APP_VISION_TOKEN: ${{ secrets.SKELETON_APP_VISION_TOKEN }}
```

In a `Dockerfile` (BuildKit), with the token as a build *secret* (never `ARG`, which stays in the image history):

```dockerfile
RUN --mount=type=secret,id=skeleton_app_vision_token \
    SKELETON_APP_VISION_URL=https://vision.your-domain.com SKELETON_APP_VISION_TOKEN="$(cat /run/secrets/skeleton_app_vision_token)" pnpm exec skeleton-app-vision-report --env production
```

```
docker build --secret id=skeleton_app_vision_token,env=SKELETON_APP_VISION_TOKEN .
```

**React Native:** it is the same command, at the project root, in a CI step after installation (on EAS Build it
can be the `eas-build-post-install` hook in `package.json`, but check the EAS documentation, as I have not
tested this; keep the token as an EAS secret). Use `--env production` for store builds and, for example,
`--env staging` for internal ones. Each environment shows up on its own on the Tokens screen.

**4. Check.** It should print:

```
skeleton-app-vision: inventory sent (new, 87 components, environment production, pnpm-lock.yaml)
```

and the application gains the environment on the **Tokens** screen. To see what would be sent without sending it
(and without a token): `pnpm exec skeleton-app-vision-report --dry-run`.

**What it reads and sends:**
- Lockfiles: **pnpm 8 and 9** (`pnpm-lock.yaml`), **yarn 1** and **yarn 2+** (`yarn.lock`) and **npm 7+**
  (`package-lock.json`). They were tested with real lockfiles from each manager, and the first four give exactly
  the same result for the same `package.json`.
- Each dependency with its **version**, whether it is **direct** or **transitive** and **who brought it in**
  (`via`, e.g. `follow-redirects ← axios`). `loaded` is `true` for what is in `dependencies` (and their
  children) and `false` for what exists only because of `devDependencies` (build tools).
- Runtime: Node.js (the build's; use `--node-version` if your runtime is different), React, React Native, Expo
  and Next.js, when present. Operating system: the build machine's.
- **Only names and versions.** Never source code, environment variables or the contents of `package.json`.

**If skeleton-app-vision is down, your build does not fail:** the command warns in one line and exits with code
0 (10 s timeout and one retry). If you want the opposite, use `--strict`.

| Option | What for |
|---|---|
| `--env <name>` | environment (default: `SKELETON_APP_VISION_ENV`, or `production`) |
| `--dry-run` | prints the inventory and does not send it |
| `--strict` | exits with an error (code 1) if it cannot send |
| `--lockfile <file>` | forces a lockfile (default: detects `pnpm-lock.yaml`, `yarn.lock` or `package-lock.json`) |
| `--node-version <v>` | Node version to report |
| `--timeout <ms>` | maximum time per request (default 10000) |
| `--url <address>` | your server's address (required; or `SKELETON_APP_VISION_URL`) |

**Known limitations:** monorepos with *workspaces* (the command expects the lockfile in the app's folder, next to
`package.json`); `npm` with a v1 lockfile, `pnpm` 7 or earlier and `bun.lockb` (the message says what to
upgrade); git, file or workspace dependencies are not included in the inventory (the command says which were
left out).
