// Differential security and parity suite comparing the Blood Worker against the
// reference TypeScript Worker in local workerd.
// Run from blood/server with: SEED=1337 npx vitest run ../compare/server/security.test.js
import { env } from "cloudflare:workers";
import { afterEach, describe, expect, it, vi } from "vitest";
import tsWorker from "../../../server/src/index";
import { checkIdToken as checkTsIdToken } from "../../../server/src/google";
import { prepareArticleHtml as prepareTsArticleHtml } from "../../../server/src/fetch";
import wasm from "../../server/worker.wasm";
import { invokeWasm, run, transition } from "../../server/runtime.js";
import bloodWorker, {
  checkIdToken as checkBloodIdToken,
  poll as pollBlood,
  pushHighlightsToReadwise as pushBloodHighlights,
} from "../../server/worker.js";
import { poll as pollTs } from "../../../server/src/readwise";
import { pushHighlightsToReadwise as pushTsHighlights } from "../../../server/src/highlights";

const ORIGIN = "http://localhost";
const REDIRECT = "https://claude.ai/api/mcp/auth_callback";
const BOOK_A = "a".repeat(64);
const BOOK_B = "b".repeat(64);
const INCOMING_A = "c".repeat(64);
const FEED_A = "d".repeat(32);

const b64url = (bytes) =>
  btoa(String.fromCharCode(...bytes))
    .replaceAll("+", "-")
    .replaceAll("/", "_")
    .replace(/=+$/u, "");

const cookiesOf = (res) =>
  res.headers
    .getSetCookie()
    .map((c) => c.split(";")[0])
    .join("; ");

const makeCtx = () => {
  const tasks = [];
  return {
    waitUntil(p) {
      tasks.push(Promise.resolve(p));
    },
    passThroughOnException() {},
    async flush() {
      await Promise.all(tasks);
      tasks.length = 0;
    },
  };
};

async function clearStorage() {
  await env.DB.batch([
    env.DB.prepare("DELETE FROM highlight_removals"),
    env.DB.prepare("DELETE FROM highlights"),
    env.DB.prepare("DELETE FROM chapters"),
    env.DB.prepare("DELETE FROM books"),
    env.DB.prepare("DELETE FROM documents"),
    env.DB.prepare("DELETE FROM inbox"),
    env.DB.prepare("DELETE FROM incoming"),
    env.DB.prepare("DELETE FROM newsletter_held"),
    env.DB.prepare("DELETE FROM newsletter_senders"),
    env.DB.prepare("DELETE FROM feed_seen"),
    env.DB.prepare("DELETE FROM feeds"),
    env.DB.prepare("DELETE FROM readwise"),
  ]);
  for (const kv of [env.FILES, env.OAUTH_KV]) {
    const listed = await kv.list();
    if (listed.keys.length > 0) {
      await Promise.all(listed.keys.map((k) => kv.delete(k.name)));
    }
  }
  const r2 = await env.BUILDS.list();
  if (r2.objects.length > 0) {
    await env.BUILDS.delete(r2.objects.map((o) => o.key));
  }
}

async function snapshotStorage() {
  const tables = [
    ["books", "SELECT * FROM books ORDER BY id"],
    ["chapters", "SELECT * FROM chapters ORDER BY book_id, n"],
    ["documents", "SELECT * FROM documents ORDER BY id"],
    ["highlights", "SELECT id, book_id, chapter, start_byte, end_byte, words, note, made, readwise_sent_at FROM highlights ORDER BY id"],
    ["highlight_removals", "SELECT id, book_id, at FROM highlight_removals ORDER BY id"],
    ["feeds", "SELECT id, url, title, site_url, etag, last_modified, last_error FROM feeds ORDER BY id"],
    ["feed_seen", "SELECT feed_id, item_key FROM feed_seen ORDER BY feed_id, item_key"],
    ["inbox", "SELECT readwise_id, title, author, category, state, bytes, error, book_id FROM inbox ORDER BY readwise_id"],
    ["incoming", "SELECT id, source, destination, url, title, author, site, published, feed_id, dedup_key, state, bytes, error, book_id FROM incoming ORDER BY id"],
    ["newsletter_senders", "SELECT address, verified, state, name FROM newsletter_senders ORDER BY address, verified"],
    ["newsletter_held", "SELECT id, address, verified, name, subject, published, url, dedup_key, bytes, released, html FROM newsletter_held ORDER BY id"],
    ["readwise", "SELECT id, connected_at, since FROM readwise ORDER BY id"],
  ];
  const db = {};
  for (const [name, sql] of tables) {
    db[name] = (await env.DB.prepare(sql).all()).results;
  }
  const kvList = await env.FILES.list();
  const files = {};
  for (const k of kvList.keys.toSorted((a, b) => a.name.localeCompare(b.name))) {
    files[k.name] = await env.FILES.get(k.name);
  }
  const r2List = await env.BUILDS.list({ include: ["customMetadata"] });
  const builds = r2List.objects
    .toSorted((a, b) => a.key.localeCompare(b.key))
    .map((o) => ({ key: o.key, size: o.size, version: o.customMetadata?.version, build: o.customMetadata?.build }));
  return { db, files, builds };
}

function makeJwt(claims) {
  return `e30.${b64url(new TextEncoder().encode(JSON.stringify(claims)))}.sig`;
}

function mockGoogleToken(email, sentUrl, overrides = {}) {
  const realFetch = globalThis.fetch;
  return vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
    const url = input instanceof Request ? input.url : String(input);
    if (url !== "https://oauth2.googleapis.com/token") return realFetch(input, init);
    const form = new URLSearchParams(String(init?.body ?? ""));
    const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(form.get("code_verifier") ?? "")));
    if (base64Matches(digest, sentUrl.searchParams.get("code_challenge")) && form.get("client_secret") === env.GOOGLE_CLIENT_SECRET) {
      const claims = {
        iss: "https://accounts.google.com",
        aud: env.GOOGLE_CLIENT_ID,
        exp: Math.floor(Date.now() / 1000) + 600,
        sub: "1234567890",
        email,
        email_verified: true,
        nonce: sentUrl.searchParams.get("nonce"),
        ...overrides,
      };
      return Response.json({ id_token: makeJwt(claims) });
    }
    return Response.json({ error: "invalid_grant" }, { status: 400 });
  });
}

function base64Matches(bytes, expected) {
  return b64url(bytes) === expected;
}

async function signInWith(worker, { scope, tick, resource = `${ORIGIN}/mcp`, email = "owner@example.com", clientName = "Test agent", redirectUri = REDIRECT, clientId: existingClientId, claimsOverride = {}, envOverride = {} } = {}) {
  const workerEnv = { ...env, ...envOverride };
  const ctx = makeCtx();
  let clientId = existingClientId;
  if (!clientId) {
    const reg = await worker.fetch(
      new Request(`${ORIGIN}/oauth/register`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ client_name: clientName, redirect_uris: [redirectUri], token_endpoint_auth_method: "none" }),
      }),
      workerEnv,
      ctx,
    );
    clientId = (await reg.json()).client_id;
  }

  const verifier = b64url(crypto.getRandomValues(new Uint8Array(32)));
  const challenge = b64url(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier))));
  const query = new URLSearchParams({
    response_type: "code",
    client_id: clientId,
    redirect_uri: redirectUri,
    code_challenge: challenge,
    code_challenge_method: "S256",
    state: "client-state",
    scope,
    resource,
  });

  const consent = await worker.fetch(new Request(`${ORIGIN}/authorize?${query}`), workerEnv, ctx);
  const consentHtml = await consent.text();
  if (consent.status !== 200) return { consent, consentHtml, clientId };

  const handle = consentHtml.match(/name="handle" value="([^"]+)"/u)?.[1] ?? "";
  const form = new URLSearchParams({ handle, decision: "allow" });
  for (const s of tick) form.append("scope", s);

  const toGoogle = await worker.fetch(
    new Request(`${ORIGIN}/authorize`, {
      method: "POST",
      headers: { "content-type": "application/x-www-form-urlencoded", cookie: cookiesOf(consent) },
      body: form,
    }),
    workerEnv,
    ctx,
  );
  if (toGoogle.status !== 302) return { toGoogle, clientId };
  const googleUrl = new URL(toGoogle.headers.get("location"));

  const spy = mockGoogleToken(email, googleUrl, claimsOverride);
  const callback = await worker.fetch(
    new Request(`${ORIGIN}/google/callback?code=google-code&state=${encodeURIComponent(googleUrl.searchParams.get("state"))}`, {
      headers: { cookie: cookiesOf(toGoogle) },
    }),
    workerEnv,
    ctx,
  );
  spy.mockRestore();

  const loc = callback.headers.get("location");
  if (!loc) return { callback, clientId, googleUrl, googleCookie: cookiesOf(toGoogle) };
  const landed = new URL(loc);
  const code = landed.searchParams.get("code");
  if (!code) return { landed, callback, clientId, verifier };

  const tokenRes = await worker.fetch(
    new Request(`${ORIGIN}/oauth/token`, {
      method: "POST",
      headers: { "content-type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ grant_type: "authorization_code", code, client_id: clientId, redirect_uri: redirectUri, code_verifier: verifier }),
    }),
    workerEnv,
    ctx,
  );
  const tokens = tokenRes.ok ? await tokenRes.json() : null;
  return {
    clientId,
    verifier,
    code,
    landed,
    callback,
    tokenRes,
    token: tokens?.access_token,
    refreshToken: tokens?.refresh_token,
    scope: tokens?.scope,
    consentHtml,
    googleUrl,
    googleCookie: cookiesOf(toGoogle),
  };
}

function pickHeaders(res) {
  const keys = ["content-type", "cache-control", "x-frame-options", "content-security-policy", "allow", "location"];
  const out = {};
  for (const k of keys) {
    const v = res.headers.get(k);
    if (v !== null) out[k] = v;
  }
  return out;
}

afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
});

