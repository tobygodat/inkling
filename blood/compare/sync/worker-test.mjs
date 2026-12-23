#!/usr/bin/env node
// Runs `blood/sync` (via `target/sync-driver` in `worker_bridge` mode) against BOTH real local
// Cloudflare Workers (`server/` JS/TS and `blood/server/` Blood+Wasm) under real `workerd`
// (Miniflare): OAuth with PKCE S256, token refresh, sign-out, two-device documents (create,
// conflict, delete), books/images/covers/positions/highlights, save_url + incoming import/settle,
// Readwise connect/disconnect, and feeds follow/list/unfollow with fakes for outside services.
// Never touches the deployed Worker or real network.

import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import readline from "node:readline";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, "../../..");
const targetDir = path.join(__dirname, "target");
const driverBin = path.join(targetDir, "sync-driver");

const mfPkgPath = fs.existsSync(path.join(repoRoot, "server/node_modules/miniflare"))
  ? path.join(repoRoot, "server/package.json")
  : path.join(targetDir, "mf-deps/package.json");
const serverRequire = createRequire(mfPkgPath);
const { Miniflare, Response: MfResponse } = serverRequire("miniflare");

const ORIGIN = "http://localhost";
const GOOGLE_CLIENT_ID = "test-client.apps.googleusercontent.com";
const GOOGLE_CLIENT_SECRET = "test-secret";
const READWISE_TOKEN = "rw-local-test-token";
const FEED_URL = "https://shore.example/rss.xml";

const RSS_FEED = `<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0">
  <channel>
    <title>The Shore &amp; Flats</title>
    <link>https://shore.example/</link>
    <item>
      <guid>shore-1</guid>
      <title>Morning on the Marsh</title>
      <link>https://shore.example/marsh</link>
      <description>The tide rose steadily across the salt marsh while curlews called along the channel.</description>
    </item>
  </channel>
</rss>`;

const b64url = (buf) => Buffer.from(buf).toString("base64url");

function extractCookies(resp) {
  const list = typeof resp.headers.getSetCookie === "function"
    ? resp.headers.getSetCookie()
    : [resp.headers.get("set-cookie")].filter(Boolean);
  return list.map((c) => c.split(";")[0]).join("; ");
}

