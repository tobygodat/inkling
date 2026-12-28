// A new iPhone signs in to an account the shipping app and Inkling Blood on a Mac have both used, over
// a slow connection that is lost on the way:
//   python3 compare/app/notes.py && node compare/fresh/fresh.mjs OUT
// FoundationJourney/testNewPhone drives the app and asks for each step here by GET /proof/STEP.
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import path from "node:path";
import { MacApp, root, world } from "../notes/world.mjs";

const OUT = path.resolve(process.argv[2]);
const tmp = fs.mkdtempSync("/private/tmp/inkling-notes.fresh.");
const rust = "/private/tmp/inkling-shipping";
const sh = (command, ...args) => execFileSync(command, args, { encoding: "utf8", stdio: ["ignore", "pipe", "inherit"] });
const read = (file) => JSON.parse(fs.readFileSync(file, "utf8"));
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

// The shipping app's Rust, from main.
fs.mkdirSync(`${rust}/shipping/src`, { recursive: true });
fs.rmSync(`${rust}/main`, { recursive: true, force: true });
fs.mkdirSync(`${rust}/main`);
sh("sh", "-c", `git -C "${root}" archive origin/main | tar -xm -C ${rust}/main`);
fs.copyFileSync(path.join(root, "blood/compare/fresh/Cargo.toml"), `${rust}/shipping/Cargo.toml`);
fs.copyFileSync(path.join(root, "blood/compare/fresh/main.rs"), `${rust}/shipping/src/main.rs`);
sh("cargo", "build", "--release", "--quiet", "--manifest-path", `${rust}/shipping/Cargo.toml`);
const shipping = (...args) =>
  new Promise((done, fail) => {
    const p = spawn(`${rust}/shipping/target/release/shipping`, args, { stdio: "inherit", env: { ...process.env, INKLING_FAKE_AI: "1", PICTURE: path.join(root, "apple/Demo/pictures/oxbow.jpg") } });
    p.on("close", (code) => (code === 0 ? done() : fail(new Error(`shipping ${args[0]}: ${code}`))));
  });

const w = await world(tmp);
let offline = false;
let pace = 0;
let asked = 0;
let signedIn = false;
let began;
const app = new Set();
const steps = {};
const front = http.createServer(async (req, res) => {
  const say = (o, status = 200) => (res.writeHead(status, { "content-type": "application/json" }), res.end(JSON.stringify(o)));
  const step = req.url.match(/^\/proof\/(\w+)$/u);
  if (step) {
    try {
      await steps[step[1]]();
      console.log("ok:", step[1]);
      return say({});
    } catch (e) {
      console.log("failed:", step[1], e.message);
      return say({ error: e.message }, 500);
    }
  }
  if (process.env.SAY && began) console.log(since(), offline ? "(offline)" : "", req.method, req.url.replace(/[0-9a-f]{58}/gu, "").slice(0, 60));
  if (offline) return req.socket.destroy();
  const at = `http://127.0.0.1:${front.address().port}`;
  if (req.url.startsWith("/.well-known/")) return say({ authorization_endpoint: `${at}/authorize`, token_endpoint: `${at}/token`, registration_endpoint: `${at}/register` });
  if (req.url === "/register") return req.resume().on("end", () => say({ client_id: "phone" }));
  if (req.url.startsWith("/authorize?")) {
    const asks = new URL(req.url, at).searchParams;
    return res.writeHead(302, { location: `${asks.get("redirect_uri")}?code=once&state=${asks.get("state")}` }).end();
  }
  if (req.url === "/token") return req.resume().on("end", () => ((signedIn = true), say({ access_token: "a", refresh_token: "r", expires_in: 3600 })));
  asked += 1;
  app.add(req.socket);
  await wait(pace);
  const up = http.request(w.url + req.url, { method: req.method, headers: req.headers }, async (a) => {
    const parts = [];
    for await (const p of a) parts.push(p);
    const body = Buffer.concat(parts);
    if (pace) await wait(body.length / 400);
    if (offline) return req.socket.destroy();
    res.writeHead(a.statusCode, a.headers).end(body);
  });
  up.on("error", () => res.destroy());
  req.pipe(up);
});
await new Promise((r) => front.listen(0, "127.0.0.1", r));
const url = `http://127.0.0.1:${front.address().port}`;

// 80 items in the shipping app, 10 on the Mac, and writing in both.
const files = path.join(tmp, "files");
fs.mkdirSync(files);
sh("python3", "-c", `
import sys, pathlib
sys.path.insert(0, "${root}/blood/compare/importing")
from bench_limits import gen_epub, gen_text_pdf
to = pathlib.Path("${files}")
for n in range(14): gen_epub(to / f"book{n}.epub", num_chapters=6 + n, num_images=2, image_size=40000)
for n in range(4): gen_text_pdf(to / f"paper{n}.pdf", num_pages=5 + n)
`);
const swift = path.join(tmp, "swift");
const books = fs.readdirSync(files).sort().map((f) => path.join(files, f));
await shipping("seed", swift, "0", "60", path.join(root, "target/fixtures/walden.epub"), path.join(root, "target/fixtures/pride-and-prejudice.epub"), ...books);
fs.mkdirSync(path.join(swift, "documents"), { recursive: true });
for (let n = 0; n < 12; n += 1) fs.writeFileSync(path.join(swift, "documents", `${1000 + n}.md`), `# Draft ${n}\n\nWritten on the old phone, ${n}.\n`);
await shipping("sync", swift, url, "phone");
const mac = new MacApp(w, tmp, "mac");
await shipping("seed", mac.data, "60", "70");
fs.mkdirSync(mac.at("Essays/Letters"), { recursive: true });
fs.writeFileSync(mac.at("Essays/Winter light.md"), "The harbour freezes in January.\n");
fs.writeFileSync(mac.at("Essays/Letters/To Ada.md"), "Dear Ada,\nThe ice is out.\n");
await mac.settle(4);
await shipping("sync", swift, url, "phone");
await mac.settle(4);
const library = (data) => read(path.join(data, "library/library.json")).books;
const total = 90;
assert.equal(library(swift).length, total);
assert.equal(library(mac.data).length, total);
console.log(`ok: ${total} items, on both and the server`);

