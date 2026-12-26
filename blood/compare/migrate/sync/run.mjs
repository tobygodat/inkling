#!/usr/bin/env node
// The original client and the Blood one against one local Worker: taking turns, at once, in each
// other's folders, and with everything that can go wrong. Run build.sh first.
//   node run.mjs [--only name] [--seeds 40] [--seed 7] [--steps 60]
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { parseArgs } from "node:util";
import { Device, Killed } from "./devices.mjs";
import { sleep, startWorker } from "./world.mjs";

const { values: flags } = parseArgs({ options: { only: { type: "string" }, seeds: { type: "string", default: "40" }, seed: { type: "string" }, steps: { type: "string", default: "60" } } });
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "inkling-migrate-sync-"));
process.on("exit", () => fs.rmSync(tmp, { recursive: true, force: true }));
for (const signal of ["SIGINT", "SIGTERM"]) process.on(signal, () => process.exit(1));
const worker = await startWorker(tmp);
const sha = (b) => crypto.createHash("sha256").update(b).digest("hex");
const PICTURES = JSON.parse(execFileSync("python3", ["-c", `
import base64, json, struct, sys, zipfile, zlib
def png(w, h, c):
    def chunk(k, d): return struct.pack(">I", len(d)) + k + d + struct.pack(">I", zlib.crc32(k + d))
    return b"\\x89PNG\\r\\n\\x1a\\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress((b"\\0" + bytes(c) * w) * h)) + chunk(b"IEND", b"")
def epub(path, title, n):
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("mimetype", "application/epub+zip")
        z.writestr("META-INF/container.xml", '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0"><rootfiles><rootfile full-path="b.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
        items = "".join(f'<item id="c{i}" href="c{i}.xhtml" media-type="application/xhtml+xml"/>' for i in range(n))
        z.writestr("b.opf", f'<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="u"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>{title}</dc:title><dc:creator>Made Up</dc:creator><dc:identifier id="u">{title}</dc:identifier><meta name="cover" content="cv"/></metadata><manifest><item id="cv" href="cover.png" media-type="image/png" properties="cover-image"/><item id="pic" href="pic.png" media-type="image/png"/>{items}</manifest><spine>' + "".join(f'<itemref idref="c{i}"/>' for i in range(n)) + '</spine></package>')
        z.writestr("cover.png", png(300, 450, (90, 60, 40)))
        z.writestr("pic.png", png(200, 100, (10, 60, 140)))
        for i in range(n):
            z.writestr(f"c{i}.xhtml", f'<html xmlns="http://www.w3.org/1999/xhtml"><body><h1>Part {i + 1}</h1><p>The café kept its lamps lit on day {i}. ' + "A quiet sentence follows another. " * 20 + '</p>' + ('<p><img src="pic.png" alt="Sea"/></p>' if i == 0 else "") + '</body></html>')
for i in range(3): epub(f"{sys.argv[1]}/book{i}.epub", f"Made-up Book {i}", 3 + i)
print(json.dumps({"icon": base64.b64encode(png(64, 64, (200, 30, 30))).decode(), "lead": base64.b64encode(png(800, 400, (30, 90, 60))).decode()}))
`, tmp]).toString());
const picture = (name) => Buffer.from(PICTURES[name], "base64");
const PAGES = { "https://pics.example/icon.png": picture("icon"), "https://pics.example/lead.png": picture("lead") };
const page = (title, { art = true, words = "The tide rose across the salt marsh while curlews called along the channel. " } = {}) =>
  `<html><head><title>${title}</title>${art ? '<link rel="icon" href="https://pics.example/icon.png"><meta property="og:image" content="https://pics.example/lead.png">' : ""}</head><body><article><h1>${title}</h1><p>${words.repeat(12)}</p><p>${title} ends here, in the evening. ${words.repeat(4)}</p></article></body></html>`;

// ---------------------------------------------------------------------------------------------
// What must hold whenever two devices have caught up
// ---------------------------------------------------------------------------------------------

const QUIET = /^(GET |POST \/oauth\/token)/u;

/** Syncs until nothing moves, then checks both devices and the server hold the same. */
async function converge(t, { rounds = 3, exact = true } = {}) {
  for (const d of t.devices) d.fault = () => undefined;
  for (let i = 0; i < rounds; i++) for (const d of t.devices) await d.sync();
  for (const d of t.devices) {
    d.requests = [];
    const r = await d.sync();
    assert.deepEqual(r.touched, [], `${d.name} (${d.engine}) still changes documents`);
    if (exact) assert.deepEqual(d.requests.filter((q) => !QUIET.test(q)), [], `${d.name} (${d.engine}) isn't settled`);
  }
  await check(t);
}

/** Artwork whose upload was cut short is asked for again a day later, by both apps alike. */
async function aDayLater(t) {
  for (const d of t.devices) {
    const images = path.join(d.dir, "library/images");
    for (const id of fs.existsSync(images) ? fs.readdirSync(images) : []) {
      const file = path.join(images, id, "artwork-sync.json");
      if (fs.existsSync(file)) fs.writeFileSync(file, JSON.stringify({ ...JSON.parse(fs.readFileSync(file, "utf8")), checked: 0 }));
    }
  }
  // Four a sync.
  await converge(t, { rounds: 5, exact: false });
}

async function check(t) {
  const [a, b] = t.devices;
  assert.deepEqual(a.documents(), b.documents(), "documents differ");
  const rows = Object.fromEntries((await worker.sql("SELECT * FROM documents WHERE deleted = 0")).map((r) => [r.id, r]));
  const listed = Object.fromEntries((await worker.sql("SELECT * FROM books")).map((r) => [r.id, r]));
  const kept = Object.groupBy(await worker.sql("SELECT book_id, chapter, start_byte AS start, end_byte AS end, words, made FROM highlights ORDER BY chapter, start_byte, made"), (h) => h.book_id);
  const gone = Object.groupBy(await worker.sql("SELECT book_id, id, at FROM highlight_removals ORDER BY id"), (h) => h.book_id);
  for (const d of t.devices) {
    const docs = d.documents(), who = `${d.name} (${d.engine})`;
    assert.deepEqual(Object.fromEntries(Object.entries(rows).map(([id, r]) => [id, r.text]).sort(([x], [y]) => (x < y ? -1 : 1))), docs, `${who} differs from the server`);
    const { documents } = d.json("sync.json");
    assert.deepEqual(documents, Object.fromEntries(Object.entries(docs).map(([id, text]) => [id, { version: rows[id].version, hash: sha(text) }])), `${who}: sync.json`);
    for (const id of Object.keys(docs)) assert.equal(Number(fs.statSync(d.file(id), { bigint: true }).mtimeNs / 1000000n), rows[id].saved_at, `${who}: the date of ${id}`);
    assert.deepEqual(d.index().map((e) => e.id).sort(), Object.keys(listed).sort(), `${who}: books`);
    for (const e of d.index()) {
      const r = listed[e.id];
      assert.deepEqual([e.title, e.author, e.format, e.chapters, e.cover, e.position_at], [r.title, r.author, r.format, r.chapters, r.cover, r.position_at], `${who}: ${e.title}`);
      assert.deepEqual([e.position.chapter, Math.fround(e.position.fraction)], [r.chapter, Math.fround(r.fraction)], `${who}: place in ${e.title}`);
      // Two devices that import the same waiting page each keep their own second, as the original does.
      assert.ok(Math.abs(e.added - r.added) < 60, `${who}: when ${e.title} was added`);
      const marks = d.marks(e.id);
      assert.deepEqual(marks.highlights, (kept[e.id] ?? []).map(({ book_id, ...h }) => h), `${who}: highlights of ${e.title}`);
      assert.deepEqual([...(marks.removed ?? [])].sort((x, y) => (x.id < y.id ? -1 : 1)), (gone[e.id] ?? []).map(({ id, at }) => ({ id, at })), `${who}: removals of ${e.title}`);
    }
  }
}

