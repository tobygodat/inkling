import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { crc32, deflateSync } from "node:zlib";
import { Device } from "../compare/migrate/sync/devices.mjs";
import { startWorker } from "../compare/migrate/sync/world.mjs";

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "inkling-bring-"));
process.on("exit", () => fs.rmSync(tmp, { recursive: true, force: true }));
for (const signal of ["SIGINT", "SIGTERM"]) process.on(signal, () => process.exit(1));

function png(width, height, shade) {
  function u32(n) {
    const bytes = Buffer.alloc(4);
    bytes.writeUInt32BE(n);
    return bytes;
  }
  function chunk(kind, data) {
    const body = Buffer.concat([Buffer.from(kind), data]);
    return Buffer.concat([u32(data.length), body, u32(crc32(body))]);
  }
  const header = Buffer.concat([u32(width), u32(height), Buffer.from([8, 0, 0, 0, 0])]);
  const pixels = Buffer.alloc((width + 1) * height, shade);
  for (let row = 0; row < height; row++) pixels[row * (width + 1)] = 0;
  return Buffer.concat([Buffer.from("89504e470d0a1a0a", "hex"), chunk("IHDR", header), chunk("IDAT", deflateSync(pixels)), chunk("IEND", Buffer.alloc(0))]);
}

const icon = png(64, 64, 90), picture = png(800, 400, 160);
const draft = { id: "1700000000001", text: "# Morning\n\nCoffee at the café.\n" };
const original = { id: "1700000000000", text: "# Already here\n" };
const position = { chapter: 0, fraction: 0.625 };
const prose = "Beyond the café, a fishing boat crossed the bay while gulls circled overhead. ".repeat(12);
const page = (name, head = "", image = "") => ({
  url: `https://shore.example/${name}`,
  html: `<html><head><title>${name}</title>${head}</head><body><article><h1>${name}</h1><p>${prose}</p>${image}<p>${prose}</p></article></body></html>`,
});
const marks = (...highlights) => JSON.stringify({ highlights });
const file = (device, name) => path.join(device.dir, "library", name);

async function seedBeta(beta) {
  await beta.open("blood");
  await beta.signIn();
  await beta.do("write", draft);
  beta.pages = { "https://shore.example/icon.png": icon, "https://shore.example/bay.png": picture };
  const head = '<link rel="icon" href="https://shore.example/icon.png"><meta property="og:image" content="https://shore.example/bay.png">';
  const articles = [];
  const sources = [
    [page("Lead", head), "lead.png"],
    [page("Inline", head, '<img src="https://shore.example/bay.png" alt="Bay">'), "1.png"],
  ];
  for (const [source, image] of sources) {
    const id = await beta.do("page", source);
    await beta.do("position", { id, ...position });
    const book = beta.json(`library/books/${id}.json`);
    const text = Buffer.from(book.chapters[0].text);
    function passage(words) {
      const start = text.indexOf(words);
      assert.ok(start >= 0);
      return { chapter: 0, words, start, end: start + Buffer.byteLength(words), made: Date.now() };
    }
    const keep = passage("café"), gone = passage("gulls");
    await beta.do("mark", { id, new: marks(keep, gone), gone: marks() });
    await beta.do("mark", { id, new: marks(), gone: marks(gone) });
    const entry = beta.index().find((e) => e.id === id);
    assert.equal(entry.picture, `images/${id}/${image}`);
    articles.push({ id, book, keep, source, positionAt: entry.position_at });
  }
  assert.deepEqual((await beta.sync()).problems, []);
  await beta.close();
  assert.ok(beta.json("sync.json").documents[draft.id]);
  for (const { id } of articles) {
    assert.equal(beta.marks(id).removed.length, 1);
    assert.ok(fs.existsSync(file(beta, `images/${id}/artwork-sync.json`)));
    fs.writeFileSync(file(beta, `images/${id}/asked`), "");
  }
  return articles;
}