function bundleWorkers() {
  fs.mkdirSync(targetDir, { recursive: true });
  assert.ok(fs.existsSync(driverBin), `Missing ${driverBin}; run blood/compare/sync/build.sh first`);

  // 1. Bundle TS/JS Worker (`server/src/index.ts`)
  const jsWorkerOut = path.join(targetDir, "js-worker.mjs");
  let jsEntry = path.join(repoRoot, "server/src/index.ts");
  let jsCwd = path.join(repoRoot, "server");
  if (!fs.existsSync(path.join(repoRoot, "server/node_modules"))) {
    const jsStage = path.join(targetDir, "mf-deps/src");
    fs.rmSync(jsStage, { recursive: true, force: true });
    fs.cpSync(path.join(repoRoot, "server/src"), jsStage, { recursive: true });
    fs.mkdirSync(path.join(targetDir, "mcp"), { recursive: true });
    fs.copyFileSync(path.join(repoRoot, "mcp/tools.json"), path.join(targetDir, "mcp/tools.json"));
    jsEntry = path.join(jsStage, "index.ts");
    jsCwd = path.join(targetDir, "mf-deps");
  }
  execFileSync(
    "bun",
    [
      "build",
      jsEntry,
      "--target=browser",
      "--format=esm",
      "--external=cloudflare:*",
      "--outfile",
      jsWorkerOut,
    ],
    { cwd: jsCwd, stdio: "pipe" },
  );

  // 2. Build Blood+Wasm Worker (`blood/server/worker.js` + `worker.wasm`)
  const wasmOut = path.join(targetDir, "worker.wasm");
  if (!fs.existsSync(wasmOut)) {
    const wasmBuild = path.join(targetDir, "wasm-build");
    fs.rmSync(wasmBuild, { recursive: true, force: true });
    for (const pkg of ["host", "feeds", "html", "server"]) {
      fs.mkdirSync(path.join(wasmBuild, pkg), { recursive: true });
      const srcDir = path.join(repoRoot, "blood", pkg);
      for (const f of fs.readdirSync(srcDir)) {
        if (f.endsWith(".blood")) {
          fs.copyFileSync(path.join(srcDir, f), path.join(wasmBuild, pkg, f));
        }
      }
    }
    const adapter =
      fs.readFileSync(path.join(repoRoot, "blood/server/feed-adapter.in"), "utf8") +
      fs.readFileSync(path.join(repoRoot, "blood/server/mail-adapter.in"), "utf8");
    fs.writeFileSync(path.join(wasmBuild, "server/adapter.blood"), adapter);
    fs.writeFileSync(path.join(wasmBuild, "workspace.blood"), 'Workspace { members: ["host","server","feeds","html"] }\n');
    fs.writeFileSync(
      path.join(wasmBuild, "server/package.blood"),
      `Package {\n    name: "server"\n    version: "0.1.0"\n    deps: [Dep { name: "feeds" }]\n    ffi: Ffi {\n        symbols: ["ink_step", "ink_mail", "ink_feed", "ink_decode_charset"]\n        common: Link { ld_flags: ["--allow-undefined"] }\n    }\n}\n`,
    );
    const wasmLd =
      process.env.BLOOD_WASM_LD ||
      path.join(os.homedir(), ".rustup/toolchains/1.99.1-x86_64-unknown-linux-gnu/lib/rustlib/x86_64-unknown-linux-gnu/bin/gcc-ld/wasm-ld");
    execFileSync("blood", ["build", "server", "--target", "wasm32-unknown-unknown", "--emit", "cdylib", "-o", wasmOut], {
      cwd: wasmBuild,
      env: { ...process.env, PATH: `${path.join(os.homedir(), ".blood/bin")}:${process.env.PATH}`, BLOOD_WASM_LD: wasmLd },
      stdio: "inherit",
    });
  }

  // Bundle `blood/server/worker.js` keeping `./worker.wasm` external so Miniflare loads it as CompiledWasm.
  const bloodSrcDir = path.join(targetDir, "blood-worker-src");
  fs.rmSync(bloodSrcDir, { recursive: true, force: true });
  fs.mkdirSync(bloodSrcDir, { recursive: true });
  fs.copyFileSync(path.join(repoRoot, "blood/server/worker.js"), path.join(bloodSrcDir, "worker.js"));
  fs.copyFileSync(path.join(repoRoot, "blood/server/runtime.js"), path.join(bloodSrcDir, "runtime.js"));
  const nmSource = fs.existsSync(path.join(repoRoot, "server/node_modules"))
    ? path.join(repoRoot, "server/node_modules")
    : path.join(targetDir, "mf-deps/node_modules");
  fs.symlinkSync(nmSource, path.join(bloodSrcDir, "node_modules"));

  const bloodWorkerDir = path.join(targetDir, "blood-worker");
  fs.mkdirSync(bloodWorkerDir, { recursive: true });
  const bloodWorkerOut = path.join(bloodWorkerDir, "worker.mjs");
  execFileSync(
    "bun",
    [
      "build",
      path.join(bloodSrcDir, "worker.js"),
      "--target=browser",
      "--format=esm",
      "--external=cloudflare:*",
      "--external=*.wasm",
      "--outfile",
      bloodWorkerOut,
    ],
    { cwd: bloodSrcDir, stdio: "pipe" },
  );
  fs.copyFileSync(wasmOut, path.join(bloodWorkerDir, "worker.wasm"));

  return { jsWorkerOut, bloodWorkerDir, bloodWorkerOut };
}

function splitSqlStatements(sql) {
  const cleaned = sql
    .split("\n")
    .filter((line) => !line.trimStart().startsWith("--"))
    .join("\n");
  const stmts = [];
  let cur = "";
  let inBegin = false;
  for (const part of cleaned.split(";")) {
    const trimmed = part.trim();
    if (!trimmed && !inBegin) continue;
    cur = cur ? `${cur}; ${trimmed}` : trimmed;
    if (/\bBEGIN\b/iu.test(trimmed)) inBegin = true;
    if (inBegin && /\bEND\b/iu.test(trimmed)) inBegin = false;
    if (!inBegin) {
      if (cur.trim()) stmts.push(cur.trim());
      cur = "";
    }
  }
  if (cur.trim()) stmts.push(cur.trim());
  return stmts;
}

