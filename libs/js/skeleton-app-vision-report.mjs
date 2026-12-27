#!/usr/bin/env node
// skeleton-app-vision-report: envia ao skeleton-app-vision o inventário de dependências de uma aplicação JavaScript
// (React, React Native, Next, Vite...), lido do package.json e do lockfile.
//
// Roda no BUILD/CI, nunca dentro do app (web ou mobile): o token não pode ir num pacote que o usuário
// final baixa. Sem dependências: é um arquivo só, dá para instalar por GitHub ou apenas copiar.
//
// REGRA: se o skeleton-app-vision estiver fora do ar, o seu build NÃO falha. Sai com código 0 e só avisa.
// (`--strict` inverte isso, para quem quiser quebrar o build.)

import { execFileSync } from "node:child_process";
import { readFileSync, existsSync, realpathSync } from "node:fs";
import { join, resolve } from "node:path";
import { release as osRelease, platform } from "node:os";
import { pathToFileURL } from "node:url";

export const MAX_COMPONENTS = 5000; // limite do servidor
const MAX_VIA = 20; // limite do servidor
const MAX_RUNTIME = 20;
const SELF_NAME = "skeleton-app-vision-report";

// ───────────────────────────── YAML mínimo ─────────────────────────────
// Só o que pnpm-lock.yaml e yarn.lock (berry) usam: mapas por indentação, listas de textos, aspas,
// `{}`. Não é um parser YAML completo.

function findClosingQuote(line, quote) {
  for (let i = 1; i < line.length; i++) {
    if (line[i] === "\\" && quote === '"') i++;
    else if (line[i] === quote) return i;
  }
  return -1;
}

