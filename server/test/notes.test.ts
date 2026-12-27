import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import { bearer, call, signIn, tool } from "./signin";

interface Node {
  id: string;
  parent: string;
  name: string;
  folder: boolean;
  version: number;
  hash: string;
  reading: number | null;
  editing: number | null;
  trash: string;
  draft: boolean;
}

type Body = Parameters<typeof JSON.stringify>[0];

let cached = "";

async function device() {
  cached ||= (await signIn({ scope: "sync offline_access", tick: ["sync"], resource: "http://localhost/v1" })).token ?? "";

  return cached;
}

const send = async (method: string, path: string, body?: Body) =>
  call(path, bearer(await device(), { method, body: body === undefined ? undefined : JSON.stringify(body) }));

async function push(...changes: Body[]) {
  const answer = await send("POST", "/v1/notes", { device: "mac-1", changes });
  expect(answer.status, await answer.clone().text()).toBe(200);

  return answer.json<{ notes: Node[]; refused: string[] }>();
}

async function pull(after = "0.") {
  const notes = new Map<string, Node>();
  let next = after;

  for (;;) {
    const page = await (await send("GET", `/v1/notes?after=${next}`)).json<{ notes: Node[]; next: string; more: boolean }>();

    for (const n of page.notes) notes.set(n.id, n);
    ({ next } = page);

    if (!page.more) return { notes, next };
  }
}

async function textOf(id: string, version: number) {
  const { texts } = await (await send("POST", "/v1/notes/texts", { texts: [{ id, version }] })).json<{ texts: { text: string | null }[] }>();

  return texts[0]?.text;
}

const note = (id: string, name: string, body: string, more: Record<string, Body> = {}) => ({
  id,
  folder: false,
  name,
  at: 10,
  text: { body, base: 0, saved_at: 10 },
  ...more,
});

const folder = (id: string, name: string, more: Record<string, Body> = {}) => ({ id, folder: true, name, at: 10, ...more });
const drafts = async () => (await send("GET", "/v1/documents")).json<{ id: string; version: number; deleted: boolean }[]>();
const draft = async (id: string) => (await send("GET", `/v1/documents/${id}`)).json<{ text: string; version: number; deleted: boolean }>();

/** A save by one of the older apps. */
const old = async (id: string, base: number, text: string, deleted = false) => send("PUT", `/v1/documents/${id}`, { text, base, saved_at: 50, device: "iphone-1", deleted });

