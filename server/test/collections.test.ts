import { env } from "cloudflare:workers";
import { beforeEach, describe, expect, it } from "vitest";
import { bearer, call, signIn } from "./signin";

let cached = "";

async function device() {
  cached ||= (await signIn({ scope: "sync offline_access", tick: ["sync"], resource: "http://localhost/v1" })).token ?? "";

  return cached;
}

const send = async (method: string, body?: string) => call("/v1/collections", bearer(await device(), { method, body }));

const shelf = (name: string, pieces = 1) => ({
  version: 1,
  sorting: true,
  sorting_at: 0,
  collections: [{ id: "a", name, made: 1, later: "kept" }],
  members: Array.from({ length: pieces }, (_, i) => ({ collection: "a", item: `piece ${i} 📚`, inside: true, by_hand: false, at: 5, why: "dough, oven" })),
});

const put = async (base: number, what: ReturnType<typeof shelf>) => send("PUT", JSON.stringify({ base, shelf: what }));
const rows = async () => (await env.DB.prepare("SELECT version, part FROM collection_parts ORDER BY part").all()).results;

describe("the collections", () => {
  beforeEach(async () => {
    await env.DB.prepare("DELETE FROM collection_parts").run();
  });

  it("starts empty, and gives back what a device wrote", async () => {
    expect(await (await send("GET")).json()).toEqual({ version: 0, shelf: null });
    expect(await (await put(0, shelf("Design"))).json()).toEqual({ version: 1 });
    expect(await (await send("GET")).json()).toEqual({ version: 1, shelf: shelf("Design") });
  });

  it("refuses a write on an older version and says what is there", async () => {
    await put(0, shelf("Design"));
    expect((await put(1, shelf("Food"))).status).toBe(200);

    for (const base of [0, 1, 7]) {
      const refused = await put(base, shelf("Lost"));
      expect(refused.status).toBe(409);
      expect(await refused.json()).toEqual({ version: 2, shelf: shelf("Food") });
    }
  });

  it("takes only one of several writes at once, whole", async () => {
    // Of different lengths, so parts of one could be left among another's.
    const sent = [shelf("One", 12_000), shelf("Two", 6000), shelf("Three")];
    const answers = await Promise.all(sent.map(async (s) => put(0, s)));
    expect(answers.map((a) => a.status).toSorted((a, b) => a - b)).toEqual([200, 409, 409]);
    expect(await (await send("GET")).json()).toEqual({ version: 1, shelf: sent[answers.findIndex((a) => a.status === 200)] });
  });

  it("keeps a shelf longer than one row, and nothing of it after a shorter one", async () => {
    const long = shelf("Everything", 12_000);
    expect((await put(0, long)).status).toBe(200);
    expect((await rows()).length).toBeGreaterThan(1);
    expect(await (await send("GET")).json()).toEqual({ version: 1, shelf: long });
    expect((await put(1, shelf("Little"))).status).toBe(200);
    expect(await rows()).toEqual([{ version: 2, part: 0 }]);
  });

  it("turns down what isn't a shelf, one too large, and anyone not signed in", async () => {
    expect((await send("PUT", "{")).status).toBe(400);
    expect((await send("PUT", '{"base":0,"shelf":{"version":2}}')).status).toBe(400);
    expect((await send("PUT", " ".repeat(8 * 1024 * 1024 + 1))).status).toBe(413);
    expect((await call("/v1/collections")).status).toBe(401);
    expect(await rows()).toEqual([]);
  });
});