/** The hour a page was fetched, as its stored page says it. */
const CLOCK = /\d{4}-\d\d-\d\dT[\d:.]+Z/gu;

/** Everything a device holds, without clocks and made-up ids, to compare one engine's with the other's. */
function holds(d, texts = true) {
  const files = [];
  const walk = (dir) => {
    for (const f of fs.existsSync(dir) ? fs.readdirSync(dir, { withFileTypes: true }) : []) {
      const at = path.join(dir, f.name), rel = path.relative(d.dir, at);
      if (f.isDirectory()) walk(at);
      else if (rel === "library/library.json" || rel.startsWith("documents/") || rel === "sync.json") continue;
      else if (rel.startsWith("library/highlights/")) files.push([rel, d.marks(f.name.slice(0, -5)).highlights.map((h) => [h.chapter, h.start, h.end, h.words]), (d.marks(f.name.slice(0, -5)).removed ?? []).length]);
      else if (rel.endsWith("artwork-sync.json")) files.push([rel, { ...JSON.parse(fs.readFileSync(at, "utf8")), checked: 0 }]);
      else files.push([rel, sha(/\.(html|json)$/u.test(rel) ? fs.readFileSync(at, "utf8").replace(CLOCK, "") : fs.readFileSync(at))]);
    }
  };
  walk(d.dir);
  const entries = d.index().map(({ added, opened, position_at, archived, ...e }) => ({ ...e, archived: archived > 0, moved_at: position_at > 0 })).sort((x, y) => (x.id < y.id ? -1 : 1));
  return { files: files.sort(([x], [y]) => (x < y ? -1 : 1)), entries, documents: texts ? Object.values(d.documents()).sort() : [] };
}

const marksJson = (highlights) => JSON.stringify({ highlights });
/** A highlight of `words` where the stored chapter has them. */
function markIn(d, id, chapter, words, made = Date.now()) {
  const text = d.json(`library/books/${id}.json`).chapters[chapter].text;
  const start = Buffer.byteLength(text.slice(0, text.indexOf(words)));
  assert.ok(text.includes(words), `no "${words}" in the chapter`);
  return { chapter, start, end: start + Buffer.byteLength(words), words, made };
}
const entry = (d, id) => d.index().find((e) => e.id === id);

// ---------------------------------------------------------------------------------------------
// Scenarios. Each runs with every pairing of engines on devices A and B.
// ---------------------------------------------------------------------------------------------

