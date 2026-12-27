import { test } from "node:test";
import assert from "node:assert/strict";
import { parseYaml } from "../skeleton-app-vision-report.mjs";

test("mapas aninhados, chaves com aspas e valores", () => {
  const y = parseYaml(`
# comentário
lockfileVersion: '9.0'
importers:

  .:
    dependencies:
      '@types/node':
        specifier: 20.14.9
        version: 20.14.9
      react-dom:
        version: 18.3.1(react@18.3.1)
`);
  assert.equal(y.lockfileVersion, "9.0");
  assert.equal(y.importers["."].dependencies["@types/node"].version, "20.14.9");
  assert.equal(y.importers["."].dependencies["react-dom"].version, "18.3.1(react@18.3.1)");
});

test("chaves com dois-pontos entre aspas (yarn berry) e valores com aspas duplas", () => {
  const y = parseYaml(`
"call-bind@npm:^1.0.1, call-bind@npm:^1.0.2":
  version: 1.0.2
  dependencies:
    es-errors: "npm:^1.3.0"
`);
  const [k] = Object.keys(y);
  assert.equal(k, "call-bind@npm:^1.0.1, call-bind@npm:^1.0.2");
  assert.equal(y[k].dependencies["es-errors"], "npm:^1.3.0");
});

test("{} vira mapa vazio e fluxo { ... } é ignorado sem quebrar", () => {
  const y = parseYaml(`
snapshots:
  asynckit@0.4.0: {}
  axios@1.7.2:
    resolution: {integrity: sha512-abc}
    dependencies:
      follow-redirects: 1.16.3
`);
  assert.deepEqual(y.snapshots["asynckit@0.4.0"], {});
  assert.equal(y.snapshots["axios@1.7.2"].dependencies["follow-redirects"], "1.16.3");
});

test("listas de textos", () => {
  const y = parseYaml(`
axios@1.7.2:
  transitivePeerDependencies:
    - debug
    - other
  dependencies:
    a: 1.0.0
`);
  assert.deepEqual(y["axios@1.7.2"].transitivePeerDependencies, ["debug", "other"]);
  assert.equal(y["axios@1.7.2"].dependencies.a, "1.0.0");
});

test("entrada malformada não levanta", () => {
  assert.doesNotThrow(() => parseYaml("\t\t:::\n- - -\nkey\n  : x\n'abc\n"));
  assert.deepEqual(parseYaml(""), {});
});