const phone = path.join(tmp, "phone");
fs.mkdirSync(phone);
const count = () => {
  try {
    return library(phone).length;
  } catch {
    return 0;
  }
};
const until = async (what, seconds) => {
  for (let i = 0; i < seconds * 4; i += 1) {
    if (what()) return;
    await wait(250);
  }
  throw new Error(`it never came: ${count()} items`);
};

const since = () => `${((Date.now() - began) / 1000).toFixed(1)} s`;
steps.slow = async () => {
  signedIn = false;
  asked = 0;
  pace = 150;
  began = Date.now();
};
steps.signed = async () => until(() => signedIn, 30);
steps.first = async () => {
  await until(() => count() > 0, 60);
  console.log(`the first ${count()} after ${since()}`);
};
steps.lost = async () => {
  await until(() => asked > 90, 200);
  offline = true;
  for (const socket of app) socket.destroy();
  console.log(`lost the connection after ${asked} requests and ${since()}`);
  await wait(3000);
  console.log(`${count()} items to read without it`);
};
steps.back = async () => {
  await wait(20000);
  offline = false;
  const at = Date.now();
  const had = count();
  await until(() => count() > had, 400);
  const took = Math.round((Date.now() - at) / 1000);
  console.log(`more came ${took} s after the connection did`);
  assert.ok(took <= 65);
};
steps.all = async () => {
  await until(() => count() === total, 600);
  pace = 0;
  console.log(`all ${total} after ${since()}`);
  await until(() => fs.existsSync(path.join(phone, "Writing/Essays/Letters/To Ada.md")), 60);
};
const files_in = (dir) => (fs.existsSync(dir) ? fs.readdirSync(dir).sort() : []);
steps.same = async () => {
  await wait(8000);
  const here = Object.fromEntries(library(phone).map((b) => [b.id, b]));
  const marks = (data, id) => {
    const f = path.join(data, "library/highlights", `${id}.json`);
    const m = fs.existsSync(f) ? read(f) : {};
    return { highlights: m.highlights ?? [], removed: m.removed ?? [] };
  };
  let places = 0;
  let passages = 0;
  for (const b of library(swift)) {
    const p = here[b.id];
    for (const key of ["title", "author", "format", "chapters", "added", "cover", "site", "words", "excerpt", "picture", "icon", "position_at"]) assert.deepEqual(p[key] ?? null, b[key] ?? null, `${b.title}: ${key}`);
    assert.equal(p.position.chapter, b.position.chapter);
    assert.ok(Math.abs(p.position.fraction - b.position.fraction) < 1e-5, b.title);
    if (b.position_at) places += 1;
    const text = path.join("library/books", `${b.id}.json`);
    assert.deepEqual(read(path.join(phone, text)), read(path.join(swift, text)), b.title);
    // One the text never shows stays where the book was opened.
    const words = JSON.stringify(read(path.join(swift, text)));
    const pictures = files_in(path.join(swift, "library/images", b.id)).filter((n) => /\.(jpe?g|png|webp|gif)$/u.test(n) && words.includes(`${b.id}/${n}`));
    for (const n of pictures) assert.deepEqual(fs.readFileSync(path.join(phone, "library/images", b.id, n)), fs.readFileSync(path.join(swift, "library/images", b.id, n)), `${b.title}: ${n}`);
    if (b.cover) assert.ok(fs.existsSync(path.join(phone, "library/covers", b.cover)), b.title);
    assert.deepEqual(marks(phone, b.id), marks(swift, b.id), `${b.title}: highlights`);
    passages += marks(phone, b.id).highlights.length;
  }
  mac.folder = path.join(tmp, "mac/Field notes");
  const notes = mac.tree();
  const own = { ...mac, folder: path.join(phone, "Writing") };
  assert.deepEqual(MacApp.prototype.tree.call(own), notes);
  assert.equal(Object.values(notes).filter((t) => t !== null).length, 14);
  console.log(`the same: ${total} texts with their pictures, ${places} places, ${passages} highlights, ${Object.keys(notes).length} notes and folders`);
};

const run = spawn("bash", ["app/snap.sh", "iphone", "FoundationJourney/testNewPhone"], {
  cwd: path.join(root, "blood"),
  stdio: ["ignore", fs.openSync(`${OUT}.log`, "w"), "inherit"],
  env: { ...process.env, OUT, INKLING_STILLS: "1", INKLING_JOURNEY_TIMEOUT: "1800", TEST_RUNNER_INKLING_PROOF_SERVER: url, TEST_RUNNER_INKLING_PROOF_DATA: phone },
});
const code = await new Promise((r) => run.on("close", r));
front.closeAllConnections();
front.close();
await w.stop();
if (code === 0) fs.rmSync(tmp, { recursive: true });
console.log(code === 0 ? "passed" : `failed, in ${tmp}`);
process.exit(code);
