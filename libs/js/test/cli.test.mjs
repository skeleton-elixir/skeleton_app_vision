import { test, after } from "node:test";
import assert from "node:assert/strict";
import { createServer as httpServer } from "node:http";
import { createServer as tcpServer } from "node:net";
import { mkdtempSync, writeFileSync } from "node:fs";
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

// Test HTTP server: records requests and answers whatever the test says.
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

// ───────────── real sending ─────────────

test("sends the inventory with the token, the environment and the server's shape", async () => {
  const srv = await fakeServer((_req, res) => created(res));
  const { code, out } = await go([FIXTURE, "--url", srv.url, "--env", "staging"], { SKELETON_APP_VISION_TOKEN: "avt_abc" });

  assert.equal(code, 0);
  assert.match(out, /inventory sent \(new, 32 components, environment production, package-lock\.json\)/);
  const [req] = srv.requests;
  assert.equal(req.method, "POST");
  assert.equal(req.url, "/api/ingest");
  assert.equal(req.headers.authorization, "Bearer avt_abc");
  assert.equal(req.body.environment, "staging");
  assert.equal(req.body.components.length, 32);
  assert.ok(req.body.components.find((c) => c.name === "axios" && c.direct && c.loaded));
});

test("the environment comes from --env, then SKELETON_APP_VISION_ENV, and defaults to production", async () => {
  const srv = await fakeServer((_r, res) => created(res));
  const run1 = (args, env) => go([FIXTURE, "--url", srv.url, ...args], { SKELETON_APP_VISION_TOKEN: "avt_x", ...env });

  await run1([], {});
  await run1([], { SKELETON_APP_VISION_ENV: "qa" });
  await run1(["--env", "staging"], { SKELETON_APP_VISION_ENV: "qa" });
  await run1(["--env=  DEV "], {});

  assert.deepEqual(srv.requests.map((r) => r.body.environment), ["production", "qa", "staging", "dev"]);
});

test("--dry-run only prints the inventory: needs no token or network", async () => {
  const { code, out } = await go([FIXTURE, "--dry-run", "--url", "http://127.0.0.1:1"], {});

  assert.equal(code, 0);
  const payload = JSON.parse(out);
  assert.equal(payload.components.length, 32);
  assert.equal(payload.lib.name, "skeleton-app-vision-report");
});

test("--help", async () => {
  const { code, out } = await go(["--help"]);
  assert.equal(code, 0);
  assert.match(out, /Usage:/);
  assert.match(out, /your build does not fail/);
});

test("parseArgs: values with space or =, and positional folder", () => {
  const { dir, flags } = parseArgs(["./my-app", "--env=staging", "--timeout", "500", "--strict", "--token", "avt_x"]);
  assert.equal(dir, "./my-app");
  assert.deepEqual(flags, { env: "staging", timeout: "500", strict: true, token: "avt_x" });
});

test("a 503 followed by success: retries and sends", async () => {
  const srv = await fakeServer((_r, res, n) => (n === 1 ? (res.writeHead(503), res.end("down")) : created(res)));
  const { code, out } = await go([FIXTURE, "--url", srv.url], { SKELETON_APP_VISION_TOKEN: "avt_x" });

  assert.equal(code, 0);
  assert.match(out, /inventory sent/);
  assert.equal(srv.requests.length, 2);
});

// ───────────── the rule: skeleton-app-vision being down does NOT break the build ─────────────

const CONTINUING = /Continuing without sending/;

test("server down (closed port): warns and exits with 0", async () => {
  const { code, err } = await go([FIXTURE, "--url", "http://127.0.0.1:1"], { SKELETON_APP_VISION_TOKEN: "avt_x" });
  assert.equal(code, 0);
  assert.match(err, /could not send/);
  assert.match(err, CONTINUING);
});

test("nonexistent DNS", async () => {
  const { code, err } = await go([FIXTURE, "--url", "http://no-such-server.invalid"], { SKELETON_APP_VISION_TOKEN: "avt_x" });
  assert.equal(code, 0);
  assert.match(err, CONTINUING);
});