describe("folders of notes", () => {
  it("gives another device what changed, and refuses a text made on an older one", async () => {
    // The note comes before its folder.
    await push(note("n1", "Essay.md", "one", { parent: "f1" }), folder("f1", "Essays"));
    const { notes, next } = await pull();
    expect(notes.get("n1")).toMatchObject({ parent: "f1", name: "Essay.md", version: 1, trash: "", draft: false });
    expect((await pull(next)).notes.size).toBe(0);

    await push({ id: "n1", folder: false, at: 20, text: { body: "two", base: 1, saved_at: 20 } });
    const stale = await push({ id: "n1", folder: false, at: 30, name: "Renamed.md", text: { body: "three", base: 1, saved_at: 30 } });
    expect(stale.refused).toEqual(["n1"]);
    expect(stale.notes[0]).toMatchObject({ name: "Renamed.md", version: 2 });
    expect(await textOf("n1", 1)).toBe("one");
    expect(await textOf("n1", 2)).toBe("two");
    expect(await textOf("n1", 9)).toBeNull();
    // The same words again, as when the answer was lost, are no conflict.
    expect(await push({ id: "n1", folder: false, at: 30, text: { body: "two", base: 1, saved_at: 20 } })).toMatchObject({ refused: [], notes: [{ version: 2 }] });
    expect([...(await pull(next)).notes.keys()]).toEqual(["n1"]);
  });

  it("keeps names apart in any case, swaps two, and never puts a folder inside itself", async () => {
    await push(folder("a", "A"), folder("b", "B"), note("x", "Straße.md", "x"), note("y", "STRASSE.md", "y", { at: 11 }));
    let { notes } = await pull();
    expect(notes.get("x")?.name).toBe("Straße.md");
    expect(notes.get("y")?.name).toBe("STRASSE 2.md");

    await push({ id: "x", folder: false, at: 20, name: "STRASSE 2.md" }, { id: "y", folder: false, at: 20, name: "Straße.md" });
    await push({ id: "a", folder: true, at: 20, parent: "b" });
    await push({ id: "b", folder: true, at: 21, parent: "a" });
    // The later move wins, whoever comes first.
    await push({ id: "x", folder: false, at: 40, parent: "a" });
    await push({ id: "x", folder: false, at: 30, parent: "b" });
    ({ notes } = await pull());
    expect(notes.get("x")).toMatchObject({ name: "STRASSE 2.md", parent: "a" });
    expect(notes.get("y")?.name).toBe("Straße.md");
    expect(notes.get("a")?.parent).toBe("b");
    expect(notes.get("b")?.parent).toBe("");
    expect((await send("POST", "/v1/notes", { device: "m", changes: [folder("bad", "../up")] })).status).toBe(400);
  });

  it("keeps an edit over a deletion, with the folders it is in", async () => {
    await push(folder("t1", "Outer"), folder("t2", "Inner", { parent: "t1" }), note("t3", "Kept.md", "k", { parent: "t2" }), note("t4", "Gone.md", "g", { parent: "t2" }));
    const all = ["t1", "t2", "t3", "t4"].map((id) => ({ id, folder: id < "t3", at: 20, trash: { group: "t1", seen: id < "t3" ? 0 : 1 } }));
    await push(...all);
    expect([...(await pull()).notes.values()].filter((n) => n.trash === "t1")).toHaveLength(4);
    await push({ id: "t3", folder: false, at: 15, text: { body: "edited offline", base: 1, saved_at: 15 } });
    let { notes } = await pull();
    expect(["t1", "t2", "t3", "t4"].map((id) => notes.get(id)?.trash)).toEqual(["", "", "", "t1"]);

    // One that didn't know of the edit, or of a note put there since, takes away neither.
    await push(...all);
    ({ notes } = await pull());
    expect(["t1", "t2", "t3", "t4"].map((id) => notes.get(id)?.trash)).toEqual(["", "", "", "t1"]);
    await push({ id: "t4", folder: false, at: 30, restore: true });
    expect((await pull()).notes.get("t4")).toMatchObject({ trash: "", parent: "t2" });
  });

  it("takes the stricter of two agent settings made at once", async () => {
    const none = { reading: null, editing: null };
    await push(folder("r", "Rules"));
    await push({ id: "r", folder: true, at: 20, rule: { reading: 1, editing: 2, was: none } });
    await push({ id: "r", folder: true, at: 21, rule: { reading: 1, editing: 1, was: none } });
    expect((await pull()).notes.get("r")).toMatchObject({ reading: 1, editing: 1 });
    await push({ id: "r", folder: true, at: 22, rule: { reading: null, editing: 2, was: { reading: 1, editing: 1 } } });
    expect((await pull()).notes.get("r")).toMatchObject({ reading: null, editing: 2 });
    await push({ id: "", folder: true, at: 20, rule: { reading: 1, editing: 0, was: none } });
    expect((await pull()).notes.get("")).toMatchObject({ reading: 1, editing: 0 });
    await push({ id: "", folder: true, at: 20, rule: { ...none, was: { reading: 1, editing: 0 } } });
  });

  it("keeps the older apps' drafts in step both ways, and hides them from agents until a folder is opened", async () => {
    await old("1700", 0, "# On/keeping: accounts\n\nWords");
    const agent = (await signIn({ scope: "library:read draft:read", tick: ["library:read", "draft:read"] })).token ?? "";
    expect(await tool(agent, "read_document", { document_id: "1700" })).toMatchObject({ text: expect.stringContaining("Words") });

    expect((await pull()).notes.get("1700")).toMatchObject({ name: "On keeping accounts.md", version: 1, draft: true });
    expect(await tool(agent, "read_document", { document_id: "1700" })).toMatchObject({ isError: true });
    await push(folder("open", "Open"), { id: "1700", folder: false, at: 60, parent: "open" });
    await push({ id: "open", folder: true, at: 60, rule: { reading: 1, editing: null, was: { reading: null, editing: null } } });
    expect(await tool(agent, "read_document", { document_id: "1700" })).toMatchObject({ text: expect.stringContaining("Words") });

    await push({ id: "1700", folder: false, at: 70, text: { body: "new app", base: 1, saved_at: 70 } });
    expect(await draft("1700")).toMatchObject({ text: "new app", version: 2 });
    expect((await old("1700", 1, "stale")).status).toBe(409);
    await old("1700", 2, "old app");
    expect((await pull()).notes.get("1700")).toMatchObject({ version: 3, parent: "open" });
    expect(await textOf("1700", 3)).toBe("old app");

    await push({ id: "1700", folder: false, at: 80, trash: { group: "1700", seen: 3 } });
    expect(await draft("1700")).toMatchObject({ deleted: true, text: "old app" });
    await push({ id: "1700", folder: false, at: 81, restore: true });
    expect(await draft("1700")).toMatchObject({ deleted: false, text: "old app" });
    await old("1700", (await draft("1700")).version, "", true);
    expect((await pull()).notes.get("1700")?.trash).toBe("1700");

    await push(note("fresh", "Fresh.md", "from the new app", { draft: true }), note("hidden", "Hidden.md", "h"));
    const listed = (await drafts()).map((d) => d.id);
    expect(listed).toContain("fresh");
    expect(listed).not.toContain("hidden");
    // The same id made on both sides before they met: both texts stay, on both sides.
    await old("hidden", 0, "Unrelated words");
    const { notes } = await pull();
    const met = [...notes.values()].filter((n) => ["Hidden.md", "Unrelated words.md"].includes(n.name) && n.draft);
    expect(met).toHaveLength(2);
    expect(await draft("hidden")).toMatchObject({ text: "h" });
  });

  it("takes a text longer than a row, or with a zero in it, and pages through thousands", async () => {
    const long = `a${"😀".repeat(900_000)}`;
    await push(note("long", "Long.md", long, { draft: true }), note("zero", "Zero.md", "a\0b"));
    expect(await textOf("long", 1)).toBe(long);
    expect(await textOf("zero", 1)).toBe("a\0b");
    expect((await pull()).notes.get("long")?.draft).toBe(false);

    for (let page = 0; page < 6; page += 1) {
      await push(...Array.from({ length: 200 }, (_, i) => note(`p${page}-${i}`, `P ${page} ${i}.md`, "p")));
    }

    expect([...(await pull()).notes.keys()].filter((id) => id.startsWith("p"))).toHaveLength(1200);
  });

  it("settles changes sent at the same moment one after another", async () => {
    await push(note("race", "Race.md", "0"));

    const results = await Promise.all(
      Array.from({ length: 6 }, async (_, i) => push({ id: "race", folder: false, at: 20, text: { body: `edit ${i}`, base: 1, saved_at: 20 } }, note(`race-${i}`, "Same name.md", "s"))),
    );

    expect(results.filter((r) => r.refused.length === 0)).toHaveLength(1);
    const { notes } = await pull();
    expect(notes.get("race")?.version).toBe(2);
    expect(new Set([...notes.values()].flatMap((n) => (n.id.startsWith("race-") ? [n.name] : []))).size).toBe(6);
    const { results: rows } = await env.DB.prepare("SELECT count(*) AS n FROM notes WHERE trash = '' AND id <> '' GROUP BY parent, key HAVING n > 1").all();
    expect(rows).toEqual([]);
  });
});
