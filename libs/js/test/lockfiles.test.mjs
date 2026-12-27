import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { buildInventory, toComponents, findLockfile, parseNpmLock, parsePnpmLock } from "../skeleton-app-vision-report.mjs";

const fixtures = new URL("./fixtures/", import.meta.url).pathname;
const MANAGERS = ["npm", "pnpm9", "pnpm8", "yarn1", "yarn4"];

const inventory = (name) => buildInventory({ dir: join(fixtures, name), environment: "test", nodeVersion: "20.0.0" });
const byName = (components) => new Map(components.map((c) => [c.name, c]));
const idsOf = (components) => new Set(components.map((c) => `${c.name}@${c.version}`));

for (const manager of MANAGERS) {
  test(`${manager}: dependências diretas e versões fixas`, () => {
    const { components } = inventory(manager).payload;
    const direct = components.filter((c) => c.direct);

    assert.deepEqual(direct.map((c) => c.name).sort(), ["@types/node", "axios", "is-odd", "react", "react-dom"]);
    const v = Object.fromEntries(direct.map((c) => [c.name, c.version]));
    assert.deepEqual(v, { axios: "1.7.2", react: "18.3.1", "react-dom": "18.3.1", "@types/node": "20.14.9", "is-odd": "3.0.1" });
    assert.ok(components.every((c) => c.ecosystem === "npm"));
  });

  test(`${manager}: quem trouxe cada transitiva (via)`, () => {
    const c = byName(inventory(manager).payload.components);

    assert.deepEqual(c.get("follow-redirects").via, ["axios"]);
    assert.deepEqual(c.get("scheduler").via, ["react-dom"]);
    assert.deepEqual(c.get("loose-envify").via, ["react"]);
    assert.deepEqual(c.get("js-tokens").via, ["react", "loose-envify"]);
    assert.equal(c.get("axios").direct, true);
    assert.deepEqual(c.get("axios").via, []);
  });

  test(`${manager}: loaded é verdadeiro no que roda e falso só nas ferramentas de build (devDependencies)`, () => {
    const c = byName(inventory(manager).payload.components);

    for (const name of ["axios", "react", "scheduler", "follow-redirects"]) assert.equal(c.get(name).loaded, true, name);
    for (const name of ["@types/node", "undici-types", "is-odd", "is-number"]) assert.equal(c.get(name).loaded, false, name);
    assert.deepEqual(c.get("undici-types").via, ["@types/node"]);
    assert.deepEqual(c.get("is-number").via, ["is-odd"]);
  });

  test(`${manager}: o payload tem o formato que o servidor espera`, () => {
    const { payload } = inventory(manager);

    assert.equal(payload.environment, "test");
    assert.match(payload.started_at, /^\d{4}-\d\d-\d\dT/);
    assert.equal(payload.lib.name, "skeleton-app-vision-report");
    assert.equal(typeof payload.os.name, "string");
    assert.ok(payload.os.name.length > 0);
    assert.deepEqual(payload.runtime.map((r) => r.name), ["Node.js", "React"]);
    assert.equal(payload.runtime[1].version, "18.3.1");
    for (const c of payload.components) {
      assert.deepEqual(Object.keys(c).sort(), ["direct", "ecosystem", "loaded", "name", "version", "via"]);
      assert.ok(c.via.length <= 20);
    }
  });
}

test("npm, pnpm 8, pnpm 9 e yarn 1 enxergam exatamente as mesmas dependências", () => {
  const reference = idsOf(inventory("npm").payload.components);
  assert.ok(reference.size >= 30);
  for (const manager of ["pnpm9", "pnpm8", "yarn1"]) {
    assert.deepEqual([...idsOf(inventory(manager).payload.components)].sort(), [...reference].sort(), manager);
  }
});

