// The iPhone app in the simulator against a local Worker, with a Mac's folder on the other side:
//   node compare/notes/phone.mjs OUT     (after `blood build notes_device.main -o out/notes/device`)
// FoundationJourney/testWritingSync drives the app and asks for each step here by GET /proof/STEP.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import path from "node:path";
import { DatabaseSync } from "node:sqlite";
import { Device, root, world } from "./world.mjs";

const tmp = fs.mkdtempSync("/private/tmp/inkling-notes.");
const w = await world(tmp);
const mac = new Device(w, tmp, "mac", "Mac");
let updated = false;
const names = async () => (await w.sql("SELECT name FROM notes WHERE trash = '' AND id <> '' ORDER BY name")).map((n) => n.name);
const until = async (what) => {
  for (let i = 0; i < 60; i += 1) {
    if (await what()) return;
    await new Promise((r) => setTimeout(r, 500));
  }
  throw new Error("it never came");
};
const steps = {
  // The drafts are on the server, which doesn't keep folders yet.
  async drafts() {
    await until(async () => (await w.sql("SELECT id FROM documents")).length === 3);
  },
  async update() {
    updated = true;
  },
  // The phone's drafts and its folder are up. The Mac takes them, and adds its own.
  async mac() {
    await until(async () => (await names()).includes("Essays") && (await names()).includes("Winter light.md"));
    await mac.settle();
    assert.ok(mac.tree()["Essays/Winter light.md"].includes("harbour"));
    fs.mkdirSync(mac.at("Essays/Letters/2026"), { recursive: true });
    fs.writeFileSync(mac.at("Essays/Letters/2026/To Ada.md"), "Dear Ada,\nThe ice is out.\n");
    await mac.settle();
  },
  // Both change the same line apart.
  async clash() {
    fs.writeFileSync(mac.at("Essays/Winter light.md"), mac.tree()["Essays/Winter light.md"].replace("freezes in January", "thaws in March"));
    await mac.settle();
  },
  async same() {
    await until(async () => (await names()).some((n) => n.includes(", edited on")));
    await mac.settle();
    const all = Object.values(mac.tree()).join("\n");
    assert.ok(all.includes("thaws in March") && all.includes("opens in June"), all);
    assert.equal((await w.sql("SELECT id FROM documents WHERE deleted = 1")).length, 0);
  },
  // The phone lets agents read Essays. The Mac hears of it, and has them ask before they change anything.
  async agents() {
    const rule = () => {
      const db = new DatabaseSync(mac.index);
      try {
        return { ...db.prepare("SELECT r.reading, r.editing FROM agent_rules r JOIN notes n ON n.id = r.id WHERE n.path = 'Essays'").get() };
      } finally {
        db.close();
      }
    };
    await until(async () => (await w.sql("SELECT reading FROM notes WHERE name = 'Essays'"))[0].reading === 1);
    await mac.settle();
    assert.equal(rule().reading, 1);
    const db = new DatabaseSync(mac.index);
    db.exec("UPDATE agent_rules SET editing = 1 WHERE id = (SELECT id FROM notes WHERE path = 'Essays')");
    db.close();
    await mac.settle();
    assert.equal((await w.sql("SELECT editing FROM notes WHERE name = 'Essays'"))[0].editing, 1);
  },
};
const front = http.createServer(async (req, res) => {
  const step = req.url.match(/^\/proof\/(\w+)$/u);
  const end = (status, body) => (res.writeHead(status, { "content-type": "application/json" }), res.end(body));
  if (step) {
    try {
      await steps[step[1]]();
      console.log("ok:", step[1]);
      return end(200, "{}");
    } catch (e) {
      console.log("failed:", step[1], e.message);
      return end(500, JSON.stringify({ error: e.message }));
    }
  }
  if (!updated && req.url.startsWith("/v1/notes")) return end(404, '{"error":"Not found."}');
  const up = http.request(w.url + req.url, { method: req.method, headers: req.headers }, (a) => (res.writeHead(a.statusCode, a.headers), a.pipe(res)));
  up.on("error", () => res.destroy());
  req.pipe(up);
});
await new Promise((r) => front.listen(0, "127.0.0.1", r));
const run = spawn("bash", ["app/snap.sh", "iphone", "FoundationJourney/testWritingSync"], {
  cwd: path.join(root, "blood"),
  stdio: ["ignore", fs.openSync(`${process.argv[2]}.log`, "w"), "inherit"],
  env: { ...process.env, OUT: process.argv[2], INKLING_STILLS: "1", TEST_RUNNER_INKLING_PROOF_SERVER: `http://127.0.0.1:${front.address().port}` },
});
const code = await new Promise((r) => run.on("close", r));
front.closeAllConnections();
front.close();
await w.stop();
if (code === 0) fs.rmSync(tmp, { recursive: true });
console.log(code === 0 ? "passed" : `failed, in ${tmp}`);
process.exit(code);