describe("Security parity & hardening (Blood vs TypeScript Worker)", () => {
  it("rejects non-object and malformed Wasm envelopes to ink_step instead of dispatching OAuth", () => {
    for (const raw of ["[]", "123", '"hello"', "true", "false", "null", "", "{bad"]) {
      const out = invokeWasm(wasm, "ink_step", new TextEncoder().encode(raw));
      expect(out[0]).toBe("response");
      expect(out[2][0]).toBe(400);
    }
    // Invalid UTF-8 bytes
    const badUtf8 = invokeWasm(wasm, "ink_step", new Uint8Array([0xff, 0xfe, 0xfd]));
    expect(badUtf8[0]).toBe("response");
    expect(badUtf8[2][0]).toBe(400);
  });

  it("handles deeply nested JSON (>32 levels) on /mcp and /v1/* identically to TypeScript", async () => {
    await clearStorage();
    const mcp = await signInWith(bloodWorker, { scope: "library:read", tick: ["library:read"], resource: `${ORIGIN}/mcp` });
    const sync = await signInWith(bloodWorker, { scope: "sync", tick: ["sync"], resource: `${ORIGIN}/v1` });

    let deep = "leaf";
    for (let i = 0; i < 60; i++) deep = { nested: deep };

    const mcpBody = JSON.stringify({ jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2025-11-25", extra: deep } });
    const syncBody = JSON.stringify({ text: "hello", device: "mac", saved_at: 100, base: 0, extra: deep });

    const ctx = makeCtx();
    const tsMcp = await tsWorker.fetch(
      new Request(`${ORIGIN}/mcp`, { method: "POST", headers: { authorization: `Bearer ${mcp.token}`, "content-type": "application/json" }, body: mcpBody }),
      env,
      ctx,
    );
    const blMcp = await bloodWorker.fetch(
      new Request(`${ORIGIN}/mcp`, { method: "POST", headers: { authorization: `Bearer ${mcp.token}`, "content-type": "application/json" }, body: mcpBody }),
      env,
      ctx,
    );
    expect(blMcp.status).toBe(200);
    expect(blMcp.status).toBe(tsMcp.status);
    expect(await blMcp.text()).toBe(await tsMcp.text());

    const tsDoc = await tsWorker.fetch(
      new Request(`${ORIGIN}/v1/documents/deep1`, { method: "PUT", headers: { authorization: `Bearer ${sync.token}`, "content-type": "application/json" }, body: syncBody }),
      env,
      ctx,
    );
    const blDoc = await bloodWorker.fetch(
      new Request(`${ORIGIN}/v1/documents/deep2`, { method: "PUT", headers: { authorization: `Bearer ${sync.token}`, "content-type": "application/json" }, body: syncBody }),
      env,
      ctx,
    );
    expect(blDoc.status).toBe(200);
    expect(blDoc.status).toBe(tsDoc.status);
    expect(await blDoc.text()).toBe(await tsDoc.text());
  });

  it("enforces Content-Length limits even for huge scientific/overflowing numbers on files, public fetch, and Readwise", async () => {
    await clearStorage();
    const sync = await signInWith(bloodWorker, { scope: "sync", tick: ["sync"], resource: `${ORIGIN}/v1` });
    const ctx = makeCtx();

    // 1. PUT file with Content-Length: 999999999999999999999 (1e+21 in JS)
    const bigLen = "999999999999999999999";
    for (const worker of [tsWorker, bloodWorker]) {
      const res = await worker.fetch(
        new Request(`${ORIGIN}/v1/covers/${BOOK_A}.png`, {
          method: "PUT",
          headers: { authorization: `Bearer ${sync.token}`, "content-length": bigLen },
          body: "tiny",
        }),
        env,
        ctx,
      );
      expect(res.status).toBe(413);
    }

    // 2. Direct Wasm transition check: must refuse 413 immediately without requesting buffer
    const stepFile = transition(wasm, {
      kind: "sync",
      scope: ["sync"],
      method: "PUT",
      path: `/v1/covers/${BOOK_A}.png`,
      length: 1e21,
    });
    expect(stepFile[0]).toBe("response");
    expect(stepFile[2][0]).toBe(413);

    // 3. public_text with Content-Length: 1e21 must cancel immediately without reading
    const stepFetch = transition(wasm, {
      kind: "public",
      phase: "response",
      raw: "https://example.com/big",
      accept: "text/html",
      url: { href: "https://example.com/big", protocol: "https:", hostname: "example.com" },
      response: { status: 200, headers: { "content-type": "text/html" }, bytes: 1e21 },
    });
    expect(stepFetch[0]).toBe("cancel");

    // 4. Readwise receive with Content-Length: 1e21 must cancel immediately without storing stream
    const stepRw = transition(wasm, {
      kind: "receive",
      phase: "file",
      item: "rw-1",
      token: "tok",
      now: 1000,
      exists: { results: [] },
      page: [{ results: [{ id: "rw-1", title: "Book", author: null, category: "epub", raw_source_url: "https://cdn.example/a.epub" }] }],
      file: { ok: true, status: 200, bytes: 1e21 },
    });
    expect(stepRw[0]).toBe("cancel");
  });

  it("does not parse JSON bodies before matching /v1/* routes or validating path IDs", () => {
    for (const [method, path] of [
      ["POST", "/v1/does-not-exist"],
      ["PUT", "/v1/does-not-exist"],
      ["PUT", "/v1/books/bad-id"],
      ["PUT", "/v1/books/bad-id/chapters/0"],
      ["PUT", "/v1/books/bad-id/position"],
      ["POST", "/v1/books/bad-id/highlights"],
      ["PUT", "/v1/documents/bad..id"],
      ["POST", "/v1/incoming/bad-id"],
      ["POST", "/v1/readwise"],
      ["PUT", "/v1/feeds"],
    ]) {
      const out = transition(wasm, { kind: "sync", scope: ["sync"], method, path });
      expect(out[0], `${method} ${path} should not read JSON before routing/ID validation`).toBe("response");
      expect([400, 404]).toContain(out[2][0]);
    }
  });

  it("rejects missing aud in Google ID token even if GOOGLE_CLIENT_ID is empty", () => {
    const token = makeJwt({
      iss: "https://accounts.google.com",
      exp: 9999999999,
      nonce: "n1",
      email: "owner@example.com",
      email_verified: true,
    });
    expect(() => checkTsIdToken({ GOOGLE_CLIENT_ID: "", GOOGLE_CLIENT_SECRET: "" }, token, "n1", 1000)).toThrow();
    expect(() => checkBloodIdToken({ GOOGLE_CLIENT_ID: "", GOOGLE_CLIENT_SECRET: "" }, token, "n1", 1000)).toThrow();
  });

  it("keeps GOOGLE_CLIENT_SECRET and unrelated Bearer tokens out of Wasm state and sanitizes error logs", async () => {
    await clearStorage();
    const errSpy = vi.spyOn(console, "error").mockImplementation(() => {});

    // Check that Blood authorize.blood does not expect raw GOOGLE_CLIENT_SECRET in Wasm state
    const noSecretPost = transition(wasm, {
      kind: "request",
      path: "/authorize",
      method: "POST",
      phase: "form",
      client: "cid",
      hasSecret: true,
      form: { decision: "allow", handle: "h", scope: ["library:read"] },
    });
    expect(noSecretPost[0]).toBe("approve");

    const missingSecretPost = transition(wasm, {
      kind: "request",
      path: "/authorize",
      method: "POST",
      phase: "form",
      client: "cid",
      hasSecret: false,
      form: { decision: "allow", handle: "h", scope: ["library:read"] },
    });
    expect(missingSecretPost[0]).toBe("response");
    expect(missingSecretPost[2][0]).toBe(503);

    // Neither a malformed JWT nor a reply that isn't JSON may put its words in the error page or logs
    const sensitiveEmail = "secret-owner-leak-check@example.com";
    const badToken = `e30.${b64url(new TextEncoder().encode(`{"email":"${sensitiveEmail}" BROKEN`))}.sig`;
    for (const reply of [() => Response.json({ id_token: badToken }), () => new Response("secret-own")]) {
    const reg = await bloodWorker.fetch(
      new Request(`${ORIGIN}/oauth/register`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ client_name: "LogTest", redirect_uris: [REDIRECT], token_endpoint_auth_method: "none" }),
      }),
      env,
      makeCtx(),
    );
    const { client_id } = await reg.json();
    const verifier = b64url(crypto.getRandomValues(new Uint8Array(32)));
    const challenge = b64url(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier))));
    const consent = await bloodWorker.fetch(
      new Request(`${ORIGIN}/authorize?response_type=code&client_id=${client_id}&redirect_uri=${encodeURIComponent(REDIRECT)}&code_challenge=${challenge}&code_challenge_method=S256&state=s&scope=library:read&resource=${encodeURIComponent(`${ORIGIN}/mcp`)}`),
      env,
      makeCtx(),
    );
    const handle = (await consent.text()).match(/name="handle" value="([^"]+)"/u)[1];
    const toGoogle = await bloodWorker.fetch(
      new Request(`${ORIGIN}/authorize`, {
        method: "POST",
        headers: { "content-type": "application/x-www-form-urlencoded", cookie: cookiesOf(consent) },
        body: new URLSearchParams({ handle, decision: "allow", scope: "library:read" }),
      }),
      env,
      makeCtx(),
    );
    const googleUrl = new URL(toGoogle.headers.get("location"));
    const realFetch = globalThis.fetch;
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      const u = input instanceof Request ? input.url : String(input);
      if (u === "https://oauth2.googleapis.com/token") return reply();
      return realFetch(input, init);
    });
    const cb = await bloodWorker.fetch(
      new Request(`${ORIGIN}/google/callback?code=secret-google-code&state=${encodeURIComponent(googleUrl.searchParams.get("state"))}`, {
        headers: { cookie: cookiesOf(toGoogle) },
      }),
      env,
      makeCtx(),
    );
    expect(cb.status).toBe(500);
    const body = await cb.text();
    expect(body).not.toContain(sensitiveEmail);
    expect(body).not.toContain("test-secret");
    expect(body).not.toContain("secret-google-code");
    const logged = errSpy.mock.calls.flat().map((x) => String(x?.message ?? x)).join("\n");
    expect(logged).not.toContain("secret-own");
    expect(logged).not.toContain("test-secret");
    expect(logged).not.toContain("secret-google-code");
    }
  });

  it("rejects overflowing 20-digit expires and sorts R2 build timestamps numerically", async () => {
    // 1. 20-digit expires must fail with "That link isn’t signed." (not wrap to 0 and call hmac)
    const badExp = transition(wasm, {
      kind: "request",
      path: `/builds/${"a".repeat(32)}`,
      method: "GET",
      phase: "private",
      query: { expires: "99999999999999999999", signature: "b".repeat(64) },
      now: 1000,
    });
    expect(badExp[0]).toBe("response");
    expect(badExp[2][0]).toBe(403);
    expect(badExp[2][1]).toContain("isn’t signed");

    // 2. Numeric build retention sort: timestamp "10000000000" (11 digits) must be NEWER than "9999999999" (10 digits)
    const objects = [
      { key: "builds/old1.ipa", customMetadata: { at: "9999999991" } },
      { key: "builds/old2.ipa", customMetadata: { at: "9999999992" } },
      { key: "builds/old3.ipa", customMetadata: { at: "9999999993" } },
      { key: "builds/old4.ipa", customMetadata: { at: "9999999994" } },
      { key: "builds/old5.ipa", customMetadata: { at: "9999999995" } },
      { key: "builds/newest.ipa", customMetadata: { at: "10000000000" } },
    ];
    const trim = transition(wasm, {
      kind: "request",
      path: "/builds",
      method: "POST",
      phase: "objects",
      accepted: true,
      hasBody: true,
      id: "f".repeat(32),
      now: 10000000000,
      query: { version: "1.0", build: "6" },
      objects,
    });
    expect(trim[0]).toBe("r2delete");
    expect(trim[2]).toEqual(["builds/old1.ipa"]);

    // 3. Corrupted R2 metadata fails closed (matching TS Labels.parse)
    const badMeta = transition(wasm, {
      kind: "request",
      path: `/builds/${"a".repeat(32)}`,
      method: "GET",
      phase: "object",
      verified: true,
      query: { expires: "9999999999", signature: "b".repeat(64) },
      now: 1000,
      object: { version: "<script>bad</script>", build: "1" },
    });
    expect(badMeta[0]).toBe("response");
    expect(badMeta[2][0]).toBe(500);
  });

  it("injects article <head> metadata accurately for bare <html><head></head> and <html><body>", () => {
    const cases = [
      "<html><head></head><body><p>Hello</p></body></html>",
      "<html><body><p>Hello</p></body></html>",
      "<!doctype html><html><head><meta charset=\"utf-8\"></head><body><p>Hi</p></body></html>",
    ];
    for (const rawHtml of cases) {
      const expected = prepareTsArticleHtml(rawHtml, { title: "My Title" });
      const cmd = transition(wasm, {
        kind: "sync",
        scope: ["sync"],
        method: "POST",
        path: "/v1/save",
        phase: "existing",
        body: { url: "https://example.com/a", title: "My Title", html: rawHtml },
        checked: { href: "https://example.com/a", protocol: "https:", hostname: "example.com" },
        bookId: BOOK_A,
        book: { results: [] },
        incoming: INCOMING_A,
        existing: { results: [] },
        now: 1000,
      });
      expect(cmd[0]).toBe("store");
      expect(cmd[2][1]).toBe(expected);
    }
  });

  it("binds chapter numbers as integers and rejects overflowing chapter numbers cleanly", async () => {
    await clearStorage();
    const sync = await signInWith(bloodWorker, { scope: "sync", tick: ["sync"], resource: `${ORIGIN}/v1` });
    const ctx = makeCtx();
    const res = await bloodWorker.fetch(
      new Request(`${ORIGIN}/v1/books/${BOOK_A}/chapters/999999999999999999999999999999999`, {
        method: "PUT",
        headers: { authorization: `Bearer ${sync.token}`, "content-type": "application/json" },
        body: JSON.stringify({ title: "Ch", text: "Text" }),
      }),
      env,
      ctx,
    );
    expect(res.status).toBe(400);
    const rows = (await env.DB.prepare("SELECT n FROM chapters").all()).results;
    expect(rows).toHaveLength(0);
  });

  it("exports highlights with large chapter numbers without SQLite integer overflow", async () => {
    await clearStorage();
    const sync = await signInWith(bloodWorker, { scope: "sync", tick: ["sync"], resource: `${ORIGIN}/v1` });
    const sentPayloads = [];
    const realFetch = globalThis.fetch;
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      const u = input instanceof Request ? input.url : String(input);
      if (u === "https://readwise.io/api/v2/auth/") return new Response(null, { status: 204 });
      if (u === "https://readwise.io/api/v2/highlights/") {
        sentPayloads.push(JSON.parse(String(init?.body)));
        return Response.json({});
      }
      return realFetch(input, init);
    });

    const ctx = makeCtx();
    await bloodWorker.fetch(
      new Request(`${ORIGIN}/v1/readwise`, {
        method: "PUT",
        headers: { authorization: `Bearer ${sync.token}`, "content-type": "application/json" },
        body: JSON.stringify({ token: "rw-test-tok" }),
      }),
      env,
      ctx,
    );
    // Chapter near MAX_SAFE_INTEGER / 1000 would overflow 64-bit integer * 1_000_000 in SQLite
    const hugeChapter = 10_000_000_000_000;
    await env.DB.prepare(
      "INSERT INTO highlights (id, book_id, chapter, start_byte, end_byte, words, note, made) VALUES (?, ?, ?, 1, 5, 'words', NULL, 1700000000000)",
    )
      .bind("e".repeat(64), BOOK_A, hugeChapter)
      .run();

    const tsResult = await pushTsHighlights(env);
    expect(tsResult.sent).toBe(1);
    await env.DB.prepare("UPDATE highlights SET readwise_sent_at = NULL, readwise_sending = NULL").run();
    const blResult = await pushBloodHighlights(env);
    expect(blResult.sent).toBe(1);
    expect(sentPayloads[1]).toEqual(sentPayloads[0]);
  });

  it("handles Readwise poll cursor safely with missing/invalid updated_at and saved_at", async () => {
    await clearStorage();
    const realFetch = globalThis.fetch;
    const mockList = (results) =>
      vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
        const u = input instanceof Request ? input.url : String(input);
        if (u === "https://readwise.io/api/v2/auth/") return new Response(null, { status: 204 });
        if (u.startsWith("https://readwise.io/api/v3/list/")) {
          const url = new URL(u);
          if (url.searchParams.get("category") === "epub") return Response.json({ results });
          return Response.json({ results: [] });
        }
        return realFetch(input, init);
      });

    const docs = [
      { id: "d1", title: "Old", author: null, category: "epub", updated_at: null, saved_at: null, raw_source_url: null },
      { id: "d2", title: "Mid", author: null, category: "epub", updated_at: "2026-01-02T00:00:00Z", saved_at: "2025-01-01T00:00:00Z", raw_source_url: null },
    ];

    const runPoll = async (worker, pollFn) => {
      await clearStorage();
      const sync = await signInWith(worker, { scope: "sync", tick: ["sync"], resource: `${ORIGIN}/v1` });
      const spy = mockList(docs);
      await worker.fetch(
        new Request(`${ORIGIN}/v1/readwise`, {
          method: "PUT",
          headers: { authorization: `Bearer ${sync.token}`, "content-type": "application/json" },
          body: JSON.stringify({ token: "rw-tok" }),
        }),
        env,
        makeCtx(),
      );
      await env.DB.prepare("UPDATE readwise SET connected_at = '1969-01-01T00:00:00Z', since = '1969-01-01T00:00:00Z' WHERE id = 1").run();
      await pollFn(env);
      spy.mockRestore();
      return env.DB.prepare("SELECT since FROM readwise WHERE id = 1").first();
    };

    const tsCursor = await runPoll(tsWorker, pollTs);
    const blCursor = await runPoll(bloodWorker, pollBlood);
    expect(blCursor).toEqual(tsCursor);
  });

  it("takes at most ten Readwise files in a poll and leaves the cursor before the eleventh", async () => {
    // The twelfth was saved before Readwise was connected, so it is only passed over. That must
    // not move the cursor past the eleventh, which waits for the next poll.
    const day = (n) => new Date(Date.UTC(2026, 0, n)).toISOString();
    const docs = Array.from({ length: 13 }, (_, i) => ({
      id: `d${i + 1}`, title: `Book ${i + 1}`, author: null, category: "epub", updated_at: day(i + 2), saved_at: day(i === 11 ? 0 : i + 2), raw_source_url: null,
    })).toReversed();
    const runPoll = async (worker, pollFn) => {
      await clearStorage();
      const sync = await signInWith(worker, { scope: "sync", tick: ["sync"], resource: `${ORIGIN}/v1` });
      const spy = vi.spyOn(globalThis, "fetch").mockImplementation(async (input) => {
        const url = new URL(input instanceof Request ? input.url : String(input));
        if (url.pathname === "/api/v2/auth/") return new Response(null, { status: 204 });
        const id = url.searchParams.get("id");
        if (id) return Response.json({ results: docs.filter((d) => d.id === id) });
        return Response.json({ results: url.searchParams.get("category") === "epub" ? docs : [] });
      });
      await worker.fetch(
        new Request(`${ORIGIN}/v1/readwise`, {
          method: "PUT",
          headers: { authorization: `Bearer ${sync.token}`, "content-type": "application/json" },
          body: JSON.stringify({ token: "rw-tok" }),
        }),
        env,
        makeCtx(),
      );
      await env.DB.prepare("UPDATE readwise SET connected_at = ?1, since = ?1 WHERE id = 1").bind(day(1)).run();
      const after = async () => {
        await pollFn(env);
        return {
          since: (await env.DB.prepare("SELECT since FROM readwise").first()).since,
          inbox: (await env.DB.prepare("SELECT readwise_id, state FROM inbox ORDER BY readwise_id").all()).results,
        };
      };
      const polls = [await after(), await after()];
      spy.mockRestore();
      return polls;
    };
    const blood = await runPoll(bloodWorker, pollBlood);
    expect(blood).toEqual(await runPoll(tsWorker, pollTs));
    expect(blood[0].since).toBe(day(11));
    expect(blood[0].inbox).toHaveLength(10);
  });

  it("refuses a body over 25 MB that came without a length", () => {
    const put = (bytes) =>
      transition(wasm, { kind: "sync", scope: ["sync"], method: "PUT", path: `/v1/covers/${BOOK_A}.png`, length: null, phase: "bytes", bytes });
    expect(put(26214401)[2][0]).toBe(413);
    expect(put(26214400)[0]).toBe("put");
  });

  it("keeps the first of two places with the same time", async () => {
    const kept = [];
    for (const worker of [tsWorker, bloodWorker]) {
      await clearStorage();
      const sync = await signInWith(worker, { scope: "sync", tick: ["sync"], resource: `${ORIGIN}/v1` });
      await env.DB.prepare("INSERT INTO books (id, title, author, format, chapters, added) VALUES (?, 'T', NULL, 'Epub', 9, 1)").bind(BOOK_A).run();
      for (const chapter of [3, 4]) {
        await worker.fetch(
          new Request(`${ORIGIN}/v1/books/${BOOK_A}/position`, {
            method: "PUT",
            headers: { authorization: `Bearer ${sync.token}`, "content-type": "application/json" },
            body: JSON.stringify({ chapter, fraction: 0.5, at: 1000 }),
          }),
          env,
          makeCtx(),
        );
      }
      kept.push(await env.DB.prepare("SELECT * FROM books").first());
    }
    expect(kept[1]).toEqual(kept[0]);
    expect(Object.values(kept[1])).toContain(3);
  });

  it("enforces full OAuth, PKCE, state, scope, audience, token replay/revocation, and XSS escaping", async () => {
    for (const [label, worker] of [
      ["ts", tsWorker],
      ["blood", bloodWorker],
    ]) {
      await clearStorage();
      const ctx = makeCtx();

      // 1. Non-owner Google accounts are always denied
      for (const badEmail of ["attacker@example.com", "owner+tag@example.com", "owner@example.com.evil.com", "owner@evil.com", "notowner@example.com"]) {
        const res = await signInWith(worker, { scope: "library:read", tick: ["library:read"], email: badEmail });
        expect(res.token, `${label}: ${badEmail} must not get a token`).toBeUndefined();
        expect(res.landed?.searchParams.get("error")).toBe("access_denied");
      }

      // A token for /v1 without the sync scope reads and writes nothing there
      const unscoped = await signInWith(worker, { scope: "library:read", tick: ["library:read"], resource: `${ORIGIN}/v1` });
      expect(unscoped.token).toBeTruthy();
      for (const [method, path] of [["GET", "/v1/library"], ["GET", "/v1/documents"], ["PUT", "/v1/documents/doc-1"]]) {
        const res = await worker.fetch(
          new Request(`${ORIGIN}${path}`, {
            method,
            headers: { authorization: `Bearer ${unscoped.token}` },
            body: method === "PUT" ? JSON.stringify({ text: "x", device: "d", saved_at: 1, base: 0 }) : undefined,
          }),
          env,
          ctx,
        );
        expect(res.status, `${label}: ${method} ${path}`).toBe(403);
      }

      // 2. Unverified email claim rejected (500)
      const unverified = await signInWith(worker, {
        scope: "library:read",
        tick: ["library:read"],
        claimsOverride: { email_verified: false },
      });
      expect(unverified.token).toBeUndefined();
      expect(unverified.callback?.status).toBe(500);

      // 3. Wrong nonce rejected (500)
      const wrongNonce = await signInWith(worker, {
        scope: "library:read",
        tick: ["library:read"],
        claimsOverride: { nonce: "forged-nonce" },
      });
      expect(wrongNonce.token).toBeUndefined();
      expect(wrongNonce.callback?.status).toBe(500);

      // 4. Expired Google ID token rejected (500)
      const expiredId = await signInWith(worker, {
        scope: "library:read",
        tick: ["library:read"],
        claimsOverride: { exp: Math.floor(Date.now() / 1000) - 60 },
      });
      expect(expiredId.token).toBeUndefined();
      expect(expiredId.callback?.status).toBe(500);

      // 5. OWNER_EMAIL unset -> 403 setup page with escaped HTML, no token
      const setup = await signInWith(worker, {
        scope: "library:read",
        tick: ["library:read"],
        email: "<script>alert(1)</script>@example.com",
        envOverride: { OWNER_EMAIL: "" },
      });
      expect(setup.callback?.status).toBe(403);
      const setupHtml = await setup.callback.text();
      expect(setupHtml).not.toContain("<script>");
      expect(setupHtml).toContain("&lt;script&gt;");
      expect(setup.callback.headers.get("x-frame-options")).toBe("DENY");
      expect(setup.callback.headers.get("content-security-policy")).toContain("frame-ancestors 'none'");

      // 6. XSS in client_name on consent page is escaped
      const xssSign = await signInWith(worker, {
        scope: "library:read",
        tick: ["library:read"],
        clientName: '"><script>alert(1)</script>',
      });
      expect(xssSign.consentHtml).not.toContain("<script>");
      expect(xssSign.consentHtml).toContain("&lt;script&gt;");

      // 7. Authorization code reuse rejected
      const replayCode = await worker.fetch(
        new Request(`${ORIGIN}/oauth/token`, {
          method: "POST",
          headers: { "content-type": "application/x-www-form-urlencoded" },
          body: new URLSearchParams({
            grant_type: "authorization_code",
            code: xssSign.code,
            client_id: xssSign.clientId,
            redirect_uri: REDIRECT,
            code_verifier: xssSign.verifier,
          }),
        }),
        env,
        ctx,
      );
      expect(replayCode.status).toBe(400);

      // 8. Replaying /google/callback with an already-used upstream state is rejected
      const replayCb = await worker.fetch(
        new Request(`${ORIGIN}/google/callback?code=google-code&state=${encodeURIComponent(xssSign.googleUrl.searchParams.get("state"))}`, {
          headers: { cookie: xssSign.googleCookie },
        }),
        env,
        ctx,
      );
      expect(replayCb.status).toBe(400);

      // 9. Missing cookie on /google/callback rejected
      const noCookieCb = await worker.fetch(
        new Request(`${ORIGIN}/google/callback?code=google-code&state=forged-state`),
        env,
        ctx,
      );
      expect(noCookieCb.status).toBe(400);

      // 10. Redirect URI mismatch on /authorize rejected
      const badRedirect = await worker.fetch(
        new Request(
          `${ORIGIN}/authorize?response_type=code&client_id=${xssSign.clientId}&redirect_uri=${encodeURIComponent("https://evil.example/steal")}&code_challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM&code_challenge_method=S256&state=s&scope=library:read`,
        ),
        env,
        ctx,
      );
      expect(badRedirect.status).toBe(400);
      expect(badRedirect.headers.get("location")).toBeNull();

      // 11. Wrong audience: MCP token cannot access /v1/library; sync token cannot access /mcp
      const syncSign = await signInWith(worker, {
        scope: "sync offline_access",
        tick: ["sync"],
        resource: `${ORIGIN}/v1`,
      });
      expect(syncSign.token).toBeTruthy();
      expect(syncSign.refreshToken).toBeTruthy();

      const mcpToSync = await worker.fetch(
        new Request(`${ORIGIN}/v1/library`, { headers: { authorization: `Bearer ${xssSign.token}` } }),
        env,
        ctx,
      );
      expect([401, 403]).toContain(mcpToSync.status);

      const syncToMcp = await worker.fetch(
        new Request(`${ORIGIN}/mcp`, {
          method: "POST",
          headers: { authorization: `Bearer ${syncSign.token}`, "content-type": "application/json" },
          body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "ping" }),
        }),
        env,
        ctx,
      );
      expect([401, 403]).toContain(syncToMcp.status);

      // 12. Refresh token rotation: after R0 -> R1 -> R2, R0 is invalid; and another client cannot use R1
      const refresh1 = await worker.fetch(
        new Request(`${ORIGIN}/oauth/token`, {
          method: "POST",
          headers: { "content-type": "application/x-www-form-urlencoded" },
          body: new URLSearchParams({
            grant_type: "refresh_token",
            refresh_token: syncSign.refreshToken,
            client_id: syncSign.clientId,
          }),
        }),
        env,
        ctx,
      );
      expect(refresh1.status).toBe(200);
      const refreshed1 = await refresh1.json();
      expect(refreshed1.access_token).toBeTruthy();

      // Another client cannot use this refresh token
      const wrongClientRefresh = await worker.fetch(
        new Request(`${ORIGIN}/oauth/token`, {
          method: "POST",
          headers: { "content-type": "application/x-www-form-urlencoded" },
          body: new URLSearchParams({
            grant_type: "refresh_token",
            refresh_token: refreshed1.refresh_token,
            client_id: xssSign.clientId,
          }),
        }),
        env,
        ctx,
      );
      expect(wrongClientRefresh.status).toBe(400);

      // Rotate again (R1 -> R2), after which R0 must be rejected
      const refresh2 = await worker.fetch(
        new Request(`${ORIGIN}/oauth/token`, {
          method: "POST",
          headers: { "content-type": "application/x-www-form-urlencoded" },
          body: new URLSearchParams({
            grant_type: "refresh_token",
            refresh_token: refreshed1.refresh_token,
            client_id: syncSign.clientId,
          }),
        }),
        env,
        ctx,
      );
      expect(refresh2.status).toBe(200);
      const refreshed = await refresh2.json();

      const oldRefreshRejected = await worker.fetch(
        new Request(`${ORIGIN}/oauth/token`, {
          method: "POST",
          headers: { "content-type": "application/x-www-form-urlencoded" },
          body: new URLSearchParams({
            grant_type: "refresh_token",
            refresh_token: syncSign.refreshToken,
            client_id: syncSign.clientId,
          }),
        }),
        env,
        ctx,
      );
      expect(oldRefreshRejected.status).toBe(400);

      // 13. Revocation (sign-out) via token endpoint invalidates access token & grant
      const revoke = await worker.fetch(
        new Request(`${ORIGIN}/oauth/token`, {
          method: "POST",
          headers: { "content-type": "application/x-www-form-urlencoded" },
          body: new URLSearchParams({ token: refreshed.access_token, client_id: syncSign.clientId }),
        }),
        env,
        ctx,
      );
      expect(revoke.status).toBe(200);
      const afterRevoke = await worker.fetch(
        new Request(`${ORIGIN}/v1/library`, { headers: { authorization: `Bearer ${refreshed.access_token}` } }),
        env,
        ctx,
      );
      expect(afterRevoke.status).toBe(401);
    }
  });

  it("handles hostile MIME emails (empty, huge, deep nesting, excess parts, invalid charsets, XSS) identically", async () => {
    const runMailSuite = async (worker) => {
      await clearStorage();
      const results = [];
      const deliver = async (name, { to = "read@tobygodat.com", from = "news@example.com", rawBytes, rawSize, messageId }) => {
        let rejected = null;
        let threw = false;
        const headers = new Headers();
        if (messageId) headers.set("message-id", messageId);
        const msg = {
          to,
          from,
          headers,
          rawSize: rawSize ?? rawBytes.byteLength,
          raw: new ReadableStream({
            start(c) {
              if (rawBytes.byteLength > 0) c.enqueue(rawBytes);
              c.close();
            },
          }),
          setReject(reason) {
            rejected = reason;
          },
        };
        const ctx = makeCtx();
        try {
          await worker.email(msg, env, ctx);
          await ctx.flush();
        } catch {
          threw = true;
        }
        results.push({ name, rejected, threw });
      };

      const enc = new TextEncoder();
      // 1. Wrong recipient
      await deliver("wrong-to", { to: "other@example.com", rawBytes: enc.encode("Subject: X\r\n\r\nHi") });
      // 2. Oversized > 10MB envelope
      await deliver("oversize-10mb", { rawBytes: enc.encode("Hi"), rawSize: 10 * 1024 * 1024 + 1 });
      // 3. Empty 0-byte body
      await deliver("empty-raw", { rawBytes: new Uint8Array(0) });
      // 4. Deep multipart nesting (> 256)
      let deep = 'Content-Type: multipart/mixed; boundary="b0"\r\n\r\n';
      for (let i = 0; i < 270; i++) {
        deep += `--b${i}\r\nContent-Type: multipart/mixed; boundary="b${i + 1}"\r\n\r\n`;
      }
      await deliver("deep-mime", { rawBytes: enc.encode(deep) });
      // 5. XSS in subject & sender name (must be escaped in generated HTML)
      await deliver("xss-mail", {
        rawBytes: enc.encode(
          'From: "<script>alert(1)</script>" <sender@example.com>\r\nSubject: </title><script>x()</script>\r\nDate: Thu, 26 Nov 2026 12:00:00 +0000\r\nMessage-ID: <xss-1@example.com>\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nHello <img src=x onerror=alert(1)>',
        ),
        messageId: "<xss-1@example.com>",
      });
      // 6. Broken UTF-8 bytes in plain body
      const badUtf8 = new Uint8Array([
        ...enc.encode("From: a@example.com\r\nSubject: BadBytes\r\nDate: Thu, 26 Nov 2026 12:00:00 +0000\r\nMessage-ID: <bad-1@example.com>\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n"),
        0xff,
        0xfe,
        0x80,
        0x41,
      ]);
      await deliver("bad-utf8", { rawBytes: badUtf8, messageId: "<bad-1@example.com>" });
      // 7. HTML body > 5MB -> stored as too_large
      const hugeHtml = `Subject: Huge\r\nDate: Thu, 26 Nov 2026 12:00:00 +0000\r\nMessage-ID: <huge-1@example.com>\r\nContent-Type: text/html; charset=utf-8\r\n\r\n<p>${"a".repeat(5 * 1024 * 1024 + 64)}</p>`;
      await deliver("huge-html-5mb", { rawBytes: enc.encode(hugeHtml), messageId: "<huge-1@example.com>" });

      const snap = await snapshotStorage();
      return { results, snap };
    };

    const tsOut = await runMailSuite(tsWorker);
    const blOut = await runMailSuite(bloodWorker);
    expect(blOut.results).toEqual(tsOut.results);
    expect(blOut.snap.db).toEqual(tsOut.snap.db);
    expect(blOut.snap.files).toEqual(tsOut.snap.files);
    // Verify XSS was escaped in stored held HTML (new senders wait in newsletter_held)
    const xssHeld = blOut.snap.db.newsletter_held.map((r) => r.html).filter((v) => v?.includes("&lt;script&gt;"));
    expect(xssHeld.length).toBeGreaterThan(0);
    for (const html of xssHeld) {
      expect(html).not.toContain("<script>");
    }

    // 8. Spoofed small rawSize with > 10 MB actual stream is rejected by Blood bounded reader
    const bigChunk = new Uint8Array(1024 * 1024);
    const spoofedMsg = {
      to: "read@tobygodat.com",
      from: "news@example.com",
      headers: new Headers(),
      rawSize: 100,
      raw: new ReadableStream({
        start(c) {
          for (let i = 0; i < 11; i++) c.enqueue(bigChunk);
          c.close();
        },
      }),
      setReject() {},
    };
    await expect(bloodWorker.email(spoofedMsg, env)).rejects.toThrow("Newsletter exceeded 10 MB.");
  });

  it("matches TypeScript on randomized and hostile newsletter approval flows", async () => {
    let seed = Number(env.SEED ?? 2026) >>> 0;
    const rand = (n) => {
      seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
      return seed % n;
    };
    const pick = (arr) => arr[rand(arr.length)];

    const addresses = [
      "ana@shore.example",
      "ANA@Shore.Example",
      "editor@paper.example",
      "daily@news.example",
      "spoof@bank.example",
      "bad address@evil.example",
      "ctrl\u202e@evil.example",
      "no-at-sign",
      `${"a".repeat(315)}@x.example`,
    ];
    const authHeaders = [
      (domain) => `Authentication-Results: mx.cloudflare.net; dmarc=pass header.from=${domain}\r\n`,
      () => `Authentication-Results: mx.cloudflare.net; dmarc=pass\r\n`,
      (domain) => `Authentication-Results: mx.cloudflare.net; dmarc=fail header.from=${domain}\r\n`,
      () => `Authentication-Results: mx.evil.example; dmarc=pass\r\n`,
      (domain) => `Authentication-Results: mx.cloudflare.net; spf=pass (x; dmarc=pass header.from=${domain})\r\n`,
      () => "",
    ];
    const subjects = [
      "Morning Tide",
      "Line 1\r\n\tLine 2\u202eHidden",
      "<script>alert(1)</script>",
      "  ",
      "X".repeat(600),
    ];
    const names = [
      '"Shore Letter"',
      "Line\u202eBreak\u0007Name",
      "<b>Bold</b>",
      "",
    ];
    const sharedIds = ["<shared-1@letters.example>", "<shared-2@letters.example>", null];

    const events = [];
    for (let i = 0; i < 120; i++) {
      const kind = rand(10);
      if (kind < 6) {
        const addr = pick(addresses);
        const domain = addr.includes("@") ? addr.split("@")[1].toLowerCase() : "evil.example";
        const auth = pick(authHeaders)(domain);
        const subj = pick(subjects);
        const name = pick(names);
        const mid = pick(sharedIds) ?? `<msg-${i}@letters.example>`;
        const groupFrom = rand(10) === 0;
        const twoFrom = rand(12) === 0;
        const oversizedHeld = rand(18) === 0;
        const body = oversizedHeld ? "x".repeat(1024 * 1024 + 128) : `Hello from ${i} <em>reader</em>.`;
        const fromLine = groupFrom
          ? `From: grp: eve@evil.example;\r\n`
          : `From: ${name ? `${name} <${addr}>` : addr}\r\n${twoFrom ? `From: extra@evil.example\r\n` : ""}`;
        const raw = `${auth}${fromLine}To: read@tobygodat.com\r\nSubject: ${subj}\r\nDate: Thu, 26 Nov 2026 12:00:00 +0000\r\nMessage-ID: ${mid}\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n${body}\r\n`;
        events.push({ type: "mail", envFrom: groupFrom ? addr : `bounce-${i}@mailer.example`, raw, mid });
      } else if (kind < 8) {
        events.push({
          type: "decide",
          address: pick(addresses.slice(0, 5)),
          verified: rand(2) === 0,
          state: pick(["approved", "blocked", "bogus"]),
        });
      } else if (kind === 8) {
        events.push({ type: "list" });
      } else {
        events.push({ type: "settle_first" });
      }
    }
    events.push({ type: "list" });

    await clearStorage();
    const syncAuth = await signInWith(tsWorker, { scope: "sync", tick: ["sync"], resource: `${ORIGIN}/v1` });
    const oauthEntries = [];
    for (const k of (await env.OAUTH_KV.list()).keys) {
      oauthEntries.push([k.name, await env.OAUTH_KV.get(k.name)]);
    }

    const runMailScenario = async (worker) => {
      await clearStorage();
      await Promise.all(oauthEntries.map(([k, v]) => env.OAUTH_KV.put(k, v)));
      const enc = new TextEncoder();
      const fixedNow = 1750000000000;
      let tick = 0;
      vi.useFakeTimers({ toFake: ["Date"], now: fixedNow });
      const trace = [];
      try {
        for (const ev of events) {
          vi.setSystemTime(fixedNow + ++tick * 1000);
          if (ev.type === "mail") {
            let rejected = null;
            let threw = null;
            const bytes = enc.encode(ev.raw);
            const msg = {
              to: "read@tobygodat.com",
              from: ev.envFrom,
              headers: new Headers({ "message-id": ev.mid }),
              rawSize: bytes.byteLength,
              raw: new ReadableStream({ start(c) { c.enqueue(bytes); c.close(); } }),
              setReject(reason) { rejected = reason; },
            };
            try { await worker.email(msg, env, makeCtx()); }
            catch (e) { threw = e instanceof Error ? e.message : String(e); }
            trace.push({ type: "mail", rejected, threw });
          } else if (ev.type === "decide") {
            const res = await worker.fetch(
              new Request(`${ORIGIN}/v1/newsletters`, {
                method: "POST",
                headers: { authorization: `Bearer ${syncAuth.token}`, "content-type": "application/json" },
                body: JSON.stringify({ address: ev.address, verified: ev.verified, state: ev.state }),
              }),
              env,
              makeCtx(),
            );
            trace.push({ type: "decide", status: res.status, body: await res.text() });
          } else if (ev.type === "list") {
            const res = await worker.fetch(
              new Request(`${ORIGIN}/v1/newsletters`, { headers: { authorization: `Bearer ${syncAuth.token}` } }),
              env,
              makeCtx(),
            );
            trace.push({ type: "list", status: res.status, body: await res.text() });
          } else if (ev.type === "settle_first") {
            const libRes = await worker.fetch(
              new Request(`${ORIGIN}/v1/library`, { headers: { authorization: `Bearer ${syncAuth.token}` } }),
              env,
              makeCtx(),
            );
            const lib = await libRes.json();
            const waiting = lib.incoming.find((x) => x.state === "waiting");
            if (waiting) {
              const fileRes = await worker.fetch(
                new Request(`${ORIGIN}/v1/incoming/${waiting.id}/file`, { headers: { authorization: `Bearer ${syncAuth.token}` } }),
                env,
                makeCtx(),
              );
              const fileText = await fileRes.text();
              const settleRes = await worker.fetch(
                new Request(`${ORIGIN}/v1/incoming/${waiting.id}`, {
                  method: "POST",
                  headers: { authorization: `Bearer ${syncAuth.token}`, "content-type": "application/json" },
                  body: JSON.stringify({ state: "imported", book_id: BOOK_A }),
                }),
                env,
                makeCtx(),
              );
              const afterRes = await worker.fetch(
                new Request(`${ORIGIN}/v1/incoming/${waiting.id}/file`, { headers: { authorization: `Bearer ${syncAuth.token}` } }),
                env,
                makeCtx(),
              );
              trace.push({ type: "settle", fileStatus: fileRes.status, fileLen: fileText.length, settleStatus: settleRes.status, afterStatus: afterRes.status });
            } else {
              trace.push({ type: "settle", none: true });
            }
          }
        }
        // Trigger daily purge cron after advancing clock 31 days
        vi.setSystemTime(fixedNow + 31 * 24 * 60 * 60 * 1000 + tick * 1000);
        const ctx = makeCtx();
        await worker.scheduled({ cron: "17 9 * * *", scheduledTime: Date.now(), noRetry() {} }, env, ctx);
        await ctx.flush();
      } finally {
        vi.useRealTimers();
      }
      return { trace, snap: await snapshotStorage() };
    };

    const tsRes = await runMailScenario(tsWorker);
    const blRes = await runMailScenario(bloodWorker);
    const mismatches = [];
    for (let i = 0; i < tsRes.trace.length; i++) {
      if (JSON.stringify(tsRes.trace[i]) !== JSON.stringify(blRes.trace[i])) {
        mismatches.push({ i, ev: events[i], ts: tsRes.trace[i], bl: blRes.trace[i] });
      }
    }
    console.log({ mailEvents: events.length, mismatches: mismatches.length });
    expect(mismatches.slice(0, 5)).toEqual([]);
    expect(blRes.snap).toEqual(tsRes.snap);
  }, 120_000);

  it("enforces build link path binding, expiry, unset tokens, /save multipart File rejection, and XSS escaping", async () => {
    await clearStorage();
    const ctx = makeCtx();

    // Unset BUILD_UPLOAD_TOKEN and SAVE_TOKEN refuse all requests
    const noBuildTok = await bloodWorker.fetch(
      new Request(`${ORIGIN}/builds?version=1.0&build=1`, {
        method: "POST",
        headers: { authorization: "Bearer test-upload-token" },
        body: "ipa",
      }),
      { ...env, BUILD_UPLOAD_TOKEN: "" },
      ctx,
    );
    expect(noBuildTok.status).toBe(401);
    expect(noBuildTok.headers.get("cache-control")).toBe("no-store");

    const noSaveTok = await bloodWorker.fetch(
      new Request(`${ORIGIN}/save`, {
        method: "POST",
        headers: { authorization: "Bearer test-save-token", "content-type": "application/json" },
        body: JSON.stringify({ url: "https://example.com" }),
      }),
      { ...env, SAVE_TOKEN: "" },
      ctx,
    );
    expect(noSaveTok.status).toBe(401);
    expect(noSaveTok.headers.get("cache-control")).toBe("no-store");

    // Upload a build, verify cross-path signature rejection
    const up = await bloodWorker.fetch(
      new Request(`${ORIGIN}/builds?version=1.0&build=42`, {
        method: "POST",
        headers: { authorization: "Bearer test-upload-token" },
        body: "ipa-bytes",
      }),
      env,
      ctx,
    );
    expect(up.status).toBe(201);
    const { id, url } = await up.json();
    const parsed = new URL(url);
    const qs = parsed.search;

    // Valid signature for /builds/:id must NOT work for manifest.plist, Inkling.ipa, or another id
    for (const wrongPath of [`/builds/${id}/manifest.plist`, `/builds/${id}/Inkling.ipa`, `/builds/${"0".repeat(32)}`]) {
      const r = await bloodWorker.fetch(new Request(`${ORIGIN}${wrongPath}${qs}`), env, ctx);
      expect(r.status).toBe(403);
      expect(r.headers.get("cache-control")).toBe("no-store");
    }

    // Multipart form to /save with File fields and XSS in URL/error
    const fd = new FormData();
    fd.append("token", "test-save-token");
    fd.append("url", new File(["https://example.com"], "u.txt"));
    for (const worker of [tsWorker, bloodWorker]) {
      const r = await worker.fetch(new Request(`${ORIGIN}/save`, { method: "POST", body: fd }), env, ctx);
      expect(r.status).toBe(400);
      expect(r.headers.get("x-frame-options")).toBe("DENY");
      expect(r.headers.get("cache-control")).toBe("no-store");
    }

    const xssForm = new URLSearchParams({
      token: "test-save-token",
      url: "https://example.com/a?x=<script>alert(1)</script>",
      html: "<p>hello</p>",
    });
    const xssRes = await bloodWorker.fetch(
      new Request(`${ORIGIN}/save`, {
        method: "POST",
        headers: { "content-type": "application/x-www-form-urlencoded" },
        body: xssForm,
      }),
      env,
      ctx,
    );
    expect(xssRes.status).toBe(201);
    const xssHtml = await xssRes.text();
    expect(xssHtml).not.toContain("<script>");
    expect(xssRes.headers.get("content-security-policy")).toContain("default-src 'none'");
  });

  it("handles malformed binary frames to ink_feed and ink_mail and interleaved concurrent requests without mixing state", async () => {
    // Malformed ink_feed frames (short, overflow header lengths, invalid UTF-8) never trap
    expect(() => invokeWasm(wasm, "ink_feed", new Uint8Array([1, 2, 3]))).toThrow("Invalid parser input");
    const badLen = new Uint8Array(12);
    new DataView(badLen.buffer).setUint32(0, 0xffffffff, true);
    expect(() => invokeWasm(wasm, "ink_feed", badLen)).toThrow("Invalid parser input");
    const badUtf8Frame = new Uint8Array(16);
    new DataView(badUtf8Frame.buffer).setUint32(0, 4, true);
    new DataView(badUtf8Frame.buffer).setUint32(4, 2, true);
    badUtf8Frame.set([0xff, 0xfe, 0xff, 0xfe, 0xff, 0xfe], 8);
    expect(invokeWasm(wasm, "ink_feed", badUtf8Frame)).toBeNull();

    // Concurrent interleaved requests across sync, MCP, builds, and /save never mix headers or state
    await clearStorage();
    const sync = await signInWith(bloodWorker, { scope: "sync", tick: ["sync"], resource: `${ORIGIN}/v1` });
    const mcp = await signInWith(bloodWorker, { scope: "library:read", tick: ["library:read"], resource: `${ORIGIN}/mcp` });
    const ctx = makeCtx();

    const results = await Promise.all([
      bloodWorker.fetch(
        new Request(`${ORIGIN}/v1/documents/conc-a`, {
          method: "PUT",
          headers: { authorization: `Bearer ${sync.token}`, "content-type": "application/json" },
          body: JSON.stringify({ text: "secret-a", saved_at: 100, device: "mac", base: 0 }),
        }),
        env,
        ctx,
      ),
      bloodWorker.fetch(
        new Request(`${ORIGIN}/v1/documents/conc-b`, {
          method: "PUT",
          headers: { authorization: `Bearer ${sync.token}`, "content-type": "application/json" },
          body: JSON.stringify({ text: "secret-b", saved_at: 200, device: "iphone", base: 0 }),
        }),
        env,
        ctx,
      ),
      bloodWorker.fetch(
        new Request(`${ORIGIN}/mcp`, {
          method: "POST",
          headers: { authorization: `Bearer ${mcp.token}`, "content-type": "application/json" },
          body: JSON.stringify({ jsonrpc: "2.0", id: 9, method: "tools/call", params: { name: "read_draft", arguments: {} } }),
        }),
        env,
        ctx,
      ),
      bloodWorker.fetch(
        new Request(`${ORIGIN}/builds/${"a".repeat(32)}?expires=1&signature=${"b".repeat(64)}`),
        env,
        ctx,
      ),
      bloodWorker.fetch(
        new Request(`${ORIGIN}/save`, {
          method: "POST",
          headers: { authorization: "Bearer wrong", "content-type": "application/json" },
          body: JSON.stringify({ url: "https://example.com" }),
        }),
        env,
        ctx,
      ),
    ]);
    expect(results.map((r) => r.status)).toEqual([200, 200, 403, 403, 401]);
    expect(results[0].headers.get("cache-control")).toBeNull();
    expect(results[3].headers.get("cache-control")).toBe("no-store");
    expect(results[4].headers.get("cache-control")).toBe("no-store");
    const docA = await env.DB.prepare("SELECT text, device FROM documents WHERE id = 'conc-a'").first();
    const docB = await env.DB.prepare("SELECT text, device FROM documents WHERE id = 'conc-b'").first();
    expect(docA).toEqual({ text: "secret-a", device: "mac" });
    expect(docB).toEqual({ text: "secret-b", device: "iphone" });
  });

  it("matches TypeScript on scheduled() feed polling with hostile redirects, broken XML, and daily purge cron", async () => {
    const runCron = async (worker) => {
      await clearStorage();
      await env.DB.batch([
        env.DB.prepare("INSERT INTO feeds (id, url, title, site_url, added_at, checked_at) VALUES (?, 'https://feeds.example/hostile.xml', 'Hostile', 'https://feeds.example/', 1000, 0)").bind("1".repeat(32)),
        env.DB.prepare("INSERT INTO feeds (id, url, title, site_url, added_at, checked_at) VALUES (?, 'https://feeds.example/broken.xml', 'Broken', 'https://feeds.example/', 1000, 1)").bind("2".repeat(32)),
        env.DB.prepare("INSERT INTO feeds (id, url, title, site_url, added_at, checked_at, etag) VALUES (?, 'https://feeds.example/notmod.xml', 'NotMod', 'https://feeds.example/', 1000, 2, '\"e1\"')").bind("3".repeat(32)),
      ]);
      const realFetch = globalThis.fetch;
      const spy = vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
        const u = input instanceof Request ? input.url : String(input);
        if (u === "https://feeds.example/hostile.xml") {
          return new Response(
            `<?xml version="1.0"?><rss version="2.0"><channel><title>Hostile</title><link>https://feeds.example/</link>
              <item><guid>private-link</guid><title>SSRF Item</title><link>https://feeds.example/redir-local</link><description>Fallback &lt;b&gt;text&lt;/b&gt;</description></item>
              <item><guid>big-item</guid><title>Big Item</title><link>https://feeds.example/big</link><description>Short</description></item>
            </channel></rss>`,
            { status: 200, headers: { "content-type": "application/rss+xml", etag: '"e2"' } },
          );
        }
        if (u === "https://feeds.example/redir-local") {
          return new Response(null, { status: 302, headers: { location: "http://169.254.169.254/latest/meta-data/" } });
        }
        if (u === "https://feeds.example/big") {
          return new Response("x", { status: 200, headers: { "content-type": "text/html", "content-length": "999999999999999999999" } });
        }
        if (u === "https://feeds.example/broken.xml") {
          return new Response("<html>not a feed</html>", { status: 200, headers: { "content-type": "text/html" } });
        }
        if (u === "https://feeds.example/notmod.xml") {
          return new Response(null, { status: 304 });
        }
        return realFetch(input, init);
      });
      vi.useFakeTimers({ toFake: ["Date"], now: 1750000000000 });
      const ctx = makeCtx();
      try {
        await worker.scheduled({ cron: "*/30 * * * *", scheduledTime: 1750000000000, noRetry() {} }, env, ctx);
        await ctx.flush();
        await worker.scheduled({ cron: "17 9 * * *", scheduledTime: 1750000000000, noRetry() {} }, env, ctx);
        await ctx.flush();
      } finally {
        vi.useRealTimers();
        spy.mockRestore();
      }
      return snapshotStorage();
    };

    const tsSnap = await runCron(tsWorker);
    const blSnap = await runCron(bloodWorker);
    expect(blSnap).toEqual(tsSnap);
    // Ensure metadata IP was never fetched and fallback inline article was staged safely
    expect(blSnap.db.incoming.length).toBe(2);
  });

  it("matches TypeScript on >= 5,000 seeded hostile requests across all routes, headers, bodies, and stored rows", async () => {
    const rawSeed = Number.parseInt(String(env.SEED ?? "1337"), 10);
    const initialSeed = Number.isFinite(rawSeed) ? rawSeed >>> 0 : 1337;
    const COUNT = 5200;

    function makeRng(seed0) {
      let s = seed0 >>> 0;
      return () => {
        s = (s + 0x6d2b79f5) >>> 0;
        let t = Math.imul(s ^ (s >>> 15), 1 | s);
        t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
        return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
      };
    }

    const rng = makeRng(initialSeed);
    const pick = (arr) => arr[Math.floor(rng() * arr.length)];
    const int = (n) => Math.floor(rng() * n);

    const methods = ["GET", "POST", "PUT", "DELETE", "PATCH", "HEAD", "OPTIONS"];
    const badIds = [
      "../secret",
      "..%2fbook%2f" + BOOK_A,
      "%2e%2e",
      "A".repeat(64),
      "a".repeat(63),
      "a".repeat(65),
      "g".repeat(64),
      "a".repeat(300),
      "' OR 1=1 --",
      '"; DROP TABLE books; --',
      "<script>alert(1)</script>",
      "bad id",
      "id\u0000x",
    ];
    const docIds = ["draft", "doc-1", "doc_2", "1700000000000", "a".repeat(64), "a".repeat(65), "../x", "bad.id", "' OR 1=1--"];
    const coverNames = [`${BOOK_A}.jpg`, `${BOOK_A}.png`, `${BOOK_A}.gif`, `${BOOK_A}.webp`, `${BOOK_A}.svg`, `${BOOK_A}.exe`, "bad.png", "../a.png"];
    const imgNames = ["0.png", "12.webp", "999.jpg", "0.svg", "a.png", "0.toolongext", "../1.png", "0..png"];
    const sqliStrings = [
      "' OR '1'='1",
      "'; DROP TABLE documents; --",
      '" UNION SELECT token FROM readwise --',
      "<script>alert(1)</script>",
      "hello\u0000world",
      "emoji \u{1F4DA} café",
      "   ",
      "",
      "x".repeat(600),
    ];
    const wrongValues = [null, true, false, -1, 1.5, Number.MAX_SAFE_INTEGER + 1, "42", "", [], {}, { a: 1 }];
    const hostileUrls = [
      "http://127.0.0.1/secret",
      "http://0x7f000001/a",
      "http://127.1/a",
      "http://2130706433/a",
      "http://0177.0.0.1/a",
      "http://localhost:8787/",
      "http://sub.localhost/",
      "http://printer.local/",
      "http://metadata.internal/",
      "http://169.254.169.254/latest/meta-data/",
      "http://10.0.0.1/",
      "http://172.16.0.1/",
      "http://172.31.255.255/",
      "http://192.168.1.1/",
      "http://100.64.0.1/",
      "http://100.127.255.255/",
      "http://0.0.0.0/",
      "http://[::1]/",
      "http://[::]/",
      "http://[fc00::1]/",
      "http://[fd12::1]/",
      "http://[fe80::1]/",
      "http://[::ffff:127.0.0.1]/",
      "file:///etc/passwd",
      "ftp://example.com/file",
      "javascript:alert(1)",
      "data:text/html,<script>alert(1)</script>",
      "not a url",
      "",
      "https://public.example/article",
      "https://public.example/redirect-private",
      "https://public.example/redirect-loop",
      "https://public.example/redirect-empty",
      "https://public.example/not-html",
      "https://public.example/status-500",
      "https://public.example/feed.xml",
      "https://public.example/discover.html",
      "https://public.example/big-cl",
    ];
    const brokenJson = ["", "{", "[]", "null", "123", '"str"', "true", '{"a":}', '{"a":1,}'];

    // Pre-generate COUNT deterministic request specs
    const specs = [];
    for (let i = 0; i < COUNT; i++) {
      const cat = int(14);
      if (cat === 0) {
        // / and unknown paths & auth boundaries
        const path = pick(["/", "/unknown", "/v1", "/v1/", "/v1/unknown", "/mcp/extra", "/builds", "/builds/bad", "/save/extra", "/.well-known/oauth-protected-resource/mcp", "/.well-known/oauth-protected-resource/v1"]);
        specs.push({ auth: pick(["none", "bad", "sync", "mcp", "mcp_draft"]), method: pick(methods), path });
      } else if (cat === 1) {
        // /v1/documents and /v1/documents/:id
        const id = pick(docIds);
        const method = pick(["GET", "PUT", "POST", "DELETE"]);
        const auth = pick(["sync", "sync", "sync", "none", "mcp", "bad"]);
        let body;
        if (method === "PUT" || method === "POST") {
          const mode = int(5);
          if (mode === 0) body = pick(brokenJson);
          else if (mode === 1) body = JSON.stringify({ text: pick(sqliStrings), saved_at: int(5000), device: pick(["mac", "iphone", pick(sqliStrings)]), base: int(4), ...(int(3) === 0 ? { deleted: pick([true, false, null, 1]) } : {}) });
          else if (mode === 2) body = JSON.stringify({ text: pick(wrongValues), saved_at: pick(wrongValues), device: pick(wrongValues), base: pick(wrongValues) });
          else if (mode === 3) {
            let deep = 1;
            for (let d = 0; d < 40; d++) deep = { k: deep };
            body = JSON.stringify({ text: "deep-" + i, saved_at: 1000 + i, device: "mac", base: 0, extra: deep });
          } else body = JSON.stringify({ text: "doc-" + i, saved_at: 1000 + i, device: "mac", base: int(3) });
        }
        specs.push({ auth, method, path: int(5) === 0 ? "/v1/documents" : `/v1/documents/${id}`, body, ct: "application/json" });
      } else if (cat === 2) {
        // /v1/books/:id, /file, /images/:name, /chapters/:n, /position
        const id = int(3) === 0 ? pick(badIds) : pick([BOOK_A, BOOK_B]);
        const sub = int(5);
        const auth = int(6) === 0 ? pick(["none", "mcp", "bad"]) : "sync";
        if (sub === 0) {
          const body = int(3) === 0
            ? pick(brokenJson)
            : JSON.stringify({
                title: int(4) === 0 ? pick(wrongValues) : pick(sqliStrings),
                author: int(3) === 0 ? pick(wrongValues) : pick([null, "Author"]),
                format: pick(["Epub", "Pdf", "Article", "Txt", 123, null]),
                chapters: int(3) === 0 ? pick(wrongValues) : int(3),
                added: int(3) === 0 ? pick(wrongValues) : 1000 + i,
                cover: pick([null, `${BOOK_A}.jpg`, "bad.png", 123]),
                source_url: pick([null, "https://example.com", 123]),
                ...(int(3) === 0 ? { inbox: pick([true, false, null, 1]) } : {}),
              });
          specs.push({ auth, method: pick(["PUT", "GET", "POST"]), path: `/v1/books/${id}`, body, ct: "application/json" });
        } else if (sub === 1) {
          specs.push({ auth, method: pick(["GET", "PUT", "DELETE"]), path: `/v1/books/${id}/file`, body: int(2) === 0 ? "book-bytes-" + i : undefined });
        } else if (sub === 2) {
          specs.push({ auth, method: pick(["GET", "PUT", "DELETE"]), path: `/v1/books/${id}/images/${pick(imgNames)}`, body: "img-" + i });
        } else if (sub === 3) {
          const ch = pick(["0", "1", "2", "-1", "abc", "00"]);
          const body = int(3) === 0 ? pick(brokenJson) : JSON.stringify({ title: int(4) === 0 ? pick(wrongValues) : "Ch " + ch, text: int(4) === 0 ? pick(wrongValues) : pick(sqliStrings) });
          specs.push({ auth, method: pick(["PUT", "GET"]), path: `/v1/books/${id}/chapters/${ch}`, body, ct: "application/json" });
        } else {
          const body = int(3) === 0
            ? pick(brokenJson)
            : JSON.stringify({
                chapter: int(3) === 0 ? pick(wrongValues) : int(5),
                fraction: int(3) === 0 ? pick(wrongValues) : pick([-0.1, 0, 0.5, 1, 1.1]),
                at: int(3) === 0 ? pick(wrongValues) : int(5000),
              });
          specs.push({ auth, method: pick(["PUT", "GET"]), path: `/v1/books/${id}/position`, body, ct: "application/json" });
        }
      } else if (cat === 3) {
        // /v1/covers/:name and /v1/library
        const auth = int(6) === 0 ? pick(["none", "mcp"]) : "sync";
        if (int(3) === 0) {
          specs.push({ auth, method: pick(["GET", "POST"]), path: "/v1/library" });
        } else {
          specs.push({ auth, method: pick(["GET", "PUT", "DELETE"]), path: `/v1/covers/${pick(coverNames)}`, body: "cover-" + i });
        }
      } else if (cat === 4) {
        // /v1/highlights and /v1/books/:id/highlights
        const auth = int(6) === 0 ? pick(["none", "mcp"]) : "sync";
        if (int(3) === 0) {
          specs.push({ auth, method: pick(["GET", "POST"]), path: "/v1/highlights" });
        } else {
          const id = int(3) === 0 ? pick(badIds) : pick([BOOK_A, BOOK_B]);
          const method = pick(["GET", "POST", "PUT"]);
          const item =
            int(3) === 0
              ? { chapter: pick(wrongValues), start: pick(wrongValues), end: pick(wrongValues), words: pick(wrongValues), made: pick(wrongValues) }
              : { chapter: int(3), start: int(100), end: 100 + int(100), words: pick(["quoted passage", pick(sqliStrings)]), note: pick([null, "", "note", 123]), made: 1700000000000 + i };
          const remItem =
            int(3) === 0
              ? { id: pick([...badIds, ...wrongValues]), at: pick(wrongValues) }
              : { id: pick([BOOK_A, BOOK_B, "a830a3775c746ec27fb3c526b42172887efe3aedfa7b24525514471e48b13f2f"]), at: 1700000000000 + int(1000) };
          const payload = { highlights: int(5) === 0 ? pick(wrongValues) : int(3) === 0 ? [] : [item] };
          if (int(2) === 0) payload.removed = int(5) === 0 ? pick(wrongValues) : [remItem];
          const body = int(4) === 0 ? pick(brokenJson) : JSON.stringify(payload);
          specs.push({ auth, method, path: `/v1/books/${id}/highlights`, body: method === "POST" ? body : undefined, ct: "application/json" });
        }
      } else if (cat === 5) {
        // /v1/inbox/:id and /v1/incoming/:id
        const auth = int(6) === 0 ? pick(["none", "mcp"]) : "sync";
        const kind = pick(["inbox", "incoming"]);
        const id = kind === "incoming" ? (int(2) === 0 ? pick(badIds) : INCOMING_A) : pick(["rw-1", "rw-missing", "../bad", "' OR 1=1"]);
        const isFile = int(2) === 0;
        const method = isFile ? pick(["GET", "POST"]) : pick(["POST", "GET"]);
        const body =
          method === "POST" && !isFile
            ? int(3) === 0
              ? pick(brokenJson)
              : JSON.stringify(
                  pick([
                    { state: "imported", book_id: BOOK_A },
                    { state: "imported", book_id: "bad" },
                    { state: "failed", error: pick(sqliStrings) },
                    { state: "failed", error: 123 },
                    { state: "unknown" },
                  ]),
                )
            : undefined;
        specs.push({ auth, method, path: isFile ? `/v1/${kind}/${id}/file` : `/v1/${kind}/${id}`, body, ct: "application/json" });
      } else if (cat === 6 || cat === 7) {
        // /mcp JSON-RPC (with library:read, draft:read, sync, none, bad)
        const auth = pick(["mcp", "mcp", "mcp_draft", "mcp_draft", "sync", "none", "bad"]);
        const method = int(10) === 0 ? pick(["GET", "PUT", "DELETE"]) : "POST";
        let body;
        const m = int(8);
        if (m === 0) body = pick(brokenJson);
        else if (m === 1) body = JSON.stringify({ jsonrpc: "2.0", id: pick([1, "abc", null, true, []]), method: pick(["initialize", "ping", "tools/list", "unknown/method", 123]) });
        else if (m === 2) body = JSON.stringify({ jsonrpc: "2.0", method: "notifications/initialized" });
        else if (m === 3) body = JSON.stringify({ jsonrpc: "2.0", id: 1 });
        else if (m === 4) {
          const toolName = pick(["list_books", "read_book", "search_library", "read_draft", "list_documents", "read_document", "list_highlights", "evil_tool"]);
          const args =
            toolName === "read_book"
              ? { book_id: pick([BOOK_A, "missing", 123, "' OR 1=1--"]), ...(int(2) === 0 ? { chapter: pick([0, 1, 99, -1, 1.5, null, "0"]) } : {}) }
              : toolName === "search_library"
                ? { query: pick(["hello", "ab", "a", "", "   ", '"OR 1=1', "café", 123]), limit: pick([1, 5, 0, -5, 999, 1.7, "10", null]), book_id: pick([undefined, BOOK_A, "missing", ""]) }
                : toolName === "read_document"
                  ? { document_id: pick(["draft", "doc-1", "missing", 123, "' OR 1=1--"]) }
                  : {};
          body = JSON.stringify({ jsonrpc: "2.0", id: i, method: "tools/call", params: int(6) === 0 ? pick(wrongValues) : { name: toolName, arguments: int(7) === 0 ? pick(wrongValues) : args } });
        } else if (m === 5) {
          body = JSON.stringify({ jsonrpc: "2.0", id: i, method: "initialize", params: pick([undefined, null, { protocolVersion: "2024-11-05" }, { protocolVersion: "1999-01-01" }, { protocolVersion: 123 }]) });
        } else if (m === 6) {
          let deep = { ok: true };
          for (let d = 0; d < 40; d++) deep = { a: deep };
          body = JSON.stringify({ jsonrpc: "2.0", id: i, method: "ping", params: deep });
        } else {
          body = JSON.stringify({ jsonrpc: "2.0", id: i, method: "tools/call", params: { name: "read_draft", arguments: {} } });
        }
        specs.push({ auth, method, path: "/mcp", body, ct: pick(["application/json", "text/plain", ""]) });
      } else if (cat === 8) {
        // /save and /v1/save (JSON & form, SSRF URLs, HTML, wrong tokens)
        const isPublic = int(2) === 0;
        const urlVal = pick(hostileUrls);
        if (isPublic) {
          const isForm = int(2) === 0;
          const tok = pick(["test-save-token", "test-save-token", "wrong-token", ""]);
          const method = int(8) === 0 ? pick(["GET", "PUT"]) : "POST";
          if (isForm) {
            const f = new URLSearchParams();
            if (int(3) !== 0) f.set("token", tok);
            f.set("url", urlVal);
            if (int(3) === 0) f.set("title", pick(sqliStrings));
            if (int(3) === 0) f.set("html", pick(["<p>Hi</p>", "", "<html><head></head><body><p>X</p></body></html>"]));
            specs.push({
              auth: int(3) === 0 ? "save_bearer" : "none",
              method,
              path: "/save",
              body: f.toString(),
              ct: "application/x-www-form-urlencoded",
            });
          } else {
            const body =
              int(4) === 0
                ? pick(brokenJson)
                : JSON.stringify({
                    url: int(5) === 0 ? pick(wrongValues) : urlVal,
                    ...(int(3) === 0 ? { title: pick(["Title", "", "   ", 123]) } : {}),
                    ...(int(3) === 0 ? { html: pick(["<p>Body</p>", "", 123]) } : {}),
                  });
            specs.push({
              auth: pick(["save_bearer", "save_bearer", "bad", "none"]),
              method,
              path: "/save",
              body,
              ct: pick(["application/json", "text/plain"]),
            });
          }
        } else {
          const body =
            int(4) === 0
              ? pick(brokenJson)
              : JSON.stringify({
                  url: urlVal,
                  ...(int(3) === 0 ? { html: pick(["<p>Synced</p>", "<html><body><p>A</p></body></html>", ""]) } : {}),
                  ...(int(3) === 0 ? { title: pick(["Page Title", ""]) } : {}),
                });
          specs.push({ auth: pick(["sync", "sync", "none", "mcp"]), method: "POST", path: "/v1/save", body, ct: "application/json" });
        }
      } else if (cat === 9) {
        // /v1/feeds and /v1/feeds/:id
        const auth = int(6) === 0 ? pick(["none", "mcp"]) : "sync";
        const sub = int(3);
        if (sub === 0) specs.push({ auth, method: pick(["GET", "PUT"]), path: "/v1/feeds" });
        else if (sub === 1) {
          const body = int(4) === 0 ? pick(brokenJson) : JSON.stringify({ url: pick(hostileUrls) });
          specs.push({ auth, method: "POST", path: "/v1/feeds", body, ct: "application/json" });
        } else {
          specs.push({ auth, method: pick(["DELETE", "GET", "POST"]), path: `/v1/feeds/${pick([FEED_A, "bad-feed", "a".repeat(32), "../x"])}` });
        }
      } else if (cat === 10) {
        // /v1/readwise
        const auth = int(6) === 0 ? pick(["none", "mcp"]) : "sync";
        const method = pick(["GET", "PUT", "DELETE", "POST"]);
        const body = method === "PUT" ? (int(3) === 0 ? pick(brokenJson) : JSON.stringify({ token: pick(["valid-rw", "bad-rw", "", "   ", 123]) })) : undefined;
        specs.push({ auth, method, path: "/v1/readwise", body, ct: "application/json" });
      } else if (cat === 11) {
        // /builds and /builds/:id/...
        const sub = int(4);
        if (sub === 0) {
          const qs = new URLSearchParams();
          const v = pick(["1.0.0", "1.0-beta", "", "bad/ver", "<script>", "a".repeat(33)]);
          const b = pick(["42", "1.2", "", "bad build", "a".repeat(33)]);
          if (v) qs.set("version", v);
          if (b) qs.set("build", b);
          specs.push({
            auth: pick(["build_bearer", "bad", "none"]),
            method: pick(["POST", "GET"]),
            path: `/builds?${qs}`,
            body: int(4) === 0 ? undefined : "fake-ipa-bytes",
          });
        } else {
          const id = pick(["a".repeat(32), "bad", "A".repeat(32), "../secret"]);
          const suffix = pick(["", "/manifest.plist", "/Inkling.ipa", "/other"]);
          const exp = pick(["9999999999", "1", "0", "abc", "", "99999999999999999999"]);
          const sig = pick(["b".repeat(64), "short", "G".repeat(64), ""]);
          specs.push({
            auth: "none",
            method: pick(["GET", "HEAD", "POST", "DELETE"]),
            path: `/builds/${id}${suffix}?expires=${encodeURIComponent(exp)}&signature=${encodeURIComponent(sig)}`,
          });
        }
      } else if (cat === 12) {
        // /authorize and /google/callback hostile params
        const sub = int(3);
        if (sub === 0) {
          specs.push({
            auth: "none",
            method: pick(["GET", "PUT", "DELETE"]),
            path: `/authorize?response_type=code&client_id=${encodeURIComponent(pick(["unknown", "<script>", ""]))}&redirect_uri=${encodeURIComponent(pick([REDIRECT, "https://evil.example/cb", "javascript:alert(1)"]))}&state=s`,
          });
        } else if (sub === 1) {
          specs.push({
            auth: "none",
            method: "POST",
            path: "/authorize",
            body: new URLSearchParams({ handle: pick(["bad-handle", "", "<script>"]), decision: pick(["allow", "deny", "other"]), scope: pick(["library:read", "draft:read", "sync", "admin"]) }).toString(),
            ct: "application/x-www-form-urlencoded",
          });
        } else {
          specs.push({
            auth: "none",
            method: "GET",
            path: `/google/callback?code=${encodeURIComponent(pick(["c", ""]))}&state=${encodeURIComponent(pick(["bad-state", ""]))}&error=${encodeURIComponent(pick(["", "access_denied"]))}`,
          });
        }
      } else {
        // /oauth/token and /oauth/register hostile requests
        const sub = int(2);
        if (sub === 0) {
          specs.push({
            auth: "none",
            method: "POST",
            path: "/oauth/token",
            body: new URLSearchParams({
              grant_type: pick(["authorization_code", "refresh_token", "client_credentials"]),
              code: pick(["forged-code", ""]),
              refresh_token: pick(["forged-rt", ""]),
              client_id: "unknown-client",
              code_verifier: "wrong",
            }).toString(),
            ct: "application/x-www-form-urlencoded",
          });
        } else {
          specs.push({
            auth: "none",
            method: "POST",
            path: "/oauth/register",
            body: pick([
              JSON.stringify({ client_name: "Bad", redirect_uris: ["javascript:alert(1)"] }),
              JSON.stringify({ client_name: "Bad", redirect_uris: ["http://evil.example/cb"] }),
              JSON.stringify({ client_name: "Bad", redirect_uris: [] }),
              "{bad",
            ]),
            ct: "application/json",
          });
        }
      }
    }

    const mockExternalFetch = () => {
      const realFetch = globalThis.fetch;
      return vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
        const u = input instanceof Request ? input.url : String(input);
        if (u === "https://readwise.io/api/v2/auth/") {
          const auth = new Headers(init?.headers).get("authorization");
          return new Response(null, { status: auth === "Token valid-rw" ? 204 : 401 });
        }
        if (u === "https://readwise.io/api/v2/highlights/") return Response.json({});
        if (u === "https://public.example/article") {
          return new Response("<html><head><title>Pub</title></head><body><p>Article text</p></body></html>", {
            status: 200,
            headers: { "content-type": "text/html; charset=utf-8" },
          });
        }
        if (u === "https://public.example/redirect-private") {
          return new Response(null, { status: 302, headers: { location: "http://127.0.0.1/admin" } });
        }
        if (u === "https://public.example/redirect-loop") {
          return new Response(null, { status: 302, headers: { location: "https://public.example/redirect-loop" } });
        }
        if (u === "https://public.example/redirect-empty") {
          return new Response(null, { status: 302 });
        }
        if (u === "https://public.example/not-html") {
          return new Response("PNG", { status: 200, headers: { "content-type": "image/png" } });
        }
        if (u === "https://public.example/status-500") {
          return new Response("err", { status: 500, headers: { "content-type": "text/html" } });
        }
        if (u === "https://public.example/feed.xml") {
          return new Response(
            '<?xml version="1.0"?><rss version="2.0"><channel><title>Example Feed</title><link>https://public.example/</link><item><guid>g1</guid><title>Post 1</title><link>https://public.example/p1</link><description>Short</description></item></channel></rss>',
            { status: 200, headers: { "content-type": "application/rss+xml" } },
          );
        }
        if (u === "https://public.example/discover.html") {
          return new Response(
            '<html><head><link rel="alternate" type="application/rss+xml" href="/feed.xml"></head><body>Hi</body></html>',
            { status: 200, headers: { "content-type": "text/html" } },
          );
        }
        if (u === "https://public.example/big-cl") {
          return new Response("x", { status: 200, headers: { "content-type": "text/html", "content-length": "999999999999999999999" } });
        }
        return realFetch(input, init);
      });
    };

    // Seed identical initial database & KV state and obtain shared OAuth tokens
    await clearStorage();
    const syncAuth = await signInWith(tsWorker, { scope: "sync", tick: ["sync"], resource: `${ORIGIN}/v1` });
    const mcpAuth = await signInWith(tsWorker, { scope: "library:read", tick: ["library:read"], resource: `${ORIGIN}/mcp` });
    const mcpDraftAuth = await signInWith(tsWorker, { scope: "library:read draft:read", tick: ["library:read", "draft:read"], resource: `${ORIGIN}/mcp` });

    // Preserve OAuth KV entries across the two runs so both Workers accept the exact same tokens
    const oauthEntries = [];
    for (const k of (await env.OAUTH_KV.list()).keys) {
      oauthEntries.push([k.name, await env.OAUTH_KV.get(k.name)]);
    }

    const seedData = async () => {
      await clearStorage();
      await Promise.all(oauthEntries.map(([k, v]) => env.OAUTH_KV.put(k, v)));
      await env.FILES.put(`book/${BOOK_A}`, "parsed-book-a");
      await env.FILES.put(`inbox/rw-1`, "rw-file-1");
      await env.FILES.put(`incoming/${INCOMING_A}`, "<p>incoming</p>");
      await env.DB.batch([
        env.DB.prepare("INSERT INTO books (id, title, author, format, chapters, cover, added, chapter, fraction, position_at, source_url, inbox) VALUES (?, 'Test Book', 'Author', 'Epub', 1, NULL, 1000, 0, 0.25, 1000, NULL, 0)").bind(BOOK_A),
        env.DB.prepare("INSERT INTO chapters (book_id, n, title, text) VALUES (?, 0, 'Chapter One', 'Hello world café testing search library passage.')").bind(BOOK_A),
        env.DB.prepare("INSERT INTO documents (id, text, saved_at, device, version, deleted) VALUES ('draft', '# Initial Draft\nBody text.', 1700000000000, 'mac', 1, 0)"),
        env.DB.prepare("INSERT INTO inbox (readwise_id, title, author, category, state, bytes, error, book_id, received_at) VALUES ('rw-1', 'Inbox Book', NULL, 'epub', 'waiting', 9, NULL, NULL, 1000)"),
        env.DB.prepare("INSERT INTO incoming (id, source, destination, url, title, dedup_key, state, bytes, received_at) VALUES (?, 'save', 'queue', 'https://public.example/old', 'Old', 'save:old', 'waiting', 15, 1000)").bind(INCOMING_A),
      ]);
    };

    const runAll = async (worker) => {
      await seedData();
      const spy = mockExternalFetch();
      const fixedNow = 1750000000000;
      vi.useFakeTimers({ toFake: ["Date"], now: fixedNow });
      const outputs = [];
      const ctx = makeCtx();

      try {
        for (const spec of specs) {
          const headers = new Headers();
          if (spec.ct) headers.set("content-type", spec.ct);
          if (spec.auth === "sync") headers.set("authorization", `Bearer ${syncAuth.token}`);
          else if (spec.auth === "mcp") headers.set("authorization", `Bearer ${mcpAuth.token}`);
          else if (spec.auth === "mcp_draft") headers.set("authorization", `Bearer ${mcpDraftAuth.token}`);
          else if (spec.auth === "save_bearer") headers.set("authorization", "Bearer test-save-token");
          else if (spec.auth === "build_bearer") headers.set("authorization", "Bearer test-upload-token");
          else if (spec.auth === "bad") headers.set("authorization", "Bearer invalid-token");

          const init = { method: spec.method, headers };
          if (spec.body !== undefined && spec.method !== "GET" && spec.method !== "HEAD") {
            init.body = spec.body;
          }
          const res = await worker.fetch(new Request(`${ORIGIN}${spec.path}`, init), env, ctx);
          const text = await res.text();
          // Normalize random build IDs on 201 POST /builds responses
          const normalizedBody =
            spec.path.startsWith("/builds?") && res.status === 201
              ? JSON.stringify({ hasId: Boolean(JSON.parse(text).id), hasUrl: JSON.parse(text).url.startsWith(`${ORIGIN}/builds/`) })
              : text;
          outputs.push({ status: res.status, headers: pickHeaders(res), body: normalizedBody });
        }
        await ctx.flush();
      } finally {
        vi.useRealTimers();
        spy.mockRestore();
      }
      const snap = await snapshotStorage();
      // R2 build keys are random per upload; compare count & metadata sorted by version/build
      snap.builds = snap.builds.map(({ size, version, build }) => ({ size, version, build })).toSorted((a, b) => `${a.version}:${a.build}`.localeCompare(`${b.version}:${b.build}`));
      return { outputs, snap };
    };

    const tsRun = await runAll(tsWorker);
    const blRun = await runAll(bloodWorker);

    const mismatches = [];
    for (let i = 0; i < specs.length; i++) {
      const a = tsRun.outputs[i];
      const b = blRun.outputs[i];
      if (a.status !== b.status || JSON.stringify(a.headers) !== JSON.stringify(b.headers) || a.body !== b.body) {
        mismatches.push({ i, spec: specs[i], ts: a, blood: b });
      }
    }
    const summary = {};
    for (const m of mismatches) {
      const k = `${m.spec.method} ${m.spec.path.split("?")[0].replace(/[0-9a-f]{32,64}/g, ":id")} | ts=${m.ts.status} bl=${m.blood.status}`;
      summary[k] = (summary[k] ?? 0) + 1;
    }
    console.log({ seed: initialSeed, requests: specs.length, mismatches: mismatches.length, summary });
    expect(mismatches.slice(0, 5)).toEqual([]);
    expect(blRun.snap).toEqual(tsRun.snap);
  }, 120_000);
});