test("yarn 4: acha todas as entradas do registro que o lockfile tem (contagem independente)", () => {
  const text = readFileSync(join(fixtures, "yarn4/yarn.lock"), "utf8");
  const expected = new Set([...text.matchAll(/^ {2}resolution: "([^"]+)@npm:([^"]+)"/gm)].map((m) => `${m[1]}@${m[2]}`));
  assert.deepEqual([...idsOf(inventory("yarn4").payload.components)].sort(), [...expected].sort());
});

test("um lockfile que muda só nas versões transitivas não muda as diretas", () => {
  const a = inventory("npm").payload.components.filter((c) => c.direct);
  const b = inventory("yarn4").payload.components.filter((c) => c.direct);
  assert.deepEqual(a.map((c) => `${c.name}@${c.version}`), b.map((c) => `${c.name}@${c.version}`));
});

// ── grafo sintético: casos que os fixtures não cobrem ──

const graphOf = (edges, roots = {}) => {
  const nodes = new Map();
  const node = (name) => {
    const k = `${name}@1.0.0`;
    if (!nodes.has(k)) nodes.set(k, { name, version: "1.0.0", deps: new Set() });
    return k;
  };
  for (const [from, to] of edges) nodes.get(node(from)).deps.add(node(to));
  for (const r of Object.keys(roots)) node(r);
  return { nodes, resolveRoot: (name) => (nodes.has(`${name}@1.0.0`) ? `${name}@1.0.0` : undefined) };
};

test("caminho muito fundo é encurtado para o limite do servidor (começo e fim)", () => {
  const names = Array.from({ length: 40 }, (_, i) => `p${i}`);
  const edges = names.slice(1).map((n, i) => [names[i], n]);
  const { components } = toComponents(graphOf(edges, { p0: 1 }), { dependencies: { p0: "1.0.0" } });
  const last = components.find((c) => c.name === "p39");

  assert.equal(last.via.length, 20);
  assert.equal(last.via[0], "p0");
  assert.equal(last.via.at(-1), "p38");
});

test("mais de 5.000 componentes: envia 5.000, as diretas primeiro, e avisa", () => {
  const edges = Array.from({ length: 5100 }, (_, i) => ["root", `dep${i}`]);
  const { components, warnings } = toComponents(graphOf(edges, { root: 1 }), { dependencies: { root: "1.0.0" } });

  assert.equal(components.length, 5000);
  assert.equal(components[0].name, "root");
  assert.ok(warnings.some((w) => w.includes("5000")));
});

test("duas versões do mesmo pacote são dois componentes", () => {
  const nodes = new Map([
    ["a@1.0.0", { name: "a", version: "1.0.0", deps: new Set(["x@1.0.0"]) }],
    ["b@1.0.0", { name: "b", version: "1.0.0", deps: new Set(["x@2.0.0"]) }],
    ["x@1.0.0", { name: "x", version: "1.0.0", deps: new Set() }],
    ["x@2.0.0", { name: "x", version: "2.0.0", deps: new Set() }],
  ]);
  const graph = { nodes, resolveRoot: (n) => `${n}@1.0.0` };
  const { components } = toComponents(graph, { dependencies: { a: "1", b: "1" } });

  assert.deepEqual(components.filter((c) => c.name === "x").map((c) => c.version).sort(), ["1.0.0", "2.0.0"]);
});

test("devDependency que também é transitiva de uma de produção: direta e loaded", () => {
  const { components } = toComponents(graphOf([["app", "semver"]], { app: 1, semver: 1 }), {
    dependencies: { app: "1.0.0" },
    devDependencies: { semver: "1.0.0" },
  });
  const semver = components.find((c) => c.name === "semver");

  assert.equal(semver.direct, true);
  assert.deepEqual(semver.via, []);
  assert.equal(semver.loaded, true);
});

test("dependência do package.json que não está no lockfile vira aviso, sem quebrar", () => {
  const { components, warnings } = toComponents(graphOf([], { a: 1 }), { dependencies: { a: "1.0.0", fantasma: "^2.0.0" } });

  assert.deepEqual(components.map((c) => c.name), ["a"]);
  assert.ok(warnings.some((w) => w.includes("fantasma@^2.0.0")));
});