async function applyMigrations(mf) {
  const db = await mf.getD1Database("DB");
  const migDir = path.join(repoRoot, "server/migrations");
  const files = fs.readdirSync(migDir).filter((f) => f.endsWith(".sql")).sort();
  for (const file of files) {
    const sql = fs.readFileSync(path.join(migDir, file), "utf8");
    for (const stmt of splitSqlStatements(sql)) {
      await db.prepare(stmt).run();
    }
  }
  return db;
}

async function runAgainstWorker(label, manifest) {
  let pendingGoogle = null;
  const outboundSeen = [];

  const mf = new Miniflare({
    workers: [
      {
        config: {
          name: label,
          compatibilityDate: "2026-04-01",
          compatibilityFlags: ["global_fetch_strictly_public"],
          manifest,
          env: {
            DB: { type: "d1", id: `${label}-db` },
            OAUTH_KV: { type: "kv", id: `${label}-oauth-kv` },
            FILES: { type: "kv", id: `${label}-files-kv` },
            BUILDS: { type: "r2", name: `${label}-builds` },
            PUBLIC_URL: { type: "text", value: ORIGIN },
            SECRET_KEY: { type: "text", value: "dGVzdC1rZXktdGVzdC1rZXktdGVzdC1rZXktdGVzdC0=" },
            OWNER_EMAIL: { type: "text", value: "Owner@Example.com" },
            GOOGLE_CLIENT_ID: { type: "text", value: GOOGLE_CLIENT_ID },
            GOOGLE_CLIENT_SECRET: { type: "text", value: GOOGLE_CLIENT_SECRET },
            BUILD_UPLOAD_TOKEN: { type: "text", value: "test-upload-token" },
            SAVE_TOKEN: { type: "text", value: "test-save-token" },
            NEWSLETTER_ADDRESS: { type: "text", value: "read@tobygodat.com" },
          },
        },
        dev: {
          outboundService: {
            type: "fetcher",
            handler: async (request) => {
              const url = new URL(request.url);
              outboundSeen.push(`${request.method} ${url.origin}${url.pathname}`);

              // Fake Google OAuth token endpoint (verifies PKCE S256 & client_secret).
              if (url.href === "https://oauth2.googleapis.com/token") {
                const form = new URLSearchParams(await request.text());
                const verifier = form.get("code_verifier") ?? "";
                const digest = crypto.createHash("sha256").update(verifier).digest();
                if (
                  !pendingGoogle ||
                  b64url(digest) !== pendingGoogle.challenge ||
                  form.get("client_secret") !== GOOGLE_CLIENT_SECRET
                ) {
                  return new MfResponse(JSON.stringify({ error: "invalid_grant" }), {
                    status: 400,
                    headers: { "content-type": "application/json" },
                  });
                }
                const claims = {
                  iss: "https://accounts.google.com",
                  aud: GOOGLE_CLIENT_ID,
                  exp: Math.floor(Date.now() / 1000) + 600,
                  sub: "1234567890",
                  email: "owner@example.com",
                  email_verified: true,
                  nonce: pendingGoogle.nonce,
                };
                const idToken = `e30.${b64url(Buffer.from(JSON.stringify(claims)))}.sig`;
                return new MfResponse(JSON.stringify({ id_token: idToken }), {
                  status: 200,
                  headers: { "content-type": "application/json" },
                });
              }

              // Fake Readwise API (auth check & highlights export).
              if (url.hostname === "readwise.io") {
                const auth = request.headers.get("authorization");
                if (auth !== `Token ${READWISE_TOKEN}`) {
                  return new MfResponse(null, { status: 401 });
                }
                if (url.pathname === "/api/v2/auth/") {
                  return new MfResponse(null, { status: 204 });
                }
                return new MfResponse(JSON.stringify({ ok: true }), {
                  status: 200,
                  headers: { "content-type": "application/json" },
                });
              }

              // Fake RSS feed endpoint.
              if (url.href === FEED_URL) {
                return new MfResponse(RSS_FEED, {
                  status: 200,
                  headers: { "content-type": "application/rss+xml; charset=utf-8" },
                });
              }

              return new MfResponse(JSON.stringify({ error: `blocked outbound: ${url.href}` }), {
                status: 502,
                headers: { "content-type": "application/json" },
              });
            },
          },
        },
      },
    ],
  });

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), `blood-sync-worker-${label}-`));
  let child;
  try {
    const db = await applyMigrations(mf);

    child = spawn(driverBin, [], { stdio: ["pipe", "pipe", "inherit"] });
    const rl = readline.createInterface({ input: child.stdout });
    const lineIter = rl[Symbol.asyncIterator]();
    const nextLine = async () => {
      const { value, done } = await lineIter.next();
      if (done) throw new Error(`[${label}] sync-driver closed stdout unexpectedly`);
      return JSON.parse(value);
    };

    const startCmd = {
      mode: "worker_bridge",
      server: ORIGIN,
      root: tmpDir,
      feed_url: FEED_URL,
      readwise_token: READWISE_TOKEN,
    };
    child.stdin.write(`${JSON.stringify(startCmd)}\n`);

    let httpCount = 0;
    let finalResult = null;
    const routesSeen = [];

    while (true) {
      const msg = await nextLine();
      if (msg.rpc === "http") {
        httpCount += 1;
        const headers = new Headers();
        for (const [k, v] of msg.headers ?? []) {
          headers.append(k, v);
        }
        if (msg.body_type) {
          headers.set("content-type", msg.body_type);
        }
        const bodyBuf = msg.body_b64 ? Buffer.from(msg.body_b64, "base64") : null;
        const init = {
          method: msg.method,
          headers,
          redirect: "manual",
        };
        if ((msg.method === "POST" || msg.method === "PUT") && bodyBuf) {
          init.body = bodyBuf;
        }
        const parsed = new URL(msg.url);
        routesSeen.push(`${msg.method} ${parsed.pathname}`);
        const resp = await mf.dispatchFetch(msg.url, init);
        const respBuf = Buffer.from(await resp.arrayBuffer());
        child.stdin.write(
          `${JSON.stringify({
            status: resp.status,
            body_b64: respBuf.toString("base64"),
            offline: false,
          })}\n`,
        );
      } else if (msg.rpc === "authorize") {
        // Complete real Worker consent + Google OAuth callback flow.
        const consentResp = await mf.dispatchFetch(msg.url, { redirect: "manual" });
        assert.equal(consentResp.status, 200, `[${label}] consent page returned ${consentResp.status}`);
        const html = await consentResp.text();
        const match = html.match(/name="handle" value="([^"]+)"/u);
        assert.ok(match, `[${label}] missing consent handle in HTML`);
        const form = new URLSearchParams({ handle: match[1], decision: "allow", scope: "sync" });
        const toGoogle = await mf.dispatchFetch(`${ORIGIN}/authorize`, {
          method: "POST",
          headers: {
            "content-type": "application/x-www-form-urlencoded",
            cookie: extractCookies(consentResp),
          },
          body: form.toString(),
          redirect: "manual",
        });
        assert.equal(toGoogle.status, 302, `[${label}] POST /authorize returned ${toGoogle.status}`);
        const googleUrl = new URL(toGoogle.headers.get("location"));
        assert.equal(googleUrl.origin, "https://accounts.google.com");
        pendingGoogle = {
          challenge: googleUrl.searchParams.get("code_challenge"),
          nonce: googleUrl.searchParams.get("nonce"),
        };
        const back = await mf.dispatchFetch(
          `${ORIGIN}/google/callback?code=google-code&state=${encodeURIComponent(googleUrl.searchParams.get("state"))}`,
          {
            headers: { cookie: extractCookies(toGoogle) },
            redirect: "manual",
          },
        );
        assert.equal(back.status, 302, `[${label}] /google/callback returned ${back.status}`);
        const callbackUrl = back.headers.get("location");
        assert.ok(callbackUrl && callbackUrl.startsWith("inkling://callback?"), `[${label}] unexpected callback: ${callbackUrl}`);
        child.stdin.write(`${JSON.stringify({ callback_url: callbackUrl })}\n`);
      } else {
        finalResult = msg;
        break;
      }
    }

    child.stdin.end();
    await new Promise((resolve) => child.on("close", resolve));

    assert.equal(finalResult.ok, true, `[${label}] worker_bridge failed: ${JSON.stringify(finalResult)}`);
    assert.equal(finalResult.docs, 1, `[${label}] expected 1 remaining doc after conflict + delete`);
    assert.equal(finalResult.books, 3, `[${label}] expected 3 books (1 EPUB + 1 Article w/ artwork + 1 imported save)`);
    assert.equal(finalResult.highlights, 505, `[${label}] expected 505 highlights (2 batches: 500 + 5)`);
    assert.equal(finalResult.readwise_tested, true, `[${label}] expected Readwise connect/disconnect`);
    assert.equal(finalResult.followed_title, "The Shore & Flats", `[${label}] expected RSS feed title`);

    // Verify no secret tokens ever touched any file on disk under tmpDir.
    const walk = (d) => {
      for (const ent of fs.readdirSync(d, { withFileTypes: true })) {
        const full = path.join(d, ent.name);
        if (ent.isDirectory()) walk(full);
        else {
          const text = fs.readFileSync(full, "utf8");
          assert.ok(!text.includes(READWISE_TOKEN), `[${label}] Readwise token leaked to ${full}`);
          assert.ok(!text.includes("refresh_token"), `[${label}] refresh_token leaked to ${full}`);
        }
      }
    };
    walk(tmpDir);

    // Verify real D1 state after sync.
    const liveDocs = (await db.prepare("SELECT id, deleted FROM documents").all()).results;
    const books = (await db.prepare("SELECT id, title FROM books").all()).results;
    const hls = (await db.prepare("SELECT book_id, words FROM highlights").all()).results;
    const incoming = (await db.prepare("SELECT id, state FROM incoming").all()).results;
    const feeds = (await db.prepare("SELECT id FROM feeds").all()).results;
    const rw = (await db.prepare("SELECT token FROM readwise").all()).results;

    assert.equal(liveDocs.filter((d) => d.deleted === 0).length, 1, `[${label}] D1 live doc count`);
    assert.equal(liveDocs.filter((d) => d.deleted === 1).length, 1, `[${label}] D1 tombstoned doc count`);
    assert.equal(books.length, 2, `[${label}] D1 uploaded book+article count`);
    assert.equal(hls.length, 505, `[${label}] D1 highlight count`);
    assert.equal(incoming.length, 1, `[${label}] D1 incoming count`);
    assert.equal(incoming[0].state, "imported", `[${label}] D1 incoming state settled`);
    assert.equal(feeds.length, 0, `[${label}] D1 feeds empty after unfollow`);
    assert.equal(rw.length, 0, `[${label}] D1 readwise cleared after disconnect`);

    console.log(
      `PASS [${label}]: ${httpCount} HTTP requests, ${outboundSeen.length} mocked outbound calls (${[...new Set(outboundSeen)].join(", ")}), D1/KV verified`,
    );
  } finally {
    if (child && !child.killed) child.kill();
    await mf.dispose();
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

async function runFaultsAgainstWorker(label, manifest) {
  let pendingGoogle = null;
  const makeMf = (suffix) =>
    new Miniflare({
      workers: [
        {
          config: {
            name: `${label}-f${suffix}`,
            compatibilityDate: "2026-04-01",
            compatibilityFlags: ["global_fetch_strictly_public"],
            manifest,
            env: {
              DB: { type: "d1", id: `${label}-f${suffix}-db` },
              OAUTH_KV: { type: "kv", id: `${label}-f${suffix}-oauth` },
              FILES: { type: "kv", id: `${label}-f${suffix}-files` },
              BUILDS: { type: "r2", name: `${label}-f${suffix}-builds` },
              PUBLIC_URL: { type: "text", value: ORIGIN },
              SECRET_KEY: { type: "text", value: "dGVzdC1rZXktdGVzdC1rZXktdGVzdC1rZXktdGVzdC0=" },
              OWNER_EMAIL: { type: "text", value: "Owner@Example.com" },
              GOOGLE_CLIENT_ID: { type: "text", value: GOOGLE_CLIENT_ID },
              GOOGLE_CLIENT_SECRET: { type: "text", value: GOOGLE_CLIENT_SECRET },
              BUILD_UPLOAD_TOKEN: { type: "text", value: "test-upload-token" },
              SAVE_TOKEN: { type: "text", value: "test-save-token" },
              NEWSLETTER_ADDRESS: { type: "text", value: "read@tobygodat.com" },
            },
          },
          dev: {
            outboundService: {
              type: "fetcher",
              handler: async (request) => {
                const url = new URL(request.url);
                if (url.href === "https://oauth2.googleapis.com/token") {
                  const form = new URLSearchParams(await request.text());
                  const verifier = form.get("code_verifier") ?? "";
                  const digest = crypto.createHash("sha256").update(verifier).digest();
                  if (!pendingGoogle || b64url(digest) !== pendingGoogle.challenge) {
                    return new MfResponse(JSON.stringify({ error: "invalid_grant" }), { status: 400 });
                  }
                  const claims = {
                    iss: "https://accounts.google.com",
                    aud: GOOGLE_CLIENT_ID,
                    exp: Math.floor(Date.now() / 1000) + 600,
                    sub: `sub-${suffix}`,
                    email: "owner@example.com",
                    email_verified: true,
                    nonce: pendingGoogle.nonce,
                  };
                  return new MfResponse(JSON.stringify({ id_token: `e30.${b64url(Buffer.from(JSON.stringify(claims)))}.sig` }), {
                    status: 200,
                    headers: { "content-type": "application/json" },
                  });
                }
                return new MfResponse(JSON.stringify({ error: `blocked: ${url.href}` }), { status: 502 });
              },
            },
          },
        },
      ],
    });

  const mf1 = makeMf("1");
  const mf2 = makeMf("2");
  let activeMf = mf1;
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), `blood-sync-faults-${label}-`));
  let child;
  try {
    const db1 = await applyMigrations(mf1);
    const db2 = await applyMigrations(mf2);

    child = spawn(driverBin, [], { stdio: ["pipe", "pipe", "inherit"] });
    const rl = readline.createInterface({ input: child.stdout });
    const lineIter = rl[Symbol.asyncIterator]();
    const nextLine = async () => {
      const { value, done } = await lineIter.next();
      if (done) throw new Error(`[${label}-faults] sync-driver closed stdout unexpectedly`);
      return JSON.parse(value);
    };

    child.stdin.write(`${JSON.stringify({ mode: "worker_faults", server: ORIGIN, root: tmpDir })}\n`);

    let dropRule = null;
    let droppedReplies = 0;
    let httpCount = 0;
    let finalResult = null;

    while (true) {
      const msg = await nextLine();
      if (msg.rpc === "http") {
        httpCount += 1;
        const headers = new Headers();
        for (const [k, v] of msg.headers ?? []) headers.append(k, v);
        if (msg.body_type) headers.set("content-type", msg.body_type);
        const bodyBuf = msg.body_b64 ? Buffer.from(msg.body_b64, "base64") : null;
        const init = { method: msg.method, headers, redirect: "manual" };
        if ((msg.method === "POST" || msg.method === "PUT") && bodyBuf) init.body = bodyBuf;
        // Dispatch to REAL Worker FIRST so D1/KV commits the mutation!
        const resp = await activeMf.dispatchFetch(msg.url, init);
        const respBuf = Buffer.from(await resp.arrayBuffer());
        if (dropRule && msg.method === dropRule.method && msg.url.includes(dropRule.substr)) {
          dropRule = null;
          droppedReplies += 1;
          child.stdin.write(`${JSON.stringify({ status: 0, body_b64: "", offline: true })}\n`);
        } else {
          child.stdin.write(`${JSON.stringify({ status: resp.status, body_b64: respBuf.toString("base64"), offline: false })}\n`);
        }
      } else if (msg.rpc === "authorize") {
        const consentResp = await activeMf.dispatchFetch(msg.url, { redirect: "manual" });
        assert.equal(consentResp.status, 200);
        const html = await consentResp.text();
        const match = html.match(/name="handle" value="([^"]+)"/u);
        assert.ok(match);
        const form = new URLSearchParams({ handle: match[1], decision: "allow", scope: "sync" });
        const toGoogle = await activeMf.dispatchFetch(`${ORIGIN}/authorize`, {
          method: "POST",
          headers: { "content-type": "application/x-www-form-urlencoded", cookie: extractCookies(consentResp) },
          body: form.toString(),
          redirect: "manual",
        });
        const googleUrl = new URL(toGoogle.headers.get("location"));
        pendingGoogle = {
          challenge: googleUrl.searchParams.get("code_challenge"),
          nonce: googleUrl.searchParams.get("nonce"),
        };
        const back = await activeMf.dispatchFetch(
          `${ORIGIN}/google/callback?code=google-code&state=${encodeURIComponent(googleUrl.searchParams.get("state"))}`,
          { headers: { cookie: extractCookies(toGoogle) }, redirect: "manual" },
        );
        child.stdin.write(`${JSON.stringify({ callback_url: back.headers.get("location") })}\n`);
      } else if (msg.rpc === "drop_next_reply") {
        dropRule = { method: msg.method, substr: msg.substr };
        child.stdin.write(`${JSON.stringify({ ok: true })}\n`);
      } else if (msg.rpc === "switch_worker") {
        activeMf = mf2;
        child.stdin.write(`${JSON.stringify({ ok: true })}\n`);
      } else {
        finalResult = msg;
        break;
      }
    }

    child.stdin.end();
    await new Promise((resolve) => child.on("close", resolve));

    assert.equal(finalResult.ok, true, `[${label}-faults] failed: ${JSON.stringify(finalResult)}`);
    assert.equal(droppedReplies, 3, `[${label}-faults] expected 3 dropped replies after Worker commit`);

    // Verify Account 2's D1 received all local drafts (none deleted on account switch!).
    const acct2Docs = (await db2.prepare("SELECT id, deleted FROM documents").all()).results;
    assert.ok(acct2Docs.filter((d) => d.deleted === 0).length >= 6, `[${label}-faults] Account 2 D1 should have >=6 live docs`);
    // Verify Account 1's D1 kept lost_doc tombstoned and 1 highlight!
    const acct1Hls = (await db1.prepare("SELECT words FROM highlights").all()).results;
    assert.equal(acct1Hls.length, 1, `[${label}-faults] Account 1 D1 highlight count`);

    console.log(`PASS [${label}-faults]: ${httpCount} HTTP requests, ${droppedReplies} post-commit replies dropped, 2 Workers verified`);
  } finally {
    if (child && !child.killed) child.kill();
    await mf1.dispose();
    await mf2.dispose();
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

async function main() {
  const { jsWorkerOut, bloodWorkerDir, bloodWorkerOut } = bundleWorkers();

  const tsManifest = {
    mainModule: "entry.mjs",
    modulesRoot: "/",
    modules: {
      "entry.mjs": { type: "esm", contents: 'export { default } from "./worker.mjs";\n' },
      "worker.mjs": { type: "esm", contents: fs.readFileSync(jsWorkerOut, "utf8") },
    },
  };
  const wasmManifest = {
    mainModule: "entry.mjs",
    modulesRoot: "/",
    modules: {
      "entry.mjs": { type: "esm", contents: 'export { default } from "./worker.mjs";\n' },
      "worker.mjs": { type: "esm", contents: fs.readFileSync(bloodWorkerOut, "utf8") },
      "worker.wasm": { type: "wasm", contents: new Uint8Array(fs.readFileSync(path.join(bloodWorkerDir, "worker.wasm"))) },
    },
  };

  await runAgainstWorker("server-ts", tsManifest);
  await runAgainstWorker("blood-server-wasm", wasmManifest);
  await runFaultsAgainstWorker("server-ts", tsManifest);
  await runFaultsAgainstWorker("blood-server-wasm", wasmManifest);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
