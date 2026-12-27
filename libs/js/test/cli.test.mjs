import { test, after } from "node:test";
import assert from "node:assert/strict";
import { createServer as httpServer } from "node:http";
import { createServer as tcpServer } from "node:net";
import { mkdtempSync, writeFileSync, mkdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { run, parseArgs } from "../skeleton-app-vision-report.mjs";

const FIXTURE = new URL("./fixtures/npm", import.meta.url).pathname;
const RETRY = { retryDelayMs: 10 };

const capture = () => {
  const out = [];
  const err = [];
  return { out, err, io: { out: (m) => out.push(m), err: (m) => err.push(m) } };
};

// Servidor HTTP de teste: guarda as requisições e responde o que o teste mandar.
const servers = [];
async function fakeServer(handler) {
  const requests = [];
  const server = httpServer((req, res) => {
    let body = "";
    req.on("data", (c) => (body += c));
    req.on("end", () => {
      const record = { method: req.method, url: req.url, headers: req.headers, body: body ? JSON.parse(body) : null };
      requests.push(record);
      handler(record, res, requests.length);
    });
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  servers.push(server);
  return { url: `http://127.0.0.1:${server.address().port}`, requests, server };
}
after(() => servers.forEach((s) => s.close?.()));

const created = (res) => {
  res.writeHead(201, { "content-type": "application/json" });
  res.end(JSON.stringify({ status: "new", environment: "production", fingerprint: "a".repeat(64) }));
};

const go = async (args, env = {}, deps = RETRY) => {
  const c = capture();
  const code = await run(args, env, c.io, deps);
  return { code, out: c.out.join("\n"), err: c.err.join("\n") };
};

// ───────────── envio de verdade ─────────────

test("envia o inventário com o token, o ambiente e o formato do servidor", async () => {
  const srv = await fakeServer((_req, res) => created(res));
  const { code, out } = await go([FIXTURE, "--url", srv.url, "--env", "staging"], { SKELETON_APP_VISION_TOKEN: "avt_abc" });

  assert.equal(code, 0);
  assert.match(out, /inventário enviado \(new, 32 componentes, ambiente production, package-lock\.json\)/);
  const [req] = srv.requests;
  assert.equal(req.method, "POST");
  assert.equal(req.url, "/api/ingest");
  assert.equal(req.headers.authorization, "Bearer avt_abc");
  assert.equal(req.body.environment, "staging");
  assert.equal(req.body.components.length, 32);
  assert.ok(req.body.components.find((c) => c.name === "axios" && c.direct && c.loaded));
});

test("o ambiente vem de --env, depois de SKELETON_APP_VISION_ENV, e o padrão é production", async () => {
  const srv = await fakeServer((_r, res) => created(res));
  const run1 = (args, env) => go([FIXTURE, "--url", srv.url, ...args], { SKELETON_APP_VISION_TOKEN: "avt_x", ...env });

  await run1([], {});
  await run1([], { SKELETON_APP_VISION_ENV: "qa" });
  await run1(["--env", "staging"], { SKELETON_APP_VISION_ENV: "qa" });
  await run1(["--env=  DEV "], {});

  assert.deepEqual(srv.requests.map((r) => r.body.environment), ["production", "qa", "staging", "dev"]);
});

test("--dry-run só imprime o inventário: não precisa de token nem de rede", async () => {
  const { code, out } = await go([FIXTURE, "--dry-run", "--url", "http://127.0.0.1:1"], {});

  assert.equal(code, 0);
  const payload = JSON.parse(out);
  assert.equal(payload.components.length, 32);
  assert.equal(payload.lib.name, "skeleton-app-vision-report");
});

test("--help", async () => {
  const { code, out } = await go(["--help"]);
  assert.equal(code, 0);
  assert.match(out, /Uso:/);
  assert.match(out, /o seu build não falha/);
});

test("parseArgs: valores com espaço ou =, e pasta posicional", () => {
  const { dir, flags } = parseArgs(["./meu-app", "--env=staging", "--timeout", "500", "--strict", "--token", "avt_x"]);
  assert.equal(dir, "./meu-app");
  assert.deepEqual(flags, { env: "staging", timeout: "500", strict: true, token: "avt_x" });
});

test("uma falha de 503 seguida de sucesso: tenta de novo e envia", async () => {
  const srv = await fakeServer((_r, res, n) => (n === 1 ? (res.writeHead(503), res.end("fora")) : created(res)));
  const { code, out } = await go([FIXTURE, "--url", srv.url], { SKELETON_APP_VISION_TOKEN: "avt_x" });

  assert.equal(code, 0);
  assert.match(out, /inventário enviado/);
  assert.equal(srv.requests.length, 2);
});

// ───────────── a regra: o skeleton-app-vision fora do ar NÃO quebra o build ─────────────

const SEGUINDO = /Seguindo sem enviar/;

test("servidor fora do ar (porta fechada): avisa e sai com 0", async () => {
  const { code, err } = await go([FIXTURE, "--url", "http://127.0.0.1:1"], { SKELETON_APP_VISION_TOKEN: "avt_x" });
  assert.equal(code, 0);
  assert.match(err, /não consegui enviar/);
  assert.match(err, SEGUINDO);
});

test("DNS que não existe", async () => {
  const { code, err } = await go([FIXTURE, "--url", "http://servidor-que-nao-existe.invalid"], { SKELETON_APP_VISION_TOKEN: "avt_x" });
  assert.equal(code, 0);
  assert.match(err, SEGUINDO);
});

test("conexão aceita e nunca respondida: o timeout corta e o build segue", async () => {
  const hang = tcpServer(() => {}); // aceita e fica calado
  await new Promise((r) => hang.listen(0, "127.0.0.1", r));
  servers.push(hang);

  const started = Date.now();
  const { code, err } = await go([FIXTURE, "--url", `http://127.0.0.1:${hang.address().port}`, "--timeout", "200"], { SKELETON_APP_VISION_TOKEN: "avt_x" });

  assert.equal(code, 0);
  assert.match(err, /tempo esgotado/);
  assert.ok(Date.now() - started < 3000, `demorou ${Date.now() - started}ms`);
});

test("token recusado (401) diz o que conferir", async () => {
  const srv = await fakeServer((_r, res) => (res.writeHead(401, { "content-type": "application/json" }), res.end('{"error":"unauthorized"}')));
  const { code, err } = await go([FIXTURE, "--url", srv.url], { SKELETON_APP_VISION_TOKEN: "avt_errado" });

  assert.equal(code, 0);
  assert.match(err, /token recusado \(401\).*SKELETON_APP_VISION_TOKEN/);
  assert.match(err, SEGUINDO);
  assert.equal(srv.requests.length, 1, "401 não deve ser repetido");
});

test("422: mostra o motivo que o servidor deu", async () => {
  const srv = await fakeServer((_r, res) => (res.writeHead(422, { "content-type": "application/json" }), res.end('{"errors":{"environment":["inválido"]}}')));
  const { code, err } = await go([FIXTURE, "--url", srv.url], { SKELETON_APP_VISION_TOKEN: "avt_x" });

  assert.equal(code, 0);
  assert.match(err, /422.*environment.*inválido/);
});

test("500 duas vezes", async () => {
  const srv = await fakeServer((_r, res) => (res.writeHead(500), res.end("<html>erro</html>")));
  const { code, err } = await go([FIXTURE, "--url", srv.url], { SKELETON_APP_VISION_TOKEN: "avt_x" });

  assert.equal(code, 0);
  assert.match(err, /HTTP 500/);
  assert.equal(srv.requests.length, 2);
});

test("200 com HTML de proxy no lugar do JSON conta como falha", async () => {
  const srv = await fakeServer((_r, res) => (res.writeHead(200, { "content-type": "text/html" }), res.end("<html>Bad Gateway</html>")));
  const { code, err, out } = await go([FIXTURE, "--url", srv.url], { SKELETON_APP_VISION_TOKEN: "avt_x" });

  assert.equal(code, 0);
  assert.match(err, SEGUINDO);
  assert.doesNotMatch(out, /enviado/);
});

test("200 com JSON sem o fingerprint também não conta como sucesso", async () => {
  const srv = await fakeServer((_r, res) => (res.writeHead(200, { "content-type": "application/json" }), res.end('{"ok":true}')));
  const { code, out } = await go([FIXTURE, "--url", srv.url], { SKELETON_APP_VISION_TOKEN: "avt_x" });

  assert.equal(code, 0);
  assert.doesNotMatch(out, /enviado/);
});

test("sem token: avisa e sai com 0", async () => {
  const { code, err } = await go([FIXTURE], {});
  assert.equal(code, 0);
  assert.match(err, /sem token.*SKELETON_APP_VISION_TOKEN/);
});

test("sem lockfile, pasta que não existe, lockfile corrompido: tudo vira aviso", async () => {
  const empty = mkdtempSync(join(tmpdir(), "av-"));
  writeFileSync(join(empty, "package.json"), '{"dependencies":{"a":"1"}}');
  const broken = mkdtempSync(join(tmpdir(), "av-"));
  writeFileSync(join(broken, "package.json"), '{"dependencies":{"a":"1"}}');
  writeFileSync(join(broken, "pnpm-lock.yaml"), "\0\0 isso não é yaml\n::\n");

  for (const dir of [empty, join(tmpdir(), "nao-existe-av"), broken]) {
    const { code, err } = await go([dir], { SKELETON_APP_VISION_TOKEN: "avt_x" });
    assert.equal(code, 0, dir);
    assert.match(err, SEGUINDO, dir);
  }
});

test("--strict: as mesmas falhas passam a quebrar (código 1), para quem quiser", async () => {
  const closed = await go([FIXTURE, "--url", "http://127.0.0.1:1", "--strict"], { SKELETON_APP_VISION_TOKEN: "avt_x" });
  const noToken = await go([FIXTURE, "--strict"], {});
  const noDir = await go([join(tmpdir(), "nao-existe-av"), "--strict"], { SKELETON_APP_VISION_TOKEN: "avt_x" });

  for (const r of [closed, noToken, noDir]) {
    assert.equal(r.code, 1);
    assert.doesNotMatch(r.err, SEGUINDO);
  }
});

test("--strict não atrapalha quando funciona", async () => {
  const srv = await fakeServer((_r, res) => created(res));
  const { code } = await go([FIXTURE, "--url", srv.url, "--strict"], { SKELETON_APP_VISION_TOKEN: "avt_x" });
  assert.equal(code, 0);
});

test("run nunca levanta, mesmo com argumentos absurdos e um fetch que explode", async () => {
  const boom = async () => { throw new Error("explodiu"); };
  const r1 = await go([FIXTURE, "--url", "http://127.0.0.1:1"], { SKELETON_APP_VISION_TOKEN: "avt_x" }, { fetchImpl: boom, retryDelayMs: 1 });
  const r2 = await go(["--timeout", "abc", "--env", "", "--lockfile", "/nada"], { SKELETON_APP_VISION_TOKEN: "avt_x" });
  const r3 = await go([""], null === 1 ? {} : { SKELETON_APP_VISION_TOKEN: "avt_x" });

  for (const r of [r1, r2, r3]) assert.equal(r.code, 0);
  assert.match(r1.err, /explodiu/);
});

test("o comando de verdade (processo separado): servidor fora do ar não derruba o build", async () => {
  const { spawnSync } = await import("node:child_process");
  const script = new URL("../skeleton-app-vision-report.mjs", import.meta.url).pathname;
  const started = Date.now();
  const r = spawnSync(process.execPath, [script, FIXTURE, "--url", "http://127.0.0.1:1"], {
    env: { PATH: process.env.PATH, SKELETON_APP_VISION_TOKEN: "avt_x" },
    encoding: "utf8",
  });

  assert.equal(r.status, 0);
  assert.match(r.stderr, /Seguindo sem enviar/);
  assert.ok(Date.now() - started < 10_000);
});

mkdirSync; // (import usado em outros cenários)

test("commit do build: variável do CI vence, e vai no inventário", async () => {
  const { detectGitSha } = await import("../skeleton-app-vision-report.mjs");
  const never = () => { throw new Error("não devia chamar o git"); };

  assert.equal(detectGitSha(FIXTURE, { GITHUB_SHA: " abc1234def " }, never), "abc1234def");
  assert.equal(detectGitSha(FIXTURE, { SKELETON_APP_VISION_GIT_SHA: "1111111", GITHUB_SHA: "2222222" }, never), "1111111");

  const { code, out } = await go([FIXTURE, "--dry-run"], { GITHUB_SHA: "0123456789abcdef" });
  assert.equal(code, 0);
  assert.equal(JSON.parse(out).git_sha, "0123456789abcdef");
});

test("commit do build: sem variável usa git rev-parse; sem git, segue sem commit", async () => {
  const { detectGitSha } = await import("../skeleton-app-vision-report.mjs");

  assert.equal(detectGitSha(FIXTURE, {}, () => "fedcba9876543210\n"), "fedcba9876543210");
  assert.equal(detectGitSha(FIXTURE, {}, () => { throw new Error("not a git repository"); }), null);

  const { code, out } = await go([FIXTURE, "--dry-run"], {}, { git: () => { throw new Error("sem git"); } });
  assert.equal(code, 0);
  assert.equal("git_sha" in JSON.parse(out), false);
});
