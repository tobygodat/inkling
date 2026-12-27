// The Mac app itself, a phone's folder and an older app, through the server's update and back:
//   python3 compare/app/notes.py && node compare/notes/apps.mjs
// The first builds the app this drives. Today's Worker is built from OLD, a commit before notes.
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { Device, bundle, root, world } from "./world.mjs";

const OLD = process.env.OLD ?? "72e7e2d2";
const app = path.join(root, "blood/out/notes/Inkling.app/Contents/MacOS/Inkling");
const tmp = fs.mkdtempSync("/private/tmp/inkling-notes.");

const old = path.join(root, "server/.old-worker");
fs.rmSync(old, { recursive: true, force: true });
fs.mkdirSync(old, { recursive: true });
execFileSync("sh", ["-c", `git -C "${root}" archive ${OLD} server/src | tar -x -C "${old}"`]);
fs.writeFileSync(path.join(old, "entry.ts"), fs.readFileSync(path.join(root, "blood/compare/notes/entry.ts"), "utf8").replaceAll("../../../server/src", "./server/src"));
const today = bundle(path.join(old, "entry.ts"), "old-worker.mjs");
const next = bundle(path.join(root, "blood/compare/notes/entry.ts"), "worker.mjs");
fs.rmSync(old, { recursive: true });

const w = await world(tmp, { script: today, migrations: 6 });
const data = path.join(tmp, "Data");
const vault = path.join(tmp, "Field notes");
const docs = path.join(data, "documents");
fs.mkdirSync(docs, { recursive: true });
fs.mkdirSync(path.join(vault, "Essays"), { recursive: true });
fs.writeFileSync(path.join(vault, "Essays/A walk at dusk.md"), "A walk.\n");
fs.writeFileSync(path.join(vault, "Typed.md"), "Here.");
fs.writeFileSync(path.join(docs, "100.md"), "# From the Mac\n\nA draft.\n");

const mac = (mode) =>
  new Promise((done) => {
    const p = spawn(app, [], {
      stdio: "inherit",
      env: { ...process.env, INKLING_SNAPSHOTS: "YES", INKLING_FAKE_AI: "1", INKLING_NOTE_PROOF: "1", INKLING_NOTE_SYNC: mode, INKLING_DATA_DIR: data, INKLING_PROOF_SERVER: w.url },
    });
    const late = setTimeout(() => p.kill("SIGKILL"), 90000);
    p.on("close", (code) => (clearTimeout(late), done(code)));
  });
const api = async (url, init) => {
  const r = await fetch(w.url + url, init);
  return { status: r.status, body: await r.json() };
};
const documents = async () => Object.fromEntries((await api("/v1/documents")).body.map((d) => [d.id, d]));
/** An older app saves a draft over the version it last saw. */
const older = async (id, text, base) => {
  const r = await api(`/v1/documents/${id}`, { method: "PUT", body: JSON.stringify({ text, saved_at: Date.now(), device: "swift-1", base }) });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  return r.body.version;
};
const text = async (id) => (await api(`/v1/documents/${id}`)).body.text;
const step = (name) => console.log("ok:", name);