function stage(main, beta, articles) {
  const staged = `${main.dir}.staged`;
  const state = main.json("sync.json");
  execFileSync("python3", ["-B", "-c", `
import shutil, sys
from pathlib import Path
import bring
main, beta, staged = map(Path, sys.argv[1:])
shutil.copytree(main, staged)
bring.plan(main, beta).apply(staged)
`, main.dir, beta.dir, staged], {
    cwd: import.meta.dirname,
    stdio: "inherit",
    env: { PATH: process.env.PATH, HOME: tmp, INKLING_FAKE_AI: "1", INKLING_DATA_DIR: staged },
  });
  main.dir = staged;
  assert.deepEqual(main.json("sync.json"), state);
  for (const { id, source } of articles) {
    const names = fs.readdirSync(file(main, `images/${id}`));
    assert.ok(!names.includes("asked") && !names.includes("artwork-sync.json"));
    assert.equal(fs.readFileSync(file(main, `originals/${id}.html`), "utf8"), source.html);
  }
}

async function check(device, existing, articles) {
  assert.deepEqual(device.index().map((e) => e.id).sort(), [existing, ...articles.map((a) => a.id)].sort());
  assert.deepEqual(device.documents(), { [draft.id]: draft.text, [original.id]: original.text });
  assert.equal(await device.do("read", { id: draft.id }), draft.text);
  for (const { id, book, keep, positionAt } of articles) {
    const entry = device.index().find((e) => e.id === id);
    assert.deepEqual(entry.position, position);
    assert.equal(entry.position_at, positionAt);
    assert.deepEqual(device.json(`library/books/${id}.json`), book);
    assert.deepEqual(device.marks(id).highlights, [keep]);
    assert.deepEqual(device.marks(id).removed ?? [], []);
    assert.deepEqual(fs.readFileSync(file(device, entry.icon)), icon);
    assert.deepEqual(fs.readFileSync(file(device, entry.picture)), picture);
  }
}

const worker = await startWorker(tmp);
const beta = new Device(worker, tmp, "Inkling Blood", "mac");
try {
  const articles = await seedBeta(beta);
  for (const [first, second] of [["blood", "swift"], ["swift", "blood"]]) {
    await worker.test("reset");
    const root = path.join(tmp, first);
    const main = new Device(worker, root, "Inkling", "mac");
    const peer = new Device(worker, root, "Other", "phone");
    try {
      await main.open("swift");
      await main.signIn();
      const existing = await main.do("page", page("Existing"));
      await main.do("write", original);
      assert.deepEqual((await main.sync()).problems, []);
      await main.close();
      stage(main, beta, articles);
      await main.open(first);
      await check(main, existing, articles);
      assert.deepEqual((await main.sync()).problems, []);
      const rows = await worker.sql("SELECT id, text, version, deleted, saved_at FROM documents ORDER BY id");
      const saved = (device, doc) => Number(fs.statSync(device.file(doc.id), { bigint: true }).mtimeNs / 1000000n);
      assert.deepEqual(rows, [
        { ...original, version: 1, deleted: 0, saved_at: saved(main, original) },
        { ...draft, version: 1, deleted: 0, saved_at: saved(beta, draft) },
      ]);
      assert.deepEqual(await worker.sql("SELECT * FROM highlight_removals"), []);
      await peer.open(second);
      await peer.signIn();
      assert.deepEqual((await peer.sync()).problems, []);
      await check(peer, existing, articles);
      await main.open(second);
      main.requests = [];
      assert.deepEqual((await main.sync()).problems, []);
      assert.deepEqual(main.requests.filter((q) => !/^(GET |POST \/oauth\/token)/u.test(q)), []);
      await check(main, existing, articles);
      console.log(`ok: ${first} first sync, ${second} fresh download`);
    } finally {
      await main.close();
      await peer.close();
    }
  }
} finally {
  await beta.close();
  worker.stop();
}