const TEXTS = ["# Plain\n\nA line.", "", "\n", "no newline", "Windows\r\nlines\r\n", "Naïve café — “quotes” 🫖 e\u0301 \u200b", "tab\there \\ \"slash\" \u0001\u001f\u007f\u2028", "\ufeffwith a mark", "x".repeat(300_000)];
const scenarios = {
  async "taking turns"({ a, b, converge }) {
    for (const [i, text] of TEXTS.entries()) await (i % 2 ? a : b).do("write", { id: `10${i}`, text });
    await converge();
    assert.deepEqual(Object.values(a.documents()), TEXTS);
    for (let i = 0; i < 6; i++) {
      const [x, y] = i % 2 ? [a, b] : [b, a];
      await x.do("write", { id: "100", text: `# Turn ${i}` });
      await x.sync();
      await y.sync();
      assert.equal(y.text("100"), `# Turn ${i}`);
    }
    await a.do("remove", { id: "103" });
    await converge();
    assert.equal(b.text("103"), null);
  },

  async "the same draft changed on both"({ a, b, converge }) {
    await a.do("write", { id: "1", text: "one" });
    await converge();
    for (let i = 0; i < 3; i++) {
      await a.do("write", { id: "1", text: `from A ${i}` });
      await b.do("write", { id: "1", text: `from B ${i}` });
      await (i % 2 ? a : b).sync();
      await (i % 2 ? b : a).sync();
      await converge();
      const all = Object.values(a.documents());
      assert.ok(all.includes(`from A ${i}`) && all.includes(`from B ${i}`), "both are kept");
    }
    // The same words on both is no conflict.
    const before = Object.keys(a.documents()).length;
    await a.do("write", { id: "1", text: "alike" });
    await b.do("write", { id: "1", text: "alike" });
    // Each app leaves its own file's date alone here, so only the same moment settles to one date.
    const now = Math.floor(Date.now() / 1000);
    for (const d of [a, b]) fs.utimesSync(d.file("1"), now, now);
    await converge();
    assert.equal(Object.keys(a.documents()).length, before);
  },

  async "a delete against an edit"({ a, b, converge }) {
    for (const id of ["1", "2", "3", "4"]) await a.do("write", { id, text: `draft ${id}` });
    await converge();
    await a.do("remove", { id: "1" });
    await b.do("write", { id: "1", text: "edited on B" });
    await a.sync();
    await a.do("write", { id: "2", text: "edited on A" });
    await b.do("remove", { id: "2" });
    await a.do("remove", { id: "3" });
    await b.do("remove", { id: "3" });
    await b.sync();
    await a.do("remove", { id: "4" });
    await a.sync();
    await a.do("write", { id: "4", text: "written again" });
    await converge();
    assert.deepEqual(a.documents(), { 1: "edited on B", 2: "edited on A", 4: "written again" });
  },

  async "a keystroke while a sync is away"({ a, b, converge }) {
    for (const id of ["1", "2", "3"]) await a.do("write", { id, text: `draft ${id}` });
    await converge();
    for (const [x, y] of [[a, b], [b, a]]) {
      await x.do("write", { id: "1", text: `${x.name} went first` });
      await x.do("write", { id: "2", text: `${x.name} went first, held` });
      await x.sync();
      await y.sync({ between: () => y.do("write", { id: "1", text: `typed on ${y.name}` }), held: ["2"] });
      assert.equal(y.text("1"), `typed on ${y.name}`);
      assert.notEqual(y.text("2"), `${x.name} went first, held`);
      await converge();
      assert.ok(Object.values(x.documents()).includes(`typed on ${y.name}`) && Object.values(x.documents()).includes(`${x.name} went first`));
    }
    // One open here isn't taken away under the writer.
    await a.do("remove", { id: "3" });
    await a.sync();
    await b.sync({ open: "3" });
    assert.equal(b.text("3"), "draft 3");
    await converge();
    assert.equal(b.text("3"), null);
  },

  async "a day offline"({ a, b, converge }) {
    for (const id of ["1", "2", "3", "4"]) await a.do("write", { id, text: `draft ${id}` });
    const book = await a.do("add", { path: `${tmp}/book0.epub` });
    await converge();
    for (const d of [a, b]) {
      d.fault = () => "offline";
      const before = d.signIn_();
      assert.equal((await d.trySync()).error, "Inkling's server couldn't be reached.");
      await d.do("write", { id: "1", text: `offline on ${d.name}` });
      await d.do("write", { id: `new-${d.name}`, text: `new on ${d.name}` });
      await d.do("position", { id: book, chapter: d === a ? 0 : 2, fraction: 0.5 });
      await d.do("mark", { id: book, new: marksJson([markIn(d, book, d === a ? 0 : 1, "A quiet sentence")]), gone: marksJson([]) });
      assert.equal((await d.trySync()).ok, false);
      assert.deepEqual(d.signIn_(), before);
    }
    await a.do("remove", { id: "2" });
    await b.do("remove", { id: "3" });
    await converge();
    const all = Object.values(a.documents()).sort();
    assert.deepEqual(all, ["draft 4", "new on A", "new on B", "offline on A", "offline on B"]);
    assert.equal(a.marks(book).highlights.length, 2);
    assert.deepEqual(entry(a, book).position, { chapter: 2, fraction: 0.5 });
  },

  async "books, places, highlights and shelves"({ a, b, converge }) {
    a.pages = b.pages = PAGES;
    const books = [];
    for (let i = 0; i < 3; i++) books.push(await (i % 2 ? b : a).do("add", { path: `${tmp}/book${i}.epub` }));
    const art = await a.do("page", { url: "https://shore.example/marsh", html: page("Marsh & Morning") });
    const plain = await b.do("page", { url: "https://hill.example/a?b=1", html: page("Hill", { art: false }) });
    await b.do("inbox", { id: plain, on: true });
    await converge();
    assert.ok(entry(b, art).icon && entry(b, art).picture && entry(a, books[1]).cover);
    assert.equal(entry(a, plain).inbox, true);
    for (const d of [a, b]) {
      const first = markIn(d, books[0], 1, "café kept its lamps");
      await d.do("mark", { id: books[0], new: marksJson([first, markIn(d, books[0], 0, "quiet")]), gone: marksJson([]) });
      await d.do("position", { id: books[0], chapter: 1, fraction: d === a ? 0.25 : 0.75 });
      await d.do("mark", { id: art, new: marksJson([markIn(d, art, 0, d === a ? "curlews" : "salt marsh")]), gone: marksJson([]) });
      await d.sync();
      await sleep(2);
    }
    await a.do("archive", { id: books[1], on: true });
    await converge();
    assert.deepEqual(entry(a, books[0]).position, { chapter: 1, fraction: 0.75 });
    assert.equal(a.marks(books[0]).highlights.length, 2);
    // Taken away on one while the other marks more, then made again.
    const quiet = a.marks(books[0]).highlights.find((h) => h.words === "quiet");
    await a.do("mark", { id: books[0], new: marksJson([]), gone: marksJson([quiet]) });
    await b.do("mark", { id: books[0], new: marksJson([markIn(b, books[0], 2, "another")]), gone: marksJson([]) });
    await converge();
    assert.deepEqual(b.marks(books[0]).highlights.map((h) => h.words), ["café kept its lamps", "another"]);
    await b.do("mark", { id: books[0], new: marksJson([{ ...quiet, made: 5 }]), gone: marksJson([]) });
    await converge();
    assert.ok(a.marks(books[0]).highlights.some((h) => h.words === "quiet"), "made again, it stays");
    assert.ok(entry(a, books[1]).archived > 0);
  },

  async "clocks that agree to the millisecond"({ a, b, engines, converge }) {
    const book = await a.do("add", { path: `${tmp}/book0.epub` });
    await a.sync();
    await b.sync();
    const at = Date.now();
    for (const d of [a, b]) {
      await d.close();
      const index = d.index();
      Object.assign(index[0], { position: { chapter: d === a ? 0 : 2, fraction: 0.5 }, position_at: at });
      d.setIndex(index);
      const h = markIn(d, book, 0, "quiet", at), other = markIn(d, book, 0, "lamps", at);
      const id = sha(`${book}\n0\n${h.start}\n${h.end}\nquiet`);
      fs.mkdirSync(path.join(d.dir, "library/highlights"), { recursive: true });
      // Made here in the very millisecond it was taken away there.
      fs.writeFileSync(path.join(d.dir, "library/highlights", `${book}.json`), JSON.stringify(d === a ? { highlights: [h, other] } : { highlights: [other], removed: [{ id, at }] }));
      await d.open(engines[d.name]);
      await d.do("write", { id: "1", text: `tied on ${d.name}` });
      fs.utimesSync(d.file("1"), at / 1000, at / 1000);
    }
    for (let i = 0; i < 3; i++) for (const d of [a, b]) await d.sync();
    for (const d of [a, b]) {
      assert.deepEqual(Object.values(d.documents()).sort(), ["tied on A", "tied on B"]);
      assert.deepEqual(d.marks(book).highlights.map((h) => h.words), ["lamps"]);
      assert.equal(entry(d, book).position_at, at);
    }
    const [stored] = await worker.sql("SELECT chapter, fraction FROM books WHERE id = ?", book);
    if ([a, b].some((d) => entry(d, book).position.chapter !== stored.chapter)) {
      console.log(`tie   [${a.engine}, ${b.engine}] same-millisecond places differ until the next move: chapters ${entry(a, book).position.chapter}, ${entry(b, book).position.chapter}, Worker ${stored.chapter}`);
    }
    // One place read later settles it.
    await a.do("position", { id: book, chapter: 1, fraction: 0.1 });
    await converge();
    assert.deepEqual(entry(b, book).position, entry(a, book).position);
  },

  async "the server lost what it had"({ a, b, converge }) {
    for (const id of ["1", "2", "3"]) await a.do("write", { id, text: `draft ${id}` });
    await a.do("write", { id: "1", text: "second" });
    const book = await a.do("add", { path: `${tmp}/book1.epub` });
    await a.do("mark", { id: book, new: marksJson([markIn(a, book, 0, "lamps")]), gone: marksJson([]) });
    await a.do("position", { id: book, chapter: 1, fraction: 0.5 });
    await converge();
    for (const table of ["documents", "books", "chapters", "highlights"]) await worker.sql(`DELETE FROM ${table}`);
    await b.do("write", { id: "2", text: "edited after the loss" });
    await converge();
    assert.ok(["second", "draft 3", "edited after the loss"].every((x) => Object.values(a.documents()).includes(x)));
    assert.equal(b.marks(book).highlights.length, 1);
    // Lost and counted back up to the same version with other words.
    const [{ version }] = await worker.sql("SELECT version FROM documents WHERE id = '3'");
    await worker.sql("UPDATE documents SET text = 'someone else''s', saved_at = 5 WHERE id = '3' AND version = ?", version);
    await converge();
    assert.ok(["draft 3", "someone else's"].every((x) => Object.values(b.documents()).includes(x)));
    // Put back to an older version.
    await a.do("write", { id: "1", text: "second, again" });
    await converge();
    await worker.sql("UPDATE documents SET version = 1, text = 'old' WHERE id = '1'");
    await converge();
    assert.ok(["second, again", "old"].every((x) => Object.values(b.documents()).includes(x)));
  },

  async "a sync.json that is gone or broken"({ a, b, converge, engines }) {
    for (const id of ["1", "2"]) await a.do("write", { id, text: `draft ${id}` });
    await converge();
    for (const [i, bad] of [null, "", "{\"device\":\"m", "{}", "{\"documents\":{\"1\":{\"version\":1}}}", "\u0000\u0000"].entries()) {
      const d = i % 2 ? a : b;
      await d.close();
      if (bad === null) fs.rmSync(path.join(d.dir, "sync.json")); else fs.writeFileSync(path.join(d.dir, "sync.json"), bad);
      await d.open(engines[d.name]);
      await d.do("write", { id: "1", text: `again ${i}` });
      await converge();
      assert.ok(Object.values(a.documents()).includes(`again ${i}`));
      assert.equal(a.text("2"), "draft 2");
      assert.match(d.json("sync.json").device, /^(mac|phone)-/u);
    }
  },

  async "files that can't be read"({ a, b }) {
    for (const id of ["1", "2", "3"]) await a.do("write", { id, text: `draft ${id}` });
    const book = await a.do("add", { path: `${tmp}/book0.epub` });
    for (const d of [a, b, a]) await d.sync();
    const broken = Buffer.from([0x23, 0x20, 0xff, 0xfe, 0x41]);
    fs.writeFileSync(b.file("1"), broken);
    fs.chmodSync(b.file("2"), 0);
    await a.do("write", { id: "1", text: "new on A" });
    await a.do("write", { id: "2", text: "new on A" });
    for (const d of [a, b, a, b, a]) await d.sync();
    assert.deepEqual(fs.readFileSync(b.file("1")), broken, "left alone");
    fs.chmodSync(b.file("2"), 0o644);
    assert.equal(b.text("2"), "draft 2");
    assert.deepEqual(a.documents(), { 1: "new on A", 2: "new on A", 3: "draft 3" }, "nothing unreadable is taken for deleted");
    await b.sync();
    assert.equal(b.text("2"), "new on A");
    // A book whose stored file is broken holds up nothing else.
    const other = await b.do("add", { path: `${tmp}/book1.epub` });
    fs.writeFileSync(path.join(b.dir, "library/books", `${other}.json`), "{");
    await b.do("write", { id: "4", text: "after it" });
    const r = await b.sync();
    assert.match(r.problems.join(), /Made-up Book 1 didn't go up/u);
    await a.sync();
    assert.equal(a.text("4"), "after it");
    assert.deepEqual(a.index().map((e) => e.id), [book]);
  },

  async "saved pages, feeds, letters and Readwise"({ a, b, converge }) {
    a.pages = b.pages = PAGES;
    const feed = (n) => `<rss version="2.0"><channel><title>The Shore &amp; Flats</title><link>https://shore.example/</link>${Array.from({ length: n }, (_, i) => `<item><guid>g${i}</guid><title>Item ${i}</title><link>https://shore.example/${i}</link></item>`).join("")}</channel></rss>`;
    await worker.web({
      "https://shore.example/rss.xml": { type: "application/rss+xml", body: feed(1) },
      ...Object.fromEntries([0, 1, 2].map((i) => [`https://shore.example/${i}`, { type: "text/html", body: page(`Item ${i}`) }])),
      "https://saved.example/page": { type: "text/html", body: page("Saved “page”") },
      "https://readwise.io/api/v2/auth/": { status: 401 },
      "https://readwise.io/api/v2/highlights/": { body: "[]" },
    });
    const save = async (url) => assert.ok((await fetch(`${worker.origin}/save`, { method: "POST", headers: { authorization: "Bearer test-save-token", "content-type": "application/json" }, body: JSON.stringify({ url }) })).ok);
    await save("https://saved.example/page");
    const id = await a.do("follow", { url: "https://shore.example/rss.xml" });
    assert.deepEqual(await b.do("feeds"), [[id, "https://shore.example/rss.xml", "The Shore & Flats"]]);
    await worker.test("cron");
    await worker.web({ "https://shore.example/rss.xml": { type: "application/rss+xml", body: feed(3) } });
    await worker.test("cron");
    const waiting = (await worker.sql("SELECT id FROM incoming WHERE state = 'waiting'")).length;
    assert.ok(waiting >= 3, `${waiting} waiting`);
    const got = await a.sync();
    assert.equal(got.imported, waiting);
    // Told to the server only once library.json has them.
    assert.equal((await worker.sql("SELECT id FROM incoming WHERE state = 'waiting'")).length, waiting);
    assert.equal((await a.sync()).imported, 0);
    assert.equal((await worker.sql("SELECT id FROM incoming WHERE state = 'imported'")).length, waiting);
    await converge();
    assert.equal(b.index().length, waiting);
    assert.ok(b.index().filter((e) => e.inbox).length >= 2 && b.index().every((e) => e.icon && e.picture));

    const mail = (from, subject, pass) => worker.test("mail", { from, to: "read@example.com", raw: `${pass ? `Authentication-Results: mx.cloudflare.net; dkim=pass; dmarc=pass header.from=${from.split("@")[1]}\r\n` : ""}From: "The Letter" <${from}>\r\nTo: read@example.com\r\nSubject: ${subject}\r\nMessage-ID: <${subject}@x>\r\nContent-Type: text/html\r\n\r\n<p>A quiet week, ${subject}. ${"Words follow words. ".repeat(20)}</p>\r\n` });
    await mail("ed@letters.example", "First", true);
    await mail("spam@bad.example", "Buy", false);
    const seen = (await b.sync()).senders;
    assert.deepEqual(seen, (await a.sync()).senders);
    assert.deepEqual(seen.map((s) => [s.address, s.verified, s.state, s.letters, s.subject]).sort(), [["ed@letters.example", true, "waiting", 1, "First"], ["spam@bad.example", false, "waiting", 1, "Buy"]]);
    await b.do("decide", { address: "ed@letters.example", verified: true, approve: true });
    assert.deepEqual((await a.do("decide", { address: "spam@bad.example", verified: false, approve: false })).map((s) => s.state).sort(), ["approved", "blocked"]);
    // Both devices take the same letter at once.
    await Promise.all([a.sync(), b.sync()]);
    await mail("ed@letters.example", "Second", true);
    await converge();
    assert.deepEqual(a.index().filter((e) => e.newsletter).map((e) => e.title).sort(), ["First", "Second"]);

    assert.match((await a.ask("connect", { token: "bad" })).error, /didn’t accept/u);
    await worker.web({ "https://readwise.io/api/v2/auth/": { status: 204 } });
    assert.equal(await a.do("connect", { token: " good " }), true);
    assert.equal((await b.sync()).readwise, true);
    const doc = { id: "r1", title: "Uploaded", author: "Someone", category: "epub", updated_at: new Date(Date.now() + 1000).toISOString(), saved_at: new Date(Date.now() + 1000).toISOString(), raw_source_url: "https://files.example/r1.epub" };
    const list = (rows) => ({ type: "application/json", body: JSON.stringify({ results: rows }) });
    await worker.web({ "https://readwise.io/api/v3/list/": list([doc, { ...doc, id: "r2", raw_source_url: "https://files.example/bad.epub" }]), "https://readwise.io/api/v3/list/?id=r1&withRawSourceUrl=true": list([doc]), "https://readwise.io/api/v3/list/?id=r2&withRawSourceUrl=true": list([{ ...doc, id: "r2", raw_source_url: "https://files.example/bad.epub" }]), "https://files.example/r1.epub": { body: fs.readFileSync(`${tmp}/book2.epub`) }, "https://files.example/bad.epub": { body: "not a book" } });
    await worker.test("cron");
    assert.equal((await b.sync()).imported, 1);
    await converge();
    assert.deepEqual((await worker.sql("SELECT readwise_id, state FROM inbox ORDER BY 1")).map((r) => r.state), ["imported", "failed"]);
    const upload = a.index().find((e) => e.title === "Made-up Book 2");
    await a.do("mark", { id: upload.id, new: marksJson([markIn(a, upload.id, 0, "lamps")]), gone: marksJson([]) });
    await converge();
    assert.equal(await b.do("disconnect"), false);
    assert.equal((await a.sync()).readwise, false);
    await b.do("unfollow", { id });
    assert.deepEqual(await a.do("feeds"), []);
  },

  async "artwork a first upload didn't have"({ a, b, converge }) {
    const id = await a.do("page", { url: "https://shore.example/late", html: page("Late art") });
    assert.equal(entry(a, id).icon, null);
    await converge();
    // Found later on A; B's receipt is a day old.
    a.pages = PAGES;
    const other = await a.do("page", { url: "https://shore.example/other", html: page("Other") });
    await a.close();
    const index = a.index(), from = index.find((e) => e.id === other), to = index.find((e) => e.id === id);
    for (const kind of ["icon", "picture"]) {
      to[kind] = from[kind].replace(other, id);
      fs.mkdirSync(path.dirname(path.join(a.dir, "library", to[kind])), { recursive: true });
      fs.copyFileSync(path.join(a.dir, "library", from[kind]), path.join(a.dir, "library", to[kind]));
    }
    a.setIndex(index);
    const receipt = path.join(b.dir, "library/images", id, "artwork-sync.json");
    const old = JSON.parse(fs.readFileSync(receipt, "utf8"));
    assert.deepEqual([old.picture, old.icon], [null, null]);
    fs.writeFileSync(receipt, JSON.stringify({ ...old, checked: old.checked - 90_000 }));
    await a.open(a.engine);
    await a.sync();
    assert.equal((await b.sync()).artwork, 1);
    await converge();
    assert.ok(entry(b, id).icon && entry(b, id).picture);
    assert.equal((await b.sync()).artwork, 0);
  },

  async "both at once"({ a, b, converge }) {
    const book = await a.do("add", { path: `${tmp}/book0.epub` });
    await converge();
    const mine = { A: [], B: [] };
    for (let i = 0; i < 12; i++) {
      await Promise.all([a, b].map(async (d) => {
        const text = `${d.name} ${i}`;
        // A shared draft each time, and one of its own.
        await d.do("write", { id: "shared", text });
        await d.do("write", { id: `${d.name}${i % 3}`, text: `own ${text}` });
        await d.do("position", { id: book, chapter: i % 3, fraction: 0.5 });
        await d.sync();
        mine[d.name].push(text);
      }));
    }
    await converge();
    const all = Object.values(a.documents());
    for (const d of ["A", "B"]) for (const i of [9, 10, 11]) assert.ok(all.includes(`own ${d} ${i}`));
    assert.ok(all.includes("A 11") && all.includes("B 11"), "the last words of both");
  },

  async "the refresh token turning over"({ a, b, converge }) {
    await a.do("write", { id: "1", text: "x" });
    for (let i = 0; i < 4; i++) {
      for (const d of [a, b]) {
        await d.open(d.engine);
        const before = d.signIn_();
        await d.sync();
        const after = d.signIn_();
        assert.deepEqual(Object.keys(after), Object.keys(before));
        assert.notEqual(after.refresh_token, before.refresh_token);
        assert.deepEqual({ ...after, refresh_token: 0 }, { ...before, refresh_token: 0 });
        await d.do("feeds");
        if (d.engine === "blood") assert.equal(d.signIn_().refresh_token, after.refresh_token, "the next job reuses the access token");
      }
    }
    await converge();
  },

  async "a refresh whose answer is lost"({ a, b, converge }) {
    await a.do("write", { id: "1", text: "x" });
    await converge();
    for (const d of [a, b]) {
      for (const fault of ["lost", "kill"]) {
        await d.open(d.engine);
        d.fault = (m) => (m.url.endsWith("/oauth/token") ? fault : undefined);
        await d.do("write", { id: "1", text: `${d.name} ${fault}` });
        if (fault === "lost") assert.equal((await d.trySync()).ok, false);
        else {
          await assert.rejects(d.trySync(), Killed);
          await d.open(d.engine);
        }
        d.fault = () => undefined;
        await converge();
        assert.equal(await d.do("signed"), true);
      }
    }
  },

  async "killed after every request of a sync"(t) { await everyRequest(t, "kill"); },
  async "an answer lost at every request of a sync"(t) { await everyRequest(t, "lost"); },
  async "offline from every request of a sync"(t) { await everyRequest(t, "offline"); },

  async "an interrupted import receipt"({ a, b, converge }) {
    for (const fault of ["offline", "lost", "kill"]) {
      const url = `https://saved.example/${fault}`;
      const html = page(fault, { art: false });
      assert.ok((await fetch(`${worker.origin}/save`, { method: "POST", headers: { authorization: "Bearer test-save-token", "content-type": "application/json" }, body: JSON.stringify({ url, html }) })).ok);
      assert.equal((await a.sync()).imported, 1);
      const receipt = () => worker.sql("SELECT state, book_id FROM incoming WHERE url = ?", url);
      assert.deepEqual(await receipt(), [{ state: "waiting", book_id: null }]);
      a.fault = (m) => m.method === "POST" && m.url.includes("/v1/incoming/") ? fault : undefined;
      if (fault === "kill") await assert.rejects(a.trySync(), Killed);
      else assert.equal((await a.trySync()).ok, false);
      const done = [{ state: "imported", book_id: sha(url) }];
      assert.deepEqual(await receipt(), fault === "offline" ? [{ state: "waiting", book_id: null }] : done);
      await a.open(a.engine);
      await converge();
      assert.deepEqual(await receipt(), done);
      for (const d of [a, b]) assert.equal(d.index().filter((e) => e.id === sha(url)).length, 1);
    }
  },

  async "signed out, expired and revoked"({ a, b, converge }) {
    const book = await a.do("add", { path: `${tmp}/book0.epub` });
    const first = markIn(a, book, 0, "lamps");
    await a.do("mark", { id: book, new: marksJson([first]), gone: marksJson([]) });
    await a.do("write", { id: "1", text: "kept" });
    await converge();
    for (const end of [{ expire: true }, { revoke: true }]) {
      await worker.test("grants", end);
      for (const d of [a, b]) {
        await d.open(d.engine);
        await d.do("write", { id: d.name, text: `while signed out ${Object.keys(end)}` });
        const before = d.json("sync.json");
        assert.equal((await d.trySync()).error, "SignedOut");
        assert.equal(await d.do("signed"), false);
        d.requests = [];
        assert.equal((await d.trySync()).error, "SignedOut");
        assert.deepEqual(d.requests, [], "signed out, nothing leaves the device");
        assert.deepEqual(d.json("sync.json"), before);
        assert.equal(d.text("1"), "kept");
        await d.signIn();
      }
      await converge();
      assert.equal(a.text("B"), `while signed out ${Object.keys(end)}`);
    }
    await a.do("out");
    a.requests = [];
    assert.equal((await a.trySync()).error, "SignedOut");
    await a.open(a.engine);
    assert.equal(await a.do("signed"), false);
    assert.equal(a.text("1"), "kept");
    await a.do("write", { id: "1", text: "edited while signed out" });
    await a.do("position", { id: book, chapter: 2, fraction: 0.5 });
    await a.do("mark", { id: book, new: marksJson([markIn(a, book, 1, "quiet")]), gone: marksJson([first]) });
    assert.equal((await a.trySync()).error, "SignedOut");
    assert.deepEqual(a.requests, []);
    await a.signIn();
    await converge();
    assert.equal(b.text("1"), "edited while signed out");
    assert.deepEqual(entry(b, book).position, { chapter: 2, fraction: 0.5 });
    assert.deepEqual(b.marks(book).highlights.map((h) => h.words), ["quiet"]);
    assert.equal(b.marks(book).removed.length, 1);
  },
};

/** One sync that does a bit of everything, cut short at its first request, then its second, and so on. */
async function everyRequest({ a, b, converge, later, cuts }, fault) {
  a.pages = b.pages = PAGES;
  const book = await a.do("add", { path: `${tmp}/book0.epub` });
  await a.do("write", { id: "shared", text: "start" });
  await a.do("write", { id: "gone", text: "to delete" });
  await a.do("mark", { id: book, new: marksJson([markIn(a, book, 0, "quiet")]), gone: marksJson([]) });
  await converge();
  for (const [x, y] of [[a, b], [b, a]]) {
    for (let n = 0; ; n++) {
      const tag = `${x.name}${n}`;
      await y.do("write", { id: "shared", text: `there ${tag}` });
      await y.do("write", { id: `gone${tag}`, text: `delete me ${tag}` });
      await y.sync();
      await x.do("write", { id: `new${tag}`, text: `new ${tag}` });
      await x.do("write", { id: "shared", text: `here ${tag}` });
      await x.do("remove", { id: "gone" });
      await x.do("position", { id: book, chapter: n % 3, fraction: 0.25 });
      const before = x.marks(book);
      await x.do("mark", { id: book, new: marksJson([{ chapter: 0, start: n, end: n + 3, words: tag, made: Date.now() }]), gone: marksJson(before.highlights) });
      const art = await x.do("page", { url: `https://shore.example/${tag}`, html: page(tag) });
      assert.ok((await fetch(`${worker.origin}/save`, { method: "POST", headers: { authorization: "Bearer test-save-token", "content-type": "application/json" }, body: JSON.stringify({ url: `https://saved.example/${tag}`, html: page(`Saved ${tag}`) }) })).ok);
      await x.open(x.engine);
      let i = 0;
      x.fault = () => (i++ === n || (fault === "offline" && i > n) ? fault : undefined);
      try {
        await x.trySync();
      } catch (e) {
        if (!(e instanceof Killed)) throw e;
      }
      if (i > n) counted++;
      x.fault = () => undefined;
      await x.open(x.engine);
      // Pages the store and the clock would otherwise pile up: check, then clear the shelf for the next.
      await converge({ rounds: 2 });
      if (!entry(y, art)?.icon) await later();
      const all = Object.values(y.documents());
      for (const text of [`here ${tag}`, `there ${tag}`, `new ${tag}`, `delete me ${tag}`]) assert.ok(all.includes(text), `${fault} at request ${n}: lost "${text}"`);
      assert.ok(entry(y, art)?.icon, `${fault} at request ${n}: the article's icon`);
      assert.deepEqual(await worker.sql("SELECT state, book_id FROM incoming WHERE url = ?", `https://saved.example/${tag}`), [{ state: "imported", book_id: sha(`https://saved.example/${tag}`) }]);
      assert.equal(y.index().filter((e) => e.title === `Saved ${tag}`).length, 1);
      assert.equal(y.text("gone"), null);
      assert.deepEqual(entry(y, book).position, { chapter: n % 3, fraction: 0.25 });
      assert.deepEqual(y.marks(book).highlights.map((h) => h.words), [tag]);
      assert.equal(y.marks(book).removed.length, (before.removed ?? []).length + 1);
      for (const [id, text] of Object.entries(x.documents())) if (text !== `here ${tag}`) await x.do("remove", { id });
      await x.do("write", { id: "gone", text: `to delete after ${tag}` });
      await converge({ rounds: 2 });
      // Swift refreshes again for senders. Give each pair the same edits even when Blood finishes earlier.
      if (i <= n && n >= (cuts[x.name] ?? 0)) {
        cuts[x.name] = n;
        break;
      }
    }
  }
}
let counted = 0;

// ---------------------------------------------------------------------------------------------
// One folder handed from one app to the other
// ---------------------------------------------------------------------------------------------

const handoffs = {
  async "one folder, handed over at every step"({ a, b, converge, next }) {
    a.pages = b.pages = PAGES;
    const book = await a.do("add", { path: `${tmp}/book0.epub` });
    const steps = [
      () => a.do("write", { id: "1", text: "first" }),
      () => a.do("write", { id: "1", text: "second, by the other app" }),
      () => b.do("write", { id: "1", text: "meanwhile on B" }).then(() => b.sync()).then(() => a.do("write", { id: "1", text: "third" })),
      () => a.do("mark", { id: book, new: marksJson([markIn(a, book, 0, "lamps"), markIn(a, book, 1, "quiet")]), gone: marksJson([]) }),
      () => a.do("mark", { id: book, new: marksJson([]), gone: marksJson([a.marks(book).highlights[0]]) }),
      () => a.do("position", { id: book, chapter: 2, fraction: 0.4 }),
      () => a.do("archive", { id: book, on: true }),
      () => a.do("page", { url: "https://shore.example/h", html: page("Handed") }),
      () => a.do("remove", { id: "1" }),
      () => worker.test("grants", {}),
    ];
    for (const step of steps) {
      await step();
      const before = holds(a), signIn = a.signIn_();
      await next(a);
      assert.deepEqual(a.signIn_(), signIn);
      assert.equal(await a.do("signed"), true);
      assert.deepEqual(holds(a), before, "opening changes nothing");
      await a.sync();
      await next(a);
      a.requests = [];
      const r = await a.sync();
      assert.deepEqual([r.touched, r.imported, r.books, r.positions, r.highlights], [[], 0, 0, 0, 0], "the other app finds nothing left to do");
      assert.deepEqual(a.requests.filter((q) => !QUIET.test(q)), []);
      await b.sync();
    }
    await converge();
    assert.ok(Object.values(a.documents()).includes("meanwhile on B"));
  },

  async "handed over in the middle of a sync"({ a, b, converge, next }) {
    a.pages = b.pages = PAGES;
    for (const id of ["1", "2"]) await b.do("write", { id, text: `draft ${id}` });
    await converge();
    for (let i = 0; i < 4; i++) {
      // Imported by one app and quit before the server heard: the other tells it, or imports it again.
      await fetch(`${worker.origin}/save`, { method: "POST", headers: { authorization: "Bearer test-save-token", "content-type": "application/json" }, body: JSON.stringify({ url: `https://saved.example/${i}`, html: page(`Saved ${i}`) }) });
      await b.do("write", { id: "1", text: `B ${i}` });
      await b.sync();
      await a.do("write", { id: "1", text: `A ${i}` });
      if (i % 2) await a.ask("fetch"); else await a.sync();
      await a.close("SIGKILL");
      await next(a);
      await converge();
      const all = Object.values(b.documents());
      assert.ok(all.includes(`A ${i}`) && all.includes(`B ${i}`));
      assert.equal(b.index().filter((e) => e.title === `Saved ${i}`).length, 1);
      assert.equal((await worker.sql("SELECT id FROM incoming WHERE state = 'waiting'")).length, 0);
    }
  },
};

// ---------------------------------------------------------------------------------------------
// At random, against what must never be lost
// ---------------------------------------------------------------------------------------------

function random(seed) {
  let s = seed >>> 0;
  const next = () => {
    s = (s + 0x6d2b79f5) >>> 0;
    let z = Math.imul(s ^ (s >>> 15), 1 | s);
    z = (z + Math.imul(z ^ (z >>> 7), 61 | z)) ^ z;
    return ((z ^ (z >>> 14)) >>> 0) / 4294967296;
  };
  return { below: (n) => Math.floor(next() * n), chance: (p) => next() < p, pick: (list) => list[Math.floor(next() * list.length)] };
}

async function atRandom(seed, steps) {
  const r = random(seed), t = await twoDevices(`seed${seed}`, { A: r.pick(["swift", "blood"]), B: r.pick(["swift", "blood"]) });
  const [a, b] = t.devices, log = [];
  a.pages = b.pages = PAGES;
  // Every text written is new. One is let go only when its own device writes over it or deletes it.
  const kept = new Set(), marks = new Map(), places = new Map(), pages = new Set();
  let n = 0;
  const engine = () => r.pick(["swift", "blood"]);
  const act = async (d) => {
    const books = d.index().map((e) => e.id), docs = Object.keys(d.documents()), what = r.below(100);
    await sleep(2);
    if (what < 34) {
      const id = docs.length && r.chance(0.75) ? r.pick(docs) : `d${r.below(6)}`, text = `${d.name}${n++} ${"é".repeat(r.below(5))}`;
      kept.delete(d.text(id));
      await d.do("write", { id, text });
      kept.add(text);
      log.push(`${d.name} writes ${id}: ${text}`);
    } else if (what < 44 && docs.length) {
      const id = r.pick(docs);
      log.push(`${d.name} deletes ${id}: ${d.text(id)}`);
      kept.delete(d.text(id));
      await d.do("remove", { id });
    } else if (what < 50) {
      const title = `P${n++}`;
      pages.add(await d.do("page", { url: `https://shore.example/${title}`, html: page(title) }));
      log.push(`${d.name} saves ${title}`);
    } else if (what < 53) {
      const id = await d.do("add", { path: `${tmp}/book${r.below(3)}.epub` });
      pages.add(id);
      log.push(`${d.name} adds ${id.slice(0, 6)}`);
    } else if (what < 57) {
      const title = `S${n++}`, url = `https://saved.example/${title}`;
      await fetch(`${worker.origin}/save`, { method: "POST", headers: { authorization: "Bearer test-save-token", "content-type": "application/json" }, body: JSON.stringify({ url, html: page(title) }) });
      pages.add(sha(url));
      log.push(`the server gets ${title}`);
    } else if (what < 70 && books.length) {
      const id = r.pick(books), place = { chapter: 0, fraction: r.below(8) / 8 };
      const was = entry(d, id).position;
      await d.do("position", { id, ...place });
      if (was.chapter !== 0 || was.fraction !== place.fraction) places.set(id, place);
      log.push(`${d.name} reads ${id.slice(0, 6)} to ${place.fraction}`);
    } else if (what < 85 && books.length) {
      const id = r.pick(books), h = { chapter: 0, start: r.below(6), end: 9, words: "words", made: Date.now() }, has = d.marks(id).highlights.find((x) => x.start === h.start);
      await d.do("mark", { id, new: marksJson(has ? [] : [h]), gone: marksJson(has ? [has] : []) });
      marks.set(`${id} ${h.start}`, !has);
      log.push(`${d.name} ${has ? "unmarks" : "marks"} ${id.slice(0, 6)} ${h.start}`);
    } else if (what < 88 && books.length) {
      const id = r.pick(books);
      await d.do("archive", { id, on: r.chance(0.5) });
    } else {
      await d.close(r.chance(0.5) ? "SIGKILL" : undefined);
      await d.open(engine());
      log.push(`${d.name} is now ${d.engine}`);
    }
  };
  const syncs = async (d) => {
    const fault = r.pick([undefined, undefined, undefined, "offline", "lost", "kill"]), at = r.below(25), to = engine(), typing = r.chance(0.3), held = r.chance(0.2) ? Object.keys(d.documents()).slice(0, 1) : [];
    let i = 0;
    d.fault = () => (i++ === at ? fault : undefined);
    log.push(`${d.name} (${d.engine}) syncs${fault ? `, ${fault} at ${at}` : ""}${typing ? ", typing" : ""}`);
    const between = async () => {
      if (!typing) return;
      const id = r.pick([...Object.keys(d.documents()), "d0"]), text = `${d.name}${n++} typed`;
      kept.delete(d.text(id));
      await d.do("write", { id, text });
      kept.add(text);
      log.push(`${d.name} types in ${id}: ${text}`);
    };
    try {
      const done = await d.trySync({ between, held });
      if (!done.ok) assert.equal(done.error, "Inkling's server couldn't be reached.");
    } catch (e) {
      if (!(e instanceof Killed)) throw e;
      await d.open(to);
    }
    d.fault = () => undefined;
  };
  try {
    for (let i = 0; i < steps; i++) {
      const d = r.pick([a, b]);
      if (r.chance(0.65)) await act(d);
      else if (r.chance(0.3)) await Promise.all([syncs(a), syncs(b)]);
      else await syncs(d);
    }
    await converge(t, { rounds: 5 });
    await aDayLater(t);
    const all = new Set(Object.values(a.documents()));
    assert.deepEqual([...kept].filter((x) => !all.has(x)), [], "texts lost");
    assert.deepEqual([...pages].filter((id) => !entry(a, id)), [], "books lost");
    for (const [key, on] of marks) {
      const [id, start] = key.split(" ");
      assert.equal(a.marks(id).highlights.some((h) => h.start === Number(start)), on, `highlight ${key}`);
    }
    for (const [id, place] of places) for (const d of [a, b]) assert.deepEqual(entry(d, id).position, place, `the place in ${id}`);
    const same = (d) => ({ ...holds(d), entries: holds(d).entries.map((e) => ({ ...e, archived: 0 })), files: holds(d).files.filter(([f]) => !f.startsWith("library/originals/")) });
    assert.deepEqual(same(a), same(b));
  } catch (e) {
    e.message = `seed ${seed}: ${e.message}\n${log.join("\n")}`;
    throw e;
  } finally {
    await close(t);
  }
}

// ---------------------------------------------------------------------------------------------

async function twoDevices(name, engines) {
  await worker.test("reset");
  const root = path.join(tmp, name.replaceAll(/\W+/gu, "-"));
  const devices = [new Device(worker, root, "A", "mac"), new Device(worker, root, "B", "phone")];
  for (const d of devices) {
    await d.open(engines[d.name]);
    await d.signIn();
  }
  return { devices, root, engines };
}
async function close(t) {
  for (const d of t.devices) await d.close();
  fs.rmSync(t.root, { recursive: true, force: true });
}

const failures = [];
let passed = 0;
async function run(name, body) {
  if (flags.only && !name.includes(flags.only)) return undefined;
  const from = Date.now();
  try {
    const value = await body();
    passed++;
    console.log(`ok    ${name} (${((Date.now() - from) / 1000).toFixed(1)} s)`);
    return value;
  } catch (e) {
    failures.push(name);
    console.log(`FAIL  ${name}\n${(e.stack ?? String(e)).slice(0, 6000)}`);
    return undefined;
  }
}

const S = "swift", B = "blood";
if (!flags.seed) {
  for (const [name, scenario] of Object.entries(scenarios)) {
    const left = {};
    const cuts = {};
    const pairs = [[S, S], [B, B], [S, B], [B, S]];
    for (const [x, y] of pairs) {
      const title = `${name} [${x}, ${y}]`;
      left[title] = await run(title, async () => {
        const t = await twoDevices(title, { A: x, B: y });
        try {
          await scenario({ a: t.devices[0], b: t.devices[1], engines: t.engines, cuts, converge: (o) => converge(t, o), later: () => aDayLater(t) });
          // Only the device that imported a page keeps its original, and a cut decides which that is.
          return t.devices.map((d) => holds(d)).map((h) => (name.includes("every request") ? { ...h, files: h.files.filter(([f]) => !f.startsWith("library/originals/")) } : h));
        } finally { await close(t); }
      });
    }
    const [first, ...rest] = Object.entries(left).filter(([, v]) => v);
    // Which words meet which depends on the race.
    if (first && name !== "both at once") for (const [title, v] of rest) await run(`${title} leaves what ${first[0].slice(name.length + 1)} leaves`, () => assert.deepEqual(v, first[1]));
  }
  for (const [name, scenario] of Object.entries(handoffs)) {
    for (const first of [S, B]) {
      await run(`${name}, ${first} first`, async () => {
        const t = await twoDevices(name + first, { A: first, B: first === S ? B : S });
        const next = (d) => d.open(d.engine === S ? B : S);
        try { await scenario({ a: t.devices[0], b: t.devices[1], next, converge: (o) => converge(t, o) }); } finally { await close(t); }
      });
    }
  }
}
const seeds = flags.seed ? [Number(flags.seed)] : Array.from({ length: Number(flags.seeds) }, (_, i) => i + 1);
for (const seed of seeds) await run(`at random, seed ${seed}`, () => atRandom(seed, Number(flags.steps)));
worker.stop();
console.log(`${passed} passed, ${failures.length} failed, ${counted} syncs cut short${failures.length ? `:\n${failures.join("\n")}` : ""}`);
process.exit(failures.length ? 1 : 0);