try {
  await older("200", "# From the phone\n\nAnother draft.\n", 0);
  assert.equal(await mac("off"), 0);
  assert.equal(await text("100"), "# From the Mac\n\nA draft.\n");
  assert.ok(fs.readFileSync(path.join(docs, "200.md"), "utf8").includes("Another draft"));
  assert.equal(await mac("on"), 0);
  assert.deepEqual(fs.readdirSync(docs).sort(), ["100.md", "200.md"]);
  step("with today's server, drafts sync as before and the folder waits");

  await w.migrate(6, 7);
  let v = await older("200", "# From the phone\n\nAnother draft, edited.\n", 1);
  assert.equal(await mac("on"), 0);
  assert.ok(fs.readFileSync(path.join(docs, "200.md"), "utf8").includes("edited"));
  step("today's Worker goes on working with the new tables");

  assert.equal(await mac("off"), 0);
  await w.deploy(next);
  assert.equal(await mac("off"), 0);
  assert.deepEqual(fs.readdirSync(docs).sort(), ["100.md", "200.md"]);
  assert.ok(!(await w.sql("SELECT name FROM notes")).some((n) => n.name === "Typed.md"));
  step("the folder stays on the Mac until its switch is on");

  assert.equal(await mac("on"), 0);
  assert.deepEqual(fs.readdirSync(docs), []);
  assert.equal(fs.readFileSync(path.join(vault, "From the Mac.md"), "utf8"), "# From the Mac\n\nA draft.\n");
  assert.ok(fs.readFileSync(path.join(vault, "From the phone.md"), "utf8").includes("edited"));
  assert.equal(fs.readdirSync(path.join(data, "drafts-moved")).length, 2);
  let there = await documents();
  assert.ok(!there["100"].deleted && !there["200"].deleted);
  const phone = new Device(w, tmp, "phone", "iPhone");
  await phone.settle();
  assert.deepEqual(Object.keys(phone.tree()).sort(), ["Essays", "Essays/A walk at dusk.md", "From the Mac.md", "From the phone.md", "Typed.md"]);
  step("the drafts move in, the folder goes up, and a phone has all of it");

  v = await older("200", "# From the phone\n\nAnother draft, edited in Swift.\n", v);
  assert.equal(await mac("type"), 0);
  assert.ok(fs.readFileSync(path.join(vault, "From the phone.md"), "utf8").includes("in Swift"));
  assert.equal(fs.readFileSync(path.join(vault, "Typed.md"), "utf8"), "Here. Typed on the Mac.");
  await phone.settle();
  assert.ok(phone.tree()["Typed.md"].includes("Typed on the Mac"));
  fs.mkdirSync(phone.at("Moved"));
  fs.renameSync(phone.at("From the Mac.md"), phone.at("Moved/Renamed.md"));
  fs.appendFileSync(phone.at("Moved/Renamed.md"), "From the phone's folder.\n");
  await phone.settle();
  assert.ok((await text("100")).includes("phone's folder"));
  assert.equal(await mac("on"), 0);
  assert.ok(fs.readFileSync(path.join(vault, "Moved/Renamed.md"), "utf8").includes("phone's folder"));
  step("edits and moves go between the Mac, a phone and an older app");

  await w.deploy(today);
  there = await documents();
  await older("100", `${await text("100")}While it was rolled back.\n`, there["100"].version);
  fs.appendFileSync(path.join(vault, "Typed.md"), "\nOffline.");
  assert.equal(await mac("on"), 0);
  assert.equal((await phone.sync()).code, 3);
  assert.deepEqual(fs.readdirSync(docs), []);
  assert.ok(!(await documents())["100"].deleted);
  step("rolled back, older apps go on and nothing is lost or deleted");

  await w.deploy(next);
  assert.equal(await mac("on"), 0);
  await phone.settle();
  assert.ok(phone.tree()["Moved/Renamed.md"].includes("rolled back"));
  assert.ok(phone.tree()["Typed.md"].includes("Offline."));
  const here = {};
  for (const p of Object.keys(phone.tree())) here[p] = fs.statSync(path.join(vault, p)).isDirectory() ? null : fs.readFileSync(path.join(vault, p), "utf8");
  assert.deepEqual(here, phone.tree());
  step("back on the new Worker, all of it meets again");

  fs.appendFileSync(path.join(vault, "Typed.md"), "\nKept here.");
  assert.equal(await mac("off"), 0);
  // The launch still had it on, so this one doesn't count.
  await phone.settle();
  fs.appendFileSync(path.join(vault, "Typed.md"), "\nOnly here.");
  fs.appendFileSync(phone.at("Typed.md"), "");
  assert.equal(await mac("off"), 0);
  await phone.settle();
  assert.ok(!phone.tree()["Typed.md"].includes("Only here."));
  assert.deepEqual(fs.readdirSync(docs), []);
  step("switched off, nothing goes up and the drafts don't come back beside the folder");
  fs.rmSync(tmp, { recursive: true });
} catch (e) {
  console.log("in", tmp);
  throw e;
} finally {
  await w.stop();
}