test("connection accepted and never answered: the timeout cuts it and the build goes on", async () => {
  const hang = tcpServer(() => {}); // accepts and stays silent
  await new Promise((r) => hang.listen(0, "127.0.0.1", r));
  servers.push(hang);

  const started = Date.now();
  const { code, err } = await go([FIXTURE, "--url", `http://127.0.0.1:${hang.address().port}`, "--timeout", "200"], { SKELETON_APP_VISION_TOKEN: "avt_x" });

  assert.equal(code, 0);
  assert.match(err, /timed out/);
  assert.ok(Date.now() - started < 3000, `took ${Date.now() - started}ms`);
});

test("rejected token (401) says what to check", async () => {
  const srv = await fakeServer((_r, res) => (res.writeHead(401, { "content-type": "application/json" }), res.end('{"error":"unauthorized"}')));
  const { code, err } = await go([FIXTURE, "--url", srv.url], { SKELETON_APP_VISION_TOKEN: "avt_wrong" });

  assert.equal(code, 0);
  assert.match(err, /token rejected \(401\).*SKELETON_APP_VISION_TOKEN/);
  assert.match(err, CONTINUING);
  assert.equal(srv.requests.length, 1, "401 must not be retried");
});

test("422: shows the reason the server gave", async () => {
  const srv = await fakeServer((_r, res) => (res.writeHead(422, { "content-type": "application/json" }), res.end('{"errors":{"environment":["invalid"]}}')));
  const { code, err } = await go([FIXTURE, "--url", srv.url], { SKELETON_APP_VISION_TOKEN: "avt_x" });

  assert.equal(code, 0);
  assert.match(err, /422.*environment.*invalid/);
});

test("500 twice", async () => {
  const srv = await fakeServer((_r, res) => (res.writeHead(500), res.end("<html>error</html>")));
  const { code, err } = await go([FIXTURE, "--url", srv.url], { SKELETON_APP_VISION_TOKEN: "avt_x" });

  assert.equal(code, 0);
  assert.match(err, /HTTP 500/);
  assert.equal(srv.requests.length, 2);
});