test("o próprio skeleton-app-vision-report (instalado por git/arquivo) não gera aviso", () => {
  const { components, warnings } = toComponents(graphOf([], { a: 1 }), {
    dependencies: { a: "1.0.0" },
    devDependencies: { "skeleton-app-vision-report": "git+ssh://git@github.com/skeleton-elixir/skeleton_app_vision.git#path:/libs/js" },
  });

  assert.deepEqual(components.map((c) => c.name), ["a"]);
  assert.deepEqual(warnings, []);
});

test("dependências por git/arquivo/workspace viram um aviso só, agrupado", () => {
  const { warnings } = toComponents(graphOf([], { a: 1 }), {
    dependencies: { a: "1.0.0", lib1: "github:user/repo", lib2: "file:../x", lib3: "workspace:*", lib4: "user/outro" },
  });

  assert.equal(warnings.length, 1);
  assert.match(warnings[0], /4 dependência\(s\) fora do registro npm.*lib1, lib2, lib3, lib4/);
});

// ── formatos não suportados e entradas ruins ──

test("lockfiles antigos dão uma mensagem clara em vez de resultado errado", () => {
  assert.throws(() => parseNpmLock(JSON.stringify({ lockfileVersion: 1, dependencies: {} })), /não suportado.*npm 7/);
  assert.throws(() => parsePnpmLock("lockfileVersion: 5.4\npackages: {}\n"), /não suportado.*pnpm 8 ou 9/);
});

test("lockfile corrompido levanta erro (o CLI transforma em aviso)", () => {
  const dir = mkdtempSync(join(tmpdir(), "av-"));
  writeFileSync(join(dir, "package.json"), '{"dependencies":{"a":"1"}}');
  writeFileSync(join(dir, "package-lock.json"), "{ isso não é json");
  assert.throws(() => buildInventory({ dir, environment: "test", nodeVersion: "20" }));
});

test("sem lockfile ou sem package.json: erro explicando o que fazer", () => {
  const dir = mkdtempSync(join(tmpdir(), "av-"));
  assert.throws(() => buildInventory({ dir, environment: "test", nodeVersion: "20" }), /package\.json/);
  writeFileSync(join(dir, "package.json"), "{}");
  assert.throws(() => buildInventory({ dir, environment: "test", nodeVersion: "20" }), /nenhum lockfile.*Rode a instalação/);
});

test("com mais de um lockfile, a ordem é pnpm, yarn, npm", () => {
  const dir = mkdtempSync(join(tmpdir(), "av-"));
  writeFileSync(join(dir, "package-lock.json"), "{}");
  assert.equal(findLockfile(dir)[0], "package-lock.json");
  writeFileSync(join(dir, "yarn.lock"), "");
  assert.equal(findLockfile(dir)[0], "yarn.lock");
  writeFileSync(join(dir, "pnpm-lock.yaml"), "");
  assert.equal(findLockfile(dir)[0], "pnpm-lock.yaml");
});

test("React Native e Expo entram no runtime", () => {
  const nodes = new Map([
    ["react-native@0.74.5", { name: "react-native", version: "0.74.5", deps: new Set() }],
    ["expo@51.0.28", { name: "expo", version: "51.0.28", deps: new Set() }],
    ["react@18.2.0", { name: "react", version: "18.2.0", deps: new Set() }],
  ]);
  const graph = { nodes, resolveRoot: (n) => [...nodes.keys()].find((k) => k.startsWith(`${n}@`)) };
  const { components } = toComponents(graph, { dependencies: { "react-native": "*", expo: "*", react: "*" } });

  return import("../skeleton-app-vision-report.mjs").then(({ runtimeInfo }) => {
    assert.deepEqual(runtimeInfo(components, "20.0.0"), [
      { name: "Node.js", version: "20.0.0" },
      { name: "React", version: "18.2.0" },
      { name: "React Native", version: "0.74.5" },
      { name: "Expo SDK", version: "51.0.28" },
    ]);
  });
});
