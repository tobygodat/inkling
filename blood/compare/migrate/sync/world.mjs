// One local Worker (`wrangler dev --local`, from server/src) for run.mjs, with made-up secrets, a
// throwaway store and no way out: every address it asks for is answered from `web` or refused.
import assert from "node:assert/strict";
import { spawn, execFileSync } from "node:child_process";
import fs from "node:fs";
import net from "node:net";
import path from "node:path";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const server = path.resolve(here, "../../../../server");
export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const ENTRY = `
import worker from ${JSON.stringify(path.join(server, "src/index.ts"))};
let web = {}, asked = [];
globalThis.fetch = async (input, init) => {
  const request = new Request(input, init), url = new URL(request.url);
  asked.push({ method: request.method, url: request.url, body: request.method === "POST" ? await request.text() : "" });
  const page = web[request.url] ?? web[url.origin + url.pathname];
  if (!page) return new Response("blocked", { status: 502 });
  return new Response(page.b64 ? Uint8Array.from(atob(page.b64), (c) => c.charCodeAt(0)) : null, { status: page.status ?? 200, headers: page.type ? { "content-type": page.type } : {} });
};
const TABLES = ["books", "chapters", "readwise", "inbox", "documents", "incoming", "feeds", "feed_seen", "highlights", "newsletter_senders", "newsletter_held", "highlight_removals"];
async function clear(kv) {
  let cursor;
  do {
    const page = await kv.list({ cursor });
    for (const k of page.keys) await kv.delete(k.name);
    cursor = page.list_complete ? undefined : page.cursor;
  } while (cursor);
}
const tests = {
  web: async (b) => { web = { ...web, ...b }; },
  asked: async () => asked,
  sql: async (b, env) => (await env.DB.prepare(b.q).bind(...(b.p ?? [])).all()).results,
  reset: async (b, env) => {
    for (const t of TABLES) await env.DB.prepare("DELETE FROM " + t).run();
    await clear(env.FILES); await clear(env.OAUTH_KV);
    web = {}; asked = [];
  },
  grants: async (b, env) => {
    const names = (await env.OAUTH_KV.list({ prefix: "grant:" })).keys.map((k) => k.name);
    if (b.revoke) for (const n of names) await env.OAUTH_KV.delete(n);
    if (b.expire) for (const n of names) await env.OAUTH_KV.put(n, JSON.stringify({ ...await env.OAUTH_KV.get(n, "json"), expiresAt: 1 }));
    return names.length;
  },
  cron: async (b, env) => {
    const waits = [];
    await worker.scheduled({ cron: b.cron ?? "*/30 * * * *", scheduledTime: Date.now() }, env, { waitUntil: (p) => waits.push(p) });
    await Promise.all(waits);
  },
  mail: async (b, env) => {
    const bytes = new TextEncoder().encode(b.raw);
    let rejected = null;
    await worker.email({ from: b.from, to: b.to, headers: new Headers(), raw: new Blob([bytes]).stream(), rawSize: bytes.length, setReject: (r) => { rejected = r; } }, env);
    return rejected;
  },
};
export default {
  async fetch(request, env, ctx) {
    const { pathname } = new URL(request.url);
    if (!pathname.startsWith("/__test/")) return worker.fetch(request, env, ctx);
    return Response.json((await tests[pathname.slice(8)](await request.json(), env)) ?? null);
  },
};
`;

const freePort = () => new Promise((done) => {
  const s = net.createServer().listen(0, "127.0.0.1", () => {
    const { port } = s.address();
    s.close(() => done(port));
  });
});