test("200 with proxy HTML instead of JSON counts as a failure", async () => {
  const srv = await fakeServer((_r, res) => (res.writeHead(200, { "content-type": "text/html" }), res.end("<html>Bad Gateway</html>")));
  const { code, err, out } = await go([FIXTURE, "--url", srv.url], { SKELETON_APP_VISION_TOKEN: "avt_x" });

  assert.equal(code, 0);
  assert.match(err, CONTINUING);
  assert.doesNotMatch(out, /sent \(/);
});

test("200 with JSON lacking the fingerprint is not a success either", async () => {
  const srv = await fakeServer((_r, res) => (res.writeHead(200, { "content-type": "application/json" }), res.end('{"ok":true}')));
  const { code, out } = await go([FIXTURE, "--url", srv.url], { SKELETON_APP_VISION_TOKEN: "avt_x" });

  assert.equal(code, 0);
  assert.doesNotMatch(out, /sent \(/);
});

test("no token: warns and exits with 0", async () => {
  const { code, err } = await go([FIXTURE], {});
  assert.equal(code, 0);
  assert.match(err, /no token.*SKELETON_APP_VISION_TOKEN/);
});

test("no lockfile, missing folder, corrupted lockfile: all become warnings", async () => {
  const empty = mkdtempSync(join(tmpdir(), "av-"));
  writeFileSync(join(empty, "package.json"), '{"dependencies":{"a":"1"}}');
  const broken = mkdtempSync(join(tmpdir(), "av-"));
  writeFileSync(join(broken, "package.json"), '{"dependencies":{"a":"1"}}');
  writeFileSync(join(broken, "pnpm-lock.yaml"), "\0\0 this is not yaml\n::\n");

  for (const dir of [empty, join(tmpdir(), "no-such-av"), broken]) {
    const { code, err } = await go([dir], { SKELETON_APP_VISION_TOKEN: "avt_x" });
    assert.equal(code, 0, dir);
    assert.match(err, CONTINUING, dir);
  }
});

test("--strict: the same failures now break (code 1), for those who want it", async () => {
  const closed = await go([FIXTURE, "--url", "http://127.0.0.1:1", "--strict"], { SKELETON_APP_VISION_TOKEN: "avt_x" });
  const noToken = await go([FIXTURE, "--strict"], {});
  const noDir = await go([join(tmpdir(), "no-such-av"), "--strict"], { SKELETON_APP_VISION_TOKEN: "avt_x" });

  for (const r of [closed, noToken, noDir]) {
    assert.equal(r.code, 1);
    assert.doesNotMatch(r.err, CONTINUING);
  }
});

test("--strict does not get in the way when it works", async () => {
  const srv = await fakeServer((_r, res) => created(res));
  const { code } = await go([FIXTURE, "--url", srv.url, "--strict"], { SKELETON_APP_VISION_TOKEN: "avt_x" });
  assert.equal(code, 0);
});

test("run never throws, even with absurd arguments and a fetch that blows up", async () => {
  const boom = async () => { throw new Error("blew up"); };
  const r1 = await go([FIXTURE, "--url", "http://127.0.0.1:1"], { SKELETON_APP_VISION_TOKEN: "avt_x" }, { fetchImpl: boom, retryDelayMs: 1 });
  const r2 = await go(["--timeout", "abc", "--env", "", "--lockfile", "/nothing"], { SKELETON_APP_VISION_TOKEN: "avt_x" });
  const r3 = await go([""], null === 1 ? {} : { SKELETON_APP_VISION_TOKEN: "avt_x" });

  for (const r of [r1, r2, r3]) assert.equal(r.code, 0);
  assert.match(r1.err, /blew up/);
});

test("the real command (separate process): server down does not break the build", async () => {
  const { spawnSync } = await import("node:child_process");
  const script = new URL("../skeleton-app-vision-report.mjs", import.meta.url).pathname;
  const started = Date.now();
  const r = spawnSync(process.execPath, [script, FIXTURE, "--url", "http://127.0.0.1:1"], {
    env: { PATH: process.env.PATH, SKELETON_APP_VISION_TOKEN: "avt_x" },
    encoding: "utf8",
  });

  assert.equal(r.status, 0);
  assert.match(r.stderr, /Continuing without sending/);
  assert.ok(Date.now() - started < 10_000);
});

test("build commit: the CI variable wins and goes into the inventory", async () => {
  const { detectGitSha } = await import("../skeleton-app-vision-report.mjs");
  const never = () => { throw new Error("git should not be called"); };

  assert.equal(detectGitSha(FIXTURE, { GITHUB_SHA: " abc1234def " }, never), "abc1234def");
  assert.equal(detectGitSha(FIXTURE, { SKELETON_APP_VISION_GIT_SHA: "1111111", GITHUB_SHA: "2222222" }, never), "1111111");

  const { code, out } = await go([FIXTURE, "--dry-run"], { GITHUB_SHA: "0123456789abcdef" });
  assert.equal(code, 0);
  assert.equal(JSON.parse(out).git_sha, "0123456789abcdef");
});

test("build commit: without a variable uses git rev-parse; without git, goes on without a commit", async () => {
  const { detectGitSha } = await import("../skeleton-app-vision-report.mjs");

  assert.equal(detectGitSha(FIXTURE, {}, () => "fedcba9876543210\n"), "fedcba9876543210");
  assert.equal(detectGitSha(FIXTURE, {}, () => { throw new Error("not a git repository"); }), null);

  const { code, out } = await go([FIXTURE, "--dry-run"], {}, { git: () => { throw new Error("no git"); } });
  assert.equal(code, 0);
  assert.equal("git_sha" in JSON.parse(out), false);
});
