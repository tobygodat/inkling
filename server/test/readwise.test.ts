import { applyD1Migrations, reset } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { afterEach, describe, expect, it, vi } from "vitest";
import { poll } from "../src/readwise";
import { bearer, call, signIn } from "./signin";

const TOKEN = "readwise-token";

interface Doc {
  id: string;
  title: string;
  category: string;
  saved_at: string;
  updated_at: string;
  bytes?: number;
  /** Where its file is, when not on S3. */
  file?: string;
}

/** Readwise's API and its S3 links, answering from `docs`. */
function fakeReadwise(docs: Doc[]) {
  const real = globalThis.fetch;

  return vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
    const url = new URL(input instanceof Request ? input.url : String(input));
    const auth = new Headers(init?.headers ?? (input instanceof Request ? input.headers : undefined)).get("authorization");

    if (url.hostname === "readwise.io") {
      if (auth !== `Token ${TOKEN}`) return new Response(null, { status: 401 });

      if (url.pathname === "/api/v2/auth/") return new Response(null, { status: 204 });
      const id = url.searchParams.get("id");
      const category = url.searchParams.get("category");
      const after = url.searchParams.get("updatedAfter");

      const raw = url.searchParams.get("withRawSourceUrl");

      const results = docs.flatMap((d) =>
        (id ? d.id === id : d.category === category && Date.parse(d.updated_at) > Date.parse(after ?? ""))
          ? [{ ...d, raw_source_url: raw ? (d.file ?? `https://s3.example/${d.id}`) : undefined }]
          : [],
      );

      return Response.json({ count: results.length, nextPageCursor: null, results });
    }

    if (url.pathname === "/moved") return new Response(null, { status: 302, headers: { location: "http://127.0.0.1/private" } });

    if (url.hostname === "s3.example" || url.hostname === "127.0.0.1") {
      const bytes = docs.find((d) => url.pathname === `/${d.id}`)?.bytes ?? 11;

      return new Response(bytes > 1000 ? "x" : "epub-bytes!", { headers: { "content-length": String(bytes) } });
    }

    return real(input, init);
  });
}

afterEach(() => vi.restoreAllMocks());

describe("Readwise", () => {
  it("takes uploads into the inbox on the 30-minute poll, and a device settles them", async () => {
    const { token } = await signIn({ scope: "sync", tick: ["sync"], resource: "http://localhost/v1" });
    const later = new Date(Date.now() + 60_000).toISOString();

    const docs: Doc[] = [
      { id: "epub1", title: "Mrs Dalloway", category: "epub", saved_at: later, updated_at: later },
      { id: "huge1", title: "An Atlas", category: "pdf", saved_at: later, updated_at: later, bytes: 30 * 1024 * 1024 },
    ];

    fakeReadwise(docs);

    const wrong = await call("/v1/readwise", bearer(token!, { method: "PUT", body: JSON.stringify({ token: "nope" }) }));
    expect(wrong.status).toBe(400);
    const linked = await call("/v1/readwise", bearer(token!, { method: "PUT", body: JSON.stringify({ token: TOKEN }) }));
    expect(await linked.json()).toMatchObject({ connected: true });
    // The token is kept sealed, never as it was typed.
    const stored = await env.DB.prepare("SELECT token FROM readwise").first<{ token: string }>();
    expect(stored!.token).not.toContain(TOKEN);

    expect((await call("/readwise/webhook", { method: "POST", body: "{}" })).status).not.toBe(200);
    await poll(env);
    await vi.waitFor(async () => {
      const kept = await env.DB.prepare("SELECT readwise_id, state FROM inbox").all<{ readwise_id: string; state: string }>();
      expect(Object.fromEntries(kept.results.map((i) => [i.readwise_id, i.state]))).toEqual({ epub1: "waiting", huge1: "too_large" });
    });
    const waiting = async () => (await (await call("/v1/library", bearer(token!))).json<{ inbox: { readwise_id: string }[] }>()).inbox.map((i) => i.readwise_id);
    expect(await waiting()).toEqual(["epub1"]);

    expect(await (await call("/v1/inbox/epub1/file", bearer(token!))).text()).toBe("epub-bytes!");
    const settled = await call("/v1/inbox/epub1", bearer(token!, { method: "POST", body: JSON.stringify({ state: "imported", book_id: "cd".repeat(32) }) }));
    expect(settled.status).toBe(200);
    expect((await call("/v1/inbox/epub1/file", bearer(token!))).status).toBe(404);
    expect(await waiting()).toEqual([]);
  });

  it("passes over documents saved before the link", async () => {
    const before = new Date(Date.now() - 86_400_000).toISOString();
    const after = new Date(Date.now() + 120_000).toISOString();
    fakeReadwise([
      { id: "old1", title: "Read again", category: "epub", saved_at: before, updated_at: after },
      { id: "new2", title: "Orlando", category: "epub", saved_at: after, updated_at: after },
    ]);
    await poll(env);
    const ids = (await env.DB.prepare("SELECT readwise_id FROM inbox").all<{ readwise_id: string }>()).results.map((r) => r.readwise_id);
    expect(ids).toContain("new2");
    expect(ids).not.toContain("old1");
    const since = await env.DB.prepare("SELECT since FROM readwise").first<{ since: string }>();
    // Past both, so neither is looked at again.
    expect(since!.since).toBe(after);
  });

  it("takes files only from public addresses, and carries on with the rest", async () => {
    await reset();
    await applyD1Migrations(env.DB, env.TEST_MIGRATIONS);
    const { token } = await signIn({ scope: "sync", tick: ["sync"], resource: "http://localhost/v1" });
    const later = new Date(Date.now() + 60_000).toISOString();
    const doc = { title: "A book", category: "epub", saved_at: later, updated_at: later };

    fakeReadwise([
      { ...doc, id: "private", file: "http://127.0.0.1/private" },
      { ...doc, id: "moved", file: "https://s3.example/moved" },
      { ...doc, id: "public" },
    ]);
    await call("/v1/readwise", bearer(token!, { method: "PUT", body: JSON.stringify({ token: TOKEN }) }));
    await poll(env);

    const { results } = await env.DB.prepare("SELECT readwise_id, state FROM inbox WHERE readwise_id IN ('private', 'moved', 'public') ORDER BY readwise_id").all();
    expect(results).toEqual([
      { readwise_id: "moved", state: "failed" },
      { readwise_id: "private", state: "failed" },
      { readwise_id: "public", state: "waiting" },
    ]);
  });
});
