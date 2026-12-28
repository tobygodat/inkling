// An index made by the app as it was, brought up by the app as it is.
//   OLD=path/to/device node upgrade.mjs          OLD is device.blood as built before links, with index version 4
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { DatabaseSync } from "node:sqlite";
import { Device, world } from "./world.mjs";

const tmp = fs.mkdtempSync("/private/tmp/inkling-notes.");
const w = await world(tmp);
const a = new Device(w, tmp, "mac", "Mac");
const b = new Device(w, tmp, "phone", "iPhone");
const step = (name) => console.log("ok:", name);

/** Every row of every table there was before links. A name's accents may be written another way since. */
function held(d) {
  const db = new DatabaseSync(d.index, { readOnly: true });
  const out = { version: db.prepare("PRAGMA user_version").get().user_version };
  const tables = ["notes", "note_fts", "history", "intents", "agreed", "remote", "bases", "sync_state", "agent_state", "agent_rules", "suggestions", "agent_write"];
  for (const t of tables) {
    out[t] = db.prepare(`SELECT rowid AS row_id,* FROM ${t} ORDER BY rowid`).all().map((r) => {
      const { linked: _, ...row } = r;
      return t === "notes" ? { ...row, name: row.name.normalize("NFC") } : { ...row };
    });
  }
  assert.equal(db.prepare("PRAGMA integrity_check").get().integrity_check, "ok");
  db.close();
  return out;
}
const same = (now, was) => assert.deepEqual({ ...now, version: 0 }, { ...was, version: 0 });

try {
  for (const d of [a, b]) d.binary = path.resolve(process.env.OLD);
  fs.mkdirSync(a.at("Work"));
  const files = { "Essay.md": "Words.\n", "Other.md": "One [[Essay]] two.\n", "Work/Cafe\u0301.md": "Au lait.\n", "Gone.md": "Bye.\n" };
  for (const [p, text] of Object.entries(files)) fs.writeFileSync(a.at(p), text);
  for (const d of [a, b, a]) await d.settle();
  for (let i = 0; i < 4; i += 1) {
    fs.appendFileSync((i % 2 ? a : b).at("Other.md"), `Line ${i}.\n`);
    for (const d of [a, b, a]) await d.settle();
  }
  assert.equal((await a.change("rename", "Essay.md", "Poem")).code, 0);
  assert.equal((await a.change("delete", "Gone.md")).code, 0);
  await a.settle();
  // Written and not sent yet, so there is a text both had to merge from.
  fs.appendFileSync(a.at("Other.md"), "Not sent.\n");
  // It hears from the server, reads the note, and is then cut off.
  let asked = 0;
  w.faults = () => ((asked += 1) > 1 ? "request" : null);
  assert.notEqual((await a.sync()).code, 0);
  w.faults = () => null;
  const was = held(a);
  assert.equal(was.version, 4);
  assert.ok(was.history.length > 3 && was.agreed.length > 2 && was.remote.length > 2 && was.bases.some((r) => r.body.endsWith("Line 3.\n")) && was.history.some((r) => r.body.endsWith("Not sent.\n")), JSON.stringify(Object.entries(was).map(([k, v]) => [k, v.length])));
  const tree = a.tree();
  step("made by the old app, with versions, what the server has and a text not sent yet");

  // Opened, and nothing else: a change to a note there is none of.
  const now = path.join(path.dirname(new URL(import.meta.url).pathname), "../../out/notes/device");
  a.binary = now;
  for (let i = 0; i < 2; i += 1) {
    assert.equal((await a.change("delete", "Nowhere.md")).code, 7);
    const is = held(a);
    assert.equal(is.version, 5);
    same(is, was);
    assert.deepEqual(a.tree(), tree);
  }
  step("brought up and opened again with every row and file as it was");

  a.binary = path.resolve(process.env.OLD);
  const bytes = fs.readFileSync(a.index);
  assert.notEqual((await a.sync()).code, 0);
  assert.notEqual((await a.change("delete", "Poem.md")).code, 0);
  same(held(a), was);
  assert.equal(held(a).version, 5);
  assert.deepEqual(a.tree(), tree);
  assert.ok(bytes.equals(fs.readFileSync(a.index)));
  step("the old app won't open it, and leaves it and the files alone");

  a.binary = now;
  b.binary = now;
  for (const d of [a, b, a, b]) await d.settle();
  assert.deepEqual(b.tree(), a.tree());
  assert.ok(a.tree()["Other.md"].endsWith("Not sent.\n"));
  assert.equal((await a.change("rename", "Poem.md", "Song")).code, 0);
  fs.writeFileSync(b.at("Late.md"), "[[Poem]]\n");
  for (const d of [a, b, a, b]) await d.settle();
  assert.equal(a.tree()["Late.md"], "[[Song]]\n");
  assert.deepEqual(b.tree(), a.tree());
  step("goes on syncing from there, and sends what it hadn't");
  fs.rmSync(tmp, { recursive: true });
} finally {
  await w.stop();
}