export async function startWorker(tmp) {
  const port = await freePort();
  const inspector = await freePort();
  const origin = `http://localhost:${port}`;
  const dir = path.join(tmp, "worker");
  fs.mkdirSync(path.join(dir, "home"), { recursive: true });
  fs.writeFileSync(path.join(dir, "entry.js"), ENTRY);
  // Never server/wrangler.jsonc: no account, no real ids, no crons.
  const config = path.join(dir, "wrangler.json");
  fs.writeFileSync(config, JSON.stringify({
    name: "migrate-sync",
    main: "entry.js",
    compatibility_date: JSON.parse(fs.readFileSync(path.join(server, "wrangler.jsonc"), "utf8").replaceAll(/^\s*\/\/.*$/gmu, "")).compatibility_date,
    compatibility_flags: ["global_fetch_strictly_public"],
    vars: {
      PUBLIC_URL: origin,
      NEWSLETTER_ADDRESS: "read@example.com",
      SECRET_KEY: "dGVzdC1rZXktdGVzdC1rZXktdGVzdC1rZXktdGVzdC0=",
      OWNER_EMAIL: "Owner@Example.com",
      GOOGLE_CLIENT_ID: "test-client.apps.googleusercontent.com",
      GOOGLE_CLIENT_SECRET: "test-secret",
      SAVE_TOKEN: "test-save-token",
      BUILD_UPLOAD_TOKEN: "test-upload-token",
    },
    d1_databases: [{ binding: "DB", database_name: "local", database_id: "00000000-0000-0000-0000-000000000000", migrations_dir: path.join(server, "migrations") }],
    kv_namespaces: [{ binding: "OAUTH_KV", id: "local-oauth" }, { binding: "FILES", id: "local-files" }],
    r2_buckets: [{ binding: "BUILDS", bucket_name: "local-builds" }],
  }));
  const wrangler = path.join(server, "node_modules/.bin/wrangler");
  const state = path.join(dir, "state");
  // A fresh environment, so no Cloudflare login or token of this machine's is in reach.
  const env = { PATH: process.env.PATH, HOME: path.join(dir, "home"), XDG_CONFIG_HOME: path.join(dir, "home"), TMPDIR: tmp, CI: "1", WRANGLER_SEND_METRICS: "false", WRANGLER_HIDE_BANNER: "true", WRANGLER_LOG_PATH: path.join(dir, "logs"), CLOUDFLARE_CF_FETCH_ENABLED: "false" };
  execFileSync(wrangler, ["d1", "migrations", "apply", "local", "--local", "--persist-to", state, "--config", config], { cwd: dir, env, stdio: "pipe" });
  const log = fs.openSync(path.join(dir, "dev.log"), "w");
  const child = spawn(wrangler, ["dev", "--local", "--ip", "127.0.0.1", "--port", String(port), "--inspector-port", String(inspector), "--persist-to", state, "--config", config, "--show-interactive-dev-session=false"], { cwd: dir, env, stdio: ["ignore", log, log], detached: true });
  const stop = () => { try { process.kill(-child.pid, "SIGKILL"); } catch {} };
  process.on("exit", stop);
  for (let i = 0; ; i++) {
    try {
      if ((await fetch(`${origin}/`)).ok) break;
    } catch {}
    if (i > 240 || child.exitCode !== null) throw new Error(`wrangler dev didn't start:\n${fs.readFileSync(path.join(dir, "dev.log"), "utf8")}`);
    await sleep(250);
  }
  const test = async (name, body = {}) => {
    const r = await fetch(`${origin}/__test/${name}`, { method: "POST", body: JSON.stringify(body) });
    assert.ok(r.ok, `/__test/${name}: ${r.status} ${r.ok ? "" : await r.text()}`);
    return r.json();
  };
  const web = (pages) => test("web", Object.fromEntries(Object.entries(pages).map(([url, p]) => [url, { status: p.status, type: p.type, b64: p.body === undefined ? undefined : Buffer.from(p.body).toString("base64") }])));
  return { origin, test, web, stop, log: () => fs.readFileSync(path.join(dir, "dev.log"), "utf8"), sql: (q, ...p) => test("sql", { q, p }) };
}

const cookies = (r) => r.headers.getSetCookie().map((c) => c.split(";")[0]).join("; ");

/** Allows a sign-in as the owner: the consent page, a made-up Google, and back to inkling://. */
export async function consent(worker, url) {
  const page = await fetch(url, { redirect: "manual" });
  assert.equal(page.status, 200);
  const handle = (await page.text()).match(/name="handle" value="([^"]+)"/u)[1];
  const form = new URLSearchParams({ handle, decision: "allow", scope: "sync" });
  const google = await fetch(`${worker.origin}/authorize`, { method: "POST", redirect: "manual", body: form, headers: { cookie: cookies(page) } });
  assert.equal(google.status, 302);
  const at = new URL(google.headers.get("location"));
  const claims = { iss: "https://accounts.google.com", aud: "test-client.apps.googleusercontent.com", exp: Math.floor(Date.now() / 1000) + 600, sub: "1", email: "owner@example.com", email_verified: true, nonce: at.searchParams.get("nonce") };
  await worker.web({ "https://oauth2.googleapis.com/token": { type: "application/json", body: JSON.stringify({ id_token: `e30.${Buffer.from(JSON.stringify(claims)).toString("base64url")}.sig` }) } });
  const back = await fetch(`${worker.origin}/google/callback?code=c&state=${encodeURIComponent(at.searchParams.get("state"))}`, { redirect: "manual", headers: { cookie: cookies(google) } });
  assert.equal(back.status, 302);
  return back.headers.get("location");
}