function unquote(value) {
  const q = value[0];
  if ((q === '"' || q === "'") && value.length >= 2 && value.at(-1) === q) {
    return q === "'" ? value.slice(1, -1).replace(/''/g, "'") : value.slice(1, -1).replace(/\\(["\\])/g, "$1");
  }
  return value;
}

function splitKey(line) {
  const q = line[0];
  if (q === '"' || q === "'") {
    const end = findClosingQuote(line, q);
    if (end < 0) return null;
    const rest = line.slice(end + 1);
    if (!rest.startsWith(":")) return null;
    return [unquote(line.slice(0, end + 1)), rest.slice(1).trim()];
  }
  const m = line.match(/^(.*?):(?:\s+(.*))?$/);
  return m ? [m[1], (m[2] ?? "").trim()] : null;
}

function scalar(value) {
  if (value === "{}") return {};
  if (value === "[]") return [];
  if (value.startsWith("{") || value.startsWith("[")) return value; // fluxo: não usamos
  return unquote(value);
}

export function parseYaml(text) {
  const root = {};
  const stack = [{ indent: -1, container: root, parent: null, key: null }];

  for (const raw of text.split(/\r?\n/)) {
    if (/^\s*(#.*)?$/.test(raw)) continue;
    const indent = raw.match(/^ */)[0].length;
    const line = raw.trim();

    while (stack.length > 1 && indent <= stack.at(-1).indent) stack.pop();
    const frame = stack.at(-1);

    if (line.startsWith("- ") || line === "-") {
      if (!Array.isArray(frame.container) && frame.parent) {
        frame.container = [];
        frame.parent[frame.key] = frame.container;
      }
      if (Array.isArray(frame.container)) frame.container.push(scalar(line.slice(2).trim()));
      continue;
    }

    const pair = splitKey(line);
    if (!pair || Array.isArray(frame.container)) continue;
    const [key, rest] = pair;

    if (rest === "") {
      const child = {};
      frame.container[key] = child;
      stack.push({ indent, container: child, parent: frame.container, key });
    } else {
      frame.container[key] = scalar(rest);
    }
  }
  return root;
}

// ───────────────────────────── lockfiles ─────────────────────────────
// Cada leitor devolve um grafo: { nodes: Map<"nome@versão", {name, version, deps:Set<chave>}>,
// resolveRoot(nome, spec) -> chave | undefined }. O resto do código não sabe de qual gerenciador veio.

const key = (name, version) => `${name}@${version}`;

function addNode(nodes, name, version) {
  const k = key(name, version);
  if (!nodes.has(k)) nodes.set(k, { name, version, deps: new Set() });
  return nodes.get(k);
}

/** package-lock.json (lockfileVersion 2 e 3). */
export function parseNpmLock(text) {
  const lock = JSON.parse(text);
  if (!lock.packages) throw new Error(`package-lock.json lockfileVersion ${lock.lockfileVersion ?? "?"} não suportado (use npm 7+)`);
  const pkgs = lock.packages;
  const nodes = new Map();
  const keyOfPath = new Map();

  for (const [path, pkg] of Object.entries(pkgs)) {
    if (path === "" || pkg.link || !pkg.version) continue;
    const name = pkg.name && !path.includes("node_modules/") ? pkg.name : path.split("node_modules/").pop();
    addNode(nodes, name, pkg.version);
    keyOfPath.set(path, key(name, pkg.version));
  }

  const resolveFrom = (from, dep) => {
    let base = from;
    for (;;) {
      const candidate = `${base ? base + "/" : ""}node_modules/${dep}`;
      if (keyOfPath.has(candidate)) return keyOfPath.get(candidate);
      if (!base) return undefined;
      const idx = base.lastIndexOf("node_modules/");
      base = idx <= 0 ? "" : base.slice(0, idx - 1);
    }
  };

  for (const [path, pkg] of Object.entries(pkgs)) {
    if (!keyOfPath.has(path)) continue;
    const node = nodes.get(keyOfPath.get(path));
    for (const dep of Object.keys({ ...pkg.dependencies, ...pkg.optionalDependencies })) {
      const target = resolveFrom(path, dep);
      if (target) node.deps.add(target);
    }
  }

  return { nodes, resolveRoot: (name) => keyOfPath.get(`node_modules/${name}`) };
}

/** Versão do pnpm sem o sufixo de peers, e dependências com alias (`nome@versão`). */
function pnpmDep(name, versionText) {
  if (typeof versionText !== "string") return null;
  const v = versionText.replace(/\(.*$/, "");
  if (/^(link|file|workspace):/.test(v)) return null;
  const alias = v.match(/^(@?[^@]+)@(\d.*)$/);
  return alias ? key(alias[1], alias[2]) : key(name, v);
}

function pnpmKey(raw) {
  const k = raw.replace(/^\//, "").replace(/\(.*$/, "");
  const i = k.lastIndexOf("@");
  return i > 0 ? [k.slice(0, i), k.slice(i + 1)] : null;
}

/** pnpm-lock.yaml (lockfileVersion 6 e 9). */
export function parsePnpmLock(text) {
  const lock = parseYaml(text);
  const version = String(lock.lockfileVersion ?? "");
  if (!/^(6|9)\./.test(version)) throw new Error(`pnpm-lock.yaml lockfileVersion ${version || "?"} não suportado (use pnpm 8 ou 9)`);

  const entries = lock.snapshots ?? lock.packages ?? {};
  const nodes = new Map();

  for (const raw of Object.keys(entries)) {
    const parsed = pnpmKey(raw);
    if (parsed) addNode(nodes, parsed[0], parsed[1]);
  }
  for (const [raw, entry] of Object.entries(entries)) {
    const parsed = pnpmKey(raw);
    if (!parsed) continue;
    const node = nodes.get(key(...parsed));
    for (const [dep, v] of Object.entries({ ...entry.dependencies, ...entry.optionalDependencies })) {
      const target = pnpmDep(dep, v);
      if (target && nodes.has(target)) node.deps.add(target);
    }
  }

  const importer = lock.importers?.["."] ?? lock;
  const roots = new Map();
  for (const section of ["dependencies", "devDependencies", "optionalDependencies"]) {
    for (const [name, spec] of Object.entries(importer[section] ?? {})) {
      const target = pnpmDep(name, typeof spec === "object" ? spec.version : spec);
      if (target) roots.set(name, target);
    }
  }
  return { nodes, resolveRoot: (name) => roots.get(name) };
}

function splitDescriptor(descriptor) {
  const i = descriptor.lastIndexOf("@");
  return i > 0 ? [descriptor.slice(0, i), descriptor.slice(i + 1)] : [descriptor, ""];
}

/** yarn.lock do Yarn 1 (classic). */
export function parseYarn1(text) {
  const entries = [];
  let current = null;
  let inDeps = false;

  for (const raw of text.split(/\r?\n/)) {
    if (!raw.trim() || raw.startsWith("#")) continue;
    const indent = raw.match(/^ */)[0].length;
    const line = raw.trim();

    if (indent === 0) {
      const descriptors = line.replace(/:$/, "").split(/,\s*/).map((d) => unquote(d.trim()));
      current = { descriptors, version: null, deps: {} };
      entries.push(current);
      inDeps = false;
    } else if (indent === 2) {
      inDeps = line === "dependencies:" || line === "optionalDependencies:";
      const m = line.match(/^version\s+"?([^"]+)"?$/);
      if (m) current.version = m[1];
    } else if (indent === 4 && inDeps) {
      const m = line.match(/^(?:"([^"]+)"|(\S+))\s+"?([^"]*)"?$/);
      if (m) current.deps[m[1] ?? m[2]] = m[3];
    }
  }
  return buildDescriptorGraph(entries, (name, range) => `${name}@${range}`);
}

/** yarn.lock do Yarn 2+ (berry): YAML com `__metadata`. */
export function parseYarnBerry(text) {
  const lock = parseYaml(text);
  const entries = [];
  for (const [header, value] of Object.entries(lock)) {
    if (header === "__metadata" || typeof value !== "object" || !value.version) continue;
    const descriptors = header.split(/,\s*/).map((d) => d.trim());
    // só pacotes do registro npm: workspaces, links, git e patches ficam de fora
    if (descriptors.some((d) => /@(workspace|link|portal|patch|file|git|github):/.test(d))) continue;
    entries.push({ descriptors, version: String(value.version), deps: { ...value.dependencies, ...value.optionalDependencies } });
  }
  const graph = buildDescriptorGraph(entries, (name, range) => `${name}@${range}`);
  const root = graph.resolveRoot;
  return { ...graph, resolveRoot: (name, spec) => root(name, /^[a-z]+:/.test(spec) ? spec : `npm:${spec}`) };
}

function buildDescriptorGraph(entries, descriptorKey) {
  const nodes = new Map();
  const byDescriptor = new Map();
  for (const entry of entries) {
    if (!entry.version) continue;
    const [name] = splitDescriptor(entry.descriptors[0]);
    addNode(nodes, name, entry.version);
    for (const d of entry.descriptors) byDescriptor.set(d, key(name, entry.version));
  }
  for (const entry of entries) {
    if (!entry.version) continue;
    const [name] = splitDescriptor(entry.descriptors[0]);
    const node = nodes.get(key(name, entry.version));
    for (const [dep, range] of Object.entries(entry.deps)) {
      const target = byDescriptor.get(descriptorKey(dep, range));
      if (target) node.deps.add(target);
    }
  }
  return { nodes, resolveRoot: (name, spec) => byDescriptor.get(descriptorKey(name, spec)) };
}

const LOCKFILES = [
  ["pnpm-lock.yaml", parsePnpmLock],
  ["yarn.lock", (text) => (/^__metadata:/m.test(text) ? parseYarnBerry(text) : parseYarn1(text))],
  ["package-lock.json", parseNpmLock],
  ["npm-shrinkwrap.json", parseNpmLock],
];

export function findLockfile(dir) {
  return LOCKFILES.find(([file]) => existsSync(join(dir, file)));
}

// ───────────────────────────── inventário ─────────────────────────────

/**
 * Do grafo e do package.json para a lista de componentes: direto ou transitivo, quem trouxe (`via`) e
 * se estava no que roda (`loaded`: alcançável por `dependencies`) ou só na ferramenta de build (devDependencies).
 */
export function toComponents(graph, pkg) {
  const prodSpecs = { ...pkg.dependencies, ...pkg.optionalDependencies };
  const devSpecs = Object.fromEntries(Object.entries(pkg.devDependencies ?? {}).filter(([n]) => !(n in prodSpecs)));
  const warnings = [];

  // Dependências fora do registro npm (git, arquivo, workspace, github:user/repo) não entram no inventário.
  // O próprio skeleton-app-vision-report é uma delas (instalado por git), então fica de fora sem alarde.
  const outsideRegistry = [];
  const rootKeys = (specs) =>
    Object.entries(specs).flatMap(([name, spec]) => {
      if (name === SELF_NAME) return [];
      const k = graph.resolveRoot(name, spec);
      if (k && graph.nodes.has(k)) return [k];
      if (/[:/]/.test(spec) && !spec.startsWith("npm:")) outsideRegistry.push(name);
      else warnings.push(`${name}@${spec} não está no lockfile`);
      return [];
    });

  const prodRoots = rootKeys(prodSpecs);
  const devRoots = rootKeys(devSpecs);
  if (outsideRegistry.length) {
    warnings.push(`${outsideRegistry.length} dependência(s) fora do registro npm (git/arquivo/workspace) não incluída(s): ${outsideRegistry.join(", ")}`);
  }
  const info = new Map();

  const walk = (roots, loaded) => {
    let frontier = [];
    for (const k of roots) if (!info.has(k)) { info.set(k, { via: [], loaded }); frontier.push(k); }
    while (frontier.length) {
      const next = [];
      for (const k of frontier) {
        const node = graph.nodes.get(k);
        const self = info.get(k);
        for (const dep of node.deps) {
          if (info.has(dep)) continue;
          info.set(dep, { via: [...self.via, node.name], loaded });
          next.push(dep);
        }
      }
      frontier = next;
    }
  };
  walk(prodRoots, true);
  walk(devRoots, false);

  const direct = new Set([...prodRoots, ...devRoots]);
  const components = [...info].map(([k, { via, loaded }]) => {
    const node = graph.nodes.get(k);
    const isDirect = direct.has(k);
    return {
      ecosystem: "npm",
      name: node.name,
      version: node.version,
      direct: isDirect,
      via: isDirect ? [] : trimVia(via),
      loaded,
    };
  });

  components.sort((a, b) => Number(b.direct) - Number(a.direct) || a.name.localeCompare(b.name) || a.version.localeCompare(b.version));

  if (components.length > MAX_COMPONENTS) {
    warnings.push(`${components.length} componentes: enviando só os ${MAX_COMPONENTS} primeiros (diretos primeiro)`);
    components.length = MAX_COMPONENTS;
  }
  return { components, warnings };
}

// O servidor aceita no máximo 20 itens em `via`: mantém o começo (a direta) e o fim (o pai).
function trimVia(via) {
  return via.length <= MAX_VIA ? via : [...via.slice(0, MAX_VIA / 2), ...via.slice(-MAX_VIA / 2)];
}

export function osInfo() {
  let pretty = null;
  let release = null;
  try {
    const fields = Object.fromEntries(
      readFileSync("/etc/os-release", "utf8")
        .split("\n")
        .flatMap((line) => {
          const m = line.match(/^([A-Z_]+)="?(.*?)"?$/);
          return m ? [[m[1], m[2]]] : [];
        }),
    );
    pretty = fields.PRETTY_NAME ?? null;
    release = fields.VERSION_CODENAME || fields.VERSION_ID || null;
  } catch {
    /* sem /etc/os-release (macOS, Windows) */
  }
  const fallback = { darwin: "macOS", win32: "Windows" }[platform()] ?? platform();
  return { name: pretty ?? fallback, release, kernel: osRelease() };
}

const FRAMEWORKS = [
  ["react", "React"],
  ["react-native", "React Native"],
  ["expo", "Expo SDK"],
  ["next", "Next.js"],
];

export function runtimeInfo(components, nodeVersion) {
  const runtime = [{ name: "Node.js", version: nodeVersion }];
  for (const [pkgName, label] of FRAMEWORKS) {
    const found = components.find((c) => c.name === pkgName && c.direct) ?? components.find((c) => c.name === pkgName);
    if (found) runtime.push({ name: label, version: found.version });
  }
  return runtime.slice(0, MAX_RUNTIME);
}

export function readPackageVersion() {
  try {
    return JSON.parse(readFileSync(new URL("./package.json", import.meta.url), "utf8")).version;
  } catch {
    return "0.0.0-copiado";
  }
}

const SHA_VARS = ["SKELETON_APP_VISION_GIT_SHA", "GIT_SHA", "GITHUB_SHA", "CI_COMMIT_SHA", "COMMIT_SHA", "VERCEL_GIT_COMMIT_SHA"];

/** Commit do build: variável de ambiente do CI e, na falta, `git rev-parse HEAD` na pasta. Nunca falha. */
export function detectGitSha(dir, env = process.env, git = execFileSync) {
  for (const name of SHA_VARS) {
    const value = (env[name] ?? "").trim();
    if (value) return value;
  }
  try {
    return git("git", ["rev-parse", "HEAD"], { cwd: dir, encoding: "utf8", timeout: 3000, stdio: ["ignore", "pipe", "ignore"] }).trim();
  } catch {
    return null;
  }
}

/** Monta o payload do `POST /api/ingest` a partir de uma pasta de projeto. */
export function buildInventory({ dir, lockfile, environment, nodeVersion, gitSha }) {
  const pkgPath = join(dir, "package.json");
  if (!existsSync(pkgPath)) throw new Error(`não achei package.json em ${dir}`);
  const pkg = JSON.parse(readFileSync(pkgPath, "utf8"));

  let file;
  let parse;
  if (lockfile) {
    file = resolve(dir, lockfile);
    parse = LOCKFILES.find(([name]) => file.endsWith(name))?.[1];
    if (!parse) throw new Error(`não sei ler ${lockfile} (suporte: ${LOCKFILES.map(([n]) => n).join(", ")})`);
  } else {
    const found = findLockfile(dir);
    if (!found) throw new Error(`nenhum lockfile em ${dir} (esperado: ${LOCKFILES.map(([n]) => n).join(", ")}). Rode a instalação antes.`);
    file = join(dir, found[0]);
    parse = found[1];
  }

  const graph = parse(readFileSync(file, "utf8"));
  const { components, warnings } = toComponents(graph, pkg);
  if (components.length === 0) throw new Error(`nenhuma dependência encontrada em ${file}`);

  return {
    payload: {
      environment,
      started_at: new Date().toISOString(),
      ...(gitSha ? { git_sha: gitSha } : {}),
      lib: { name: "skeleton-app-vision-report", version: readPackageVersion() },
      os: osInfo(),
      runtime: runtimeInfo(components, nodeVersion),
      components,
    },
    warnings,
    lockfile: file,
  };
}

// ───────────────────────────── envio ─────────────────────────────

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

function describeError(error) {
  const cause = error?.cause?.code ?? error?.cause?.message;
  if (error?.name === "TimeoutError" || error?.name === "AbortError") return "tempo esgotado";
  return cause ? `${error.message} (${cause})` : (error?.message ?? String(error));
}

/** Envia o inventário. Nunca levanta: devolve `{ok: true, ...}` ou `{ok: false, reason}`. */
export async function sendInventory({ url, token, payload, timeoutMs = 10_000, retryDelayMs = 2_000, fetchImpl = fetch }) {
  for (let attempt = 1; attempt <= 2; attempt++) {
    try {
      const response = await fetchImpl(`${url}/api/ingest`, {
        method: "POST",
        headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
        body: JSON.stringify(payload),
        signal: AbortSignal.timeout(timeoutMs),
      });
      const text = await response.text();
      let body = null;
      try { body = JSON.parse(text); } catch { /* resposta que não é JSON (proxy, página de erro) */ }

      if (response.ok && body && typeof body === "object" && body.fingerprint) {
        return { ok: true, status: body.status, environment: body.environment };
      }
      if (response.status === 401) return { ok: false, reason: "token recusado (401): confira o SKELETON_APP_VISION_TOKEN" };
      if (response.status === 422) return { ok: false, reason: `o servidor recusou o inventário (422): ${JSON.stringify(body?.errors ?? body)}` };
      if (response.status >= 500 && attempt === 1) { await sleep(retryDelayMs); continue; }
      return { ok: false, reason: `resposta inesperada (HTTP ${response.status})` };
    } catch (error) {
      if (attempt === 1) { await sleep(retryDelayMs); continue; }
      return { ok: false, reason: describeError(error) };
    }
  }
  return { ok: false, reason: "falha desconhecida" };
}

// ───────────────────────────── CLI ─────────────────────────────

const HELP = `skeleton-app-vision-report: envia ao skeleton-app-vision o inventário de dependências (package.json + lockfile).

Uso:  skeleton-app-vision-report [pasta] [opções]

Opções:
  --env <nome>          ambiente a reportar (padrão: SKELETON_APP_VISION_ENV ou "production")
  --token <avt_...>     token da aplicação (padrão: SKELETON_APP_VISION_TOKEN)
  --url <endereço>      endereço do skeleton-app-vision (obrigatório; ou SKELETON_APP_VISION_URL)
  --lockfile <arquivo>  lockfile a usar (padrão: detecta pnpm-lock.yaml, yarn.lock ou package-lock.json)
  --node-version <v>    versão do Node a reportar (padrão: a do Node que está rodando)
  --timeout <ms>        tempo máximo por requisição (padrão: 10000)
  --dry-run             só imprime o inventário, não envia (não precisa de token)
  --strict              sai com erro se não conseguir enviar (padrão: avisa e sai com sucesso)
  -h, --help            esta ajuda

Se o skeleton-app-vision estiver fora do ar, o seu build não falha: o comando avisa e termina com código 0.`;

export function parseArgs(argv) {
  const opts = { dir: null, flags: {} };
  const valued = new Set(["env", "token", "url", "lockfile", "node-version", "timeout"]);
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === "-h" || arg === "--help") opts.flags.help = true;
    else if (arg.startsWith("--")) {
      const [name, inline] = arg.slice(2).split(/=(.*)/s);
      if (valued.has(name)) opts.flags[name] = inline ?? argv[++i];
      else opts.flags[name] = true;
    } else if (!opts.dir) opts.dir = arg;
  }
  return opts;
}

/** Roda o comando. Devolve o código de saída; nunca levanta. */
export async function run(argv, env = process.env, io = { out: console.log, err: console.error }, deps = {}) {
  const { flags, dir: dirArg } = parseArgs(argv);
  if (flags.help) { io.out(HELP); return 0; }

  const strict = Boolean(flags.strict);
  const fail = (message) => {
    io.err(`skeleton-app-vision: ${message}${strict ? "" : " Seguindo sem enviar."}`);
    return strict ? 1 : 0;
  };

  try {
    const environment = (flags.env ?? env.SKELETON_APP_VISION_ENV ?? "production").toString().trim().toLowerCase() || "production";
    const dir = resolve(dirArg ?? process.cwd());
    const nodeVersion = (flags["node-version"] ?? process.version).toString().replace(/^v/, "");

    const { payload, warnings, lockfile } = buildInventory({ dir, lockfile: flags.lockfile, environment, nodeVersion, gitSha: detectGitSha(dir, env, deps.git) });
    for (const w of warnings) io.err(`skeleton-app-vision: aviso: ${w}`);

    if (flags["dry-run"]) { io.out(JSON.stringify(payload, null, 2)); return 0; }

    const token = (flags.token ?? env.SKELETON_APP_VISION_TOKEN ?? "").toString().trim();
    if (!token) return fail("sem token (defina SKELETON_APP_VISION_TOKEN); nada foi enviado.");

    const url = (flags.url ?? env.SKELETON_APP_VISION_URL ?? "").toString().trim().replace(/\/+$/, "");
    if (!url) return fail("sem endereço (defina SKELETON_APP_VISION_URL); nada foi enviado.");
    const timeoutMs = Number(flags.timeout) > 0 ? Number(flags.timeout) : 10_000;

    const result = await sendInventory({ url, token, payload, timeoutMs, ...deps });
    if (!result.ok) return fail(`não consegui enviar o inventário (${result.reason}).`);

    io.out(`skeleton-app-vision: inventário enviado (${result.status}, ${payload.components.length} componentes, ambiente ${result.environment ?? environment}, ${lockfile.split("/").pop()})`);
    return 0;
  } catch (error) {
    return fail(`não foi possível montar o inventário (${error.message}).`);
  }
}

const isMain = (() => {
  try { return Boolean(process.argv[1]) && import.meta.url === pathToFileURL(realpathSync(process.argv[1])).href; }
  catch { return false; }
})();

if (isMain) {
  run(process.argv.slice(2)).then((code) => process.exit(code), () => process.exit(0));
}
