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
  test(`${manager}: direct dependencies and pinned versions`, () => {
    const { components } = inventory(manager).payload;
    const direct = components.filter((c) => c.direct);

    assert.deepEqual(direct.map((c) => c.name).sort(), ["@types/node", "axios", "is-odd", "react", "react-dom"]);
    const v = Object.fromEntries(direct.map((c) => [c.name, c.version]));
    assert.deepEqual(v, { axios: "1.7.2", react: "18.3.1", "react-dom": "18.3.1", "@types/node": "20.14.9", "is-odd": "3.0.1" });
    assert.ok(components.every((c) => c.ecosystem === "npm"));
  });

  test(`${manager}: who brought in each transitive one (via)`, () => {
    const c = byName(inventory(manager).payload.components);

    assert.deepEqual(c.get("follow-redirects").via, ["axios"]);
    assert.deepEqual(c.get("scheduler").via, ["react-dom"]);
    assert.deepEqual(c.get("loose-envify").via, ["react"]);
    assert.deepEqual(c.get("js-tokens").via, ["react", "loose-envify"]);
    assert.equal(c.get("axios").direct, true);
    assert.deepEqual(c.get("axios").via, []);
  });

  test(`${manager}: loaded is true for what runs and false only for build tools (devDependencies)`, () => {
    const c = byName(inventory(manager).payload.components);

    for (const name of ["axios", "react", "scheduler", "follow-redirects"]) assert.equal(c.get(name).loaded, true, name);
    for (const name of ["@types/node", "undici-types", "is-odd", "is-number"]) assert.equal(c.get(name).loaded, false, name);
    assert.deepEqual(c.get("undici-types").via, ["@types/node"]);
    assert.deepEqual(c.get("is-number").via, ["is-odd"]);
  });

  test(`${manager}: the payload has the shape the server expects`, () => {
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

test("npm, pnpm 8, pnpm 9 and yarn 1 see exactly the same dependencies", () => {
  const reference = idsOf(inventory("npm").payload.components);
  assert.ok(reference.size >= 30);
  for (const manager of ["pnpm9", "pnpm8", "yarn1"]) {
    assert.deepEqual([...idsOf(inventory(manager).payload.components)].sort(), [...reference].sort(), manager);
  }
});

test("yarn 4: finds every registry entry the lockfile has (independent count)", () => {
  const text = readFileSync(join(fixtures, "yarn4/yarn.lock"), "utf8");
  const expected = new Set([...text.matchAll(/^ {2}resolution: "([^"]+)@npm:([^"]+)"/gm)].map((m) => `${m[1]}@${m[2]}`));
  assert.deepEqual([...idsOf(inventory("yarn4").payload.components)].sort(), [...expected].sort());
});

test("a lockfile that differs only in transitive versions does not change the direct ones", () => {
  const a = inventory("npm").payload.components.filter((c) => c.direct);
  const b = inventory("yarn4").payload.components.filter((c) => c.direct);
  assert.deepEqual(a.map((c) => `${c.name}@${c.version}`), b.map((c) => `${c.name}@${c.version}`));
});

// ── synthetic graph: cases the fixtures do not cover ──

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

test("a very deep path is shortened to the server limit (start and end)", () => {
  const names = Array.from({ length: 40 }, (_, i) => `p${i}`);
  const edges = names.slice(1).map((n, i) => [names[i], n]);
  const { components } = toComponents(graphOf(edges, { p0: 1 }), { dependencies: { p0: "1.0.0" } });
  const last = components.find((c) => c.name === "p39");

  assert.equal(last.via.length, 20);
  assert.equal(last.via[0], "p0");
  assert.equal(last.via.at(-1), "p38");
});

test("more than 5,000 components: sends 5,000, direct ones first, and warns", () => {
  const edges = Array.from({ length: 5100 }, (_, i) => ["root", `dep${i}`]);
  const { components, warnings } = toComponents(graphOf(edges, { root: 1 }), { dependencies: { root: "1.0.0" } });

  assert.equal(components.length, 5000);
  assert.equal(components[0].name, "root");
  assert.ok(warnings.some((w) => w.includes("5000")));
});

test("two versions of the same package are two components", () => {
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

test("a devDependency that is also transitive of a production one: direct and loaded", () => {
  const { components } = toComponents(graphOf([["app", "semver"]], { app: 1, semver: 1 }), {
    dependencies: { app: "1.0.0" },
    devDependencies: { semver: "1.0.0" },
  });
  const semver = components.find((c) => c.name === "semver");

  assert.equal(semver.direct, true);
  assert.deepEqual(semver.via, []);
  assert.equal(semver.loaded, true);
});

test("a package.json dependency missing from the lockfile becomes a warning, without breaking", () => {
  const { components, warnings } = toComponents(graphOf([], { a: 1 }), { dependencies: { a: "1.0.0", ghost: "^2.0.0" } });

  assert.deepEqual(components.map((c) => c.name), ["a"]);
  assert.ok(warnings.some((w) => w.includes("ghost@^2.0.0")));
});

test("skeleton-app-vision-report itself (installed from git/file) raises no warning", () => {
  const { components, warnings } = toComponents(graphOf([], { a: 1 }), {
    dependencies: { a: "1.0.0" },
    devDependencies: { "skeleton-app-vision-report": "git+ssh://git@github.com/skeleton-elixir/skeleton_app_vision.git#path:/libs/js" },
  });

  assert.deepEqual(components.map((c) => c.name), ["a"]);
  assert.deepEqual(warnings, []);
});

test("git/file/workspace dependencies become a single grouped warning", () => {
  const { warnings } = toComponents(graphOf([], { a: 1 }), {
    dependencies: { a: "1.0.0", lib1: "github:user/repo", lib2: "file:../x", lib3: "workspace:*", lib4: "user/other" },
  });

  assert.equal(warnings.length, 1);
  assert.match(warnings[0], /4 dependency\(ies\) outside the npm registry.*lib1, lib2, lib3, lib4/);
});

// ── unsupported formats and bad input ──

test("old lockfiles give a clear message instead of a wrong result", () => {
  assert.throws(() => parseNpmLock(JSON.stringify({ lockfileVersion: 1, dependencies: {} })), /not supported.*npm 7/);
  assert.throws(() => parsePnpmLock("lockfileVersion: 5.4\npackages: {}\n"), /not supported.*pnpm 8 or 9/);
});

test("a corrupted lockfile throws (the CLI turns it into a warning)", () => {
  const dir = mkdtempSync(join(tmpdir(), "av-"));
  writeFileSync(join(dir, "package.json"), '{"dependencies":{"a":"1"}}');
  writeFileSync(join(dir, "package-lock.json"), "{ this is not json");
  assert.throws(() => buildInventory({ dir, environment: "test", nodeVersion: "20" }));
});

test("no lockfile or no package.json: an error explaining what to do", () => {
  const dir = mkdtempSync(join(tmpdir(), "av-"));
  assert.throws(() => buildInventory({ dir, environment: "test", nodeVersion: "20" }), /package\.json/);
  writeFileSync(join(dir, "package.json"), "{}");
  assert.throws(() => buildInventory({ dir, environment: "test", nodeVersion: "20" }), /no lockfile.*Run the install/);
});

test("with more than one lockfile, the order is pnpm, yarn, npm", () => {
  const dir = mkdtempSync(join(tmpdir(), "av-"));
  writeFileSync(join(dir, "package-lock.json"), "{}");
  assert.equal(findLockfile(dir)[0], "package-lock.json");
  writeFileSync(join(dir, "yarn.lock"), "");
  assert.equal(findLockfile(dir)[0], "yarn.lock");
  writeFileSync(join(dir, "pnpm-lock.yaml"), "");
  assert.equal(findLockfile(dir)[0], "pnpm-lock.yaml");
});

test("React Native and Expo show up in the runtime", () => {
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
