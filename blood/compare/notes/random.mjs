// Devices that make changes apart, lose requests and get killed, end up the same with nothing lost.
//   node random.mjs [SEED] [ROUNDS] [SEEDS]
// With MAC=1 the first is the Mac app, as compare/app/notes.py builds it. With PAGES=0 no note gets pages. With LINKS=1
// notes link to each other, and in the end every link must still be to the note it was written for.
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { DatabaseSync } from "node:sqlite";
import { goal } from "./links.mjs";
import { Device, MacApp, world } from "./world.mjs";

const first = Number(process.argv[2] ?? 1);
const rounds = Number(process.argv[3] ?? 40);
const seeds = Number(process.argv[4] ?? 1);

function random(seed) {
  let s = seed >>> 0;
  const next = () => {
    s = (s + 0x6d2b79f5) >>> 0;
    let t = Math.imul(s ^ (s >>> 15), 1 | s);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
  return { next, below: (n) => Math.floor(next() * n), pick: (l) => l[Math.floor(next() * l.length)] };
}

const NAMES = ["Essay", "essay", "Draft", "Notes", "Ideas", "Café", "Journal", "Plan"];

async function run(seed) {
  const r = random(seed);
  const tmp = fs.mkdtempSync("/private/tmp/inkling-notes.");
  const w = await world(tmp);
  const devices = [process.env.MAC ? new MacApp(w, tmp, "mac") : new Device(w, tmp, "mac", "Mac"), new Device(w, tmp, "phone", "iPhone"), new Device(w, tmp, "other", "iPhone")];
  // Every line ever written has a mark of its own. One stops counting when it is deleted where it can be seen.
  const alive = new Map();
  let n = 0;
  const line = (what) => {
    const mark = `m${(n += 1)}m`;
    alive.set(mark, what);
    return `${what} ${mark}\n`;
  };
  const gone = (text) => {
    for (const m of text.match(/m\d+m/gu) ?? []) alive.delete(m);
  };
  const log = [];
  // With links no two notes ever share a name, so there is no doubt which note one is for. The first line says which it is.
  const linking = process.env.LINKS === "1";
  let names = 0;
  const called = (loose) => (linking ? `${r.pick(NAMES)} ${(names += 1)}` : `${r.pick(NAMES)}${loose}`);
  const own = (text) => text?.match(/^note (\d+)n/mu)?.[1];
  const link = (tree, from) => {
    const to = r.pick(Object.keys(tree).filter((p) => own(tree[p])));
    if (!to) return "";
    const bare = to.slice(0, -3);
    const near = path.relative(path.dirname(from), to);
    const at = r.pick([`[[${path.basename(bare)}]]`, `[[${bare}]]`, `[[${near.startsWith("../") ? "" : "./"}${near.slice(0, -3)}]]`, `[[${path.basename(bare)}#Part|words]]`, `[words](${encodeURI(near)})`, `[words](<${near}>)`]);
    return ` ${at}→${own(tree[to])}n`;
  };

  // As the app does it: a page in a note, and notes with pages renamed, moved and deleted as one.
  const nest = async (d, say) => {
    const tree = d.tree();
    const notes = Object.keys(tree).filter((p) => tree[p] !== null);
    if (!notes.length) return;
    const p = r.pick(notes);
    const kind = r.below(10);
    const dies = r.below(6) === 0 ? 3 + r.below(25) : 0;
    const name = called(r.below(3) || "");
    const inside = (q) => q === p || (words(p) && q.startsWith(`${path.dirname(p)}/`));
    if (kind < 5) {
      if (p.split("/").length > 7) return;
      const { code, signal } = await d.change("page", p, name, dies);
      say(`page ${name} in ${p}: ${code ?? signal}`);
    } else if (kind < 7) {
      const { code, signal } = await d.change("rename", p, name, dies);
      say(`rename ${p} to ${name}: ${code ?? signal}`);
    } else if (kind < 9) {
      const to = r.pick(notes);
      if (inside(to) || to.split("/").length > 7) return;
      const { code, signal } = await d.change("move", p, to, dies);
      say(`move ${p} into ${to}: ${code ?? signal}`);
    } else {
      const { code } = await d.change("delete", p);
      if (code === 0) gone(notes.filter(inside).map((q) => tree[q]).join("\n"));
      say(`delete ${p} and its pages: ${code}`);
    }
  };
  const words = (p) => p.includes("/") && path.basename(p).toLowerCase() === `${path.basename(path.dirname(p))}.md`.toLowerCase();

  const change = (d, who) => {
    const tree = d.tree();
    const notes = Object.keys(tree).filter((p) => tree[p] !== null);
    const folders = Object.keys(tree).filter((p) => tree[p] === null);
    const dir = r.below(3) === 0 || folders.length === 0 ? "" : `${r.pick(folders)}/`;
    const free = (p) => !fs.existsSync(d.at(p));
    const kind = r.below(100);
    const say = (s) => log.push(`${who}: ${s}`);
    if (kind < 18) {
      const p = `${dir}${called(r.below(3) || "")}.md`;
      if (!free(p)) return;
      let text = linking ? `note ${names}n\n\n` : "";
      for (let i = r.below(6); i >= 0; i -= 1) text += line("first");
      fs.writeFileSync(d.at(p), text);
      say(`new ${p}`);
    } else if (kind < 28) {
      const p = `${dir}${r.pick(NAMES)} folder${r.below(3) || ""}`;
      if (!free(p) || p.split("/").length > 6) return;
      fs.mkdirSync(d.at(p));
      say(`folder ${p}`);
    } else if (kind < 68) {
      if (!notes.length) return;
      const p = r.pick(notes);
      const lines = tree[p].split("\n").slice(0, -1);
      const at = r.below(lines.length + 1);
      const drop = !linking && r.below(3) === 0 && at < lines.length ? 1 : 0;
      gone(lines.slice(at, at + drop).join("\n"));
      const more = line("edit").trimEnd();
      // Often in a line that has a link already, which is where putting it right gets in the way.
      const linked = linking ? lines.findIndex((l) => l.includes("→")) : -1;
      if (linked > 0 && r.below(3) === 0) lines[linked] += ` ${more}`;
      else if (linking) lines.splice(Math.max(at, 1), 0, `${more}${r.below(2) ? link(tree, p) : ""}`, "");
      else lines.splice(at, drop, more);
      const text = `${lines.join("\n")}\n`;
      if (r.below(4) === 0) {
        // As some editors save: another file takes its place.
        fs.writeFileSync(d.at(`${p}.tmp`), text);
        fs.renameSync(d.at(`${p}.tmp`), d.at(p));
      } else fs.writeFileSync(d.at(p), text);
      say(`edit ${p}`);
    } else if (kind < 78) {
      if (!notes.length) return;
      const p = r.pick(notes);
      const to = `${r.below(2) ? dir : p.slice(0, p.lastIndexOf("/") + 1)}${called(r.below(4) || "")}.md`;
      if (!free(to)) return;
      fs.renameSync(d.at(p), d.at(to));
      say(`move ${p} → ${to}`);
    } else if (kind < 88) {
      if (!folders.length) return;
      const p = r.pick(folders);
      const to = `${r.below(2) ? dir : p.slice(0, p.lastIndexOf("/") + 1)}${r.pick(NAMES)} folder${r.below(4) || ""}`;
      if (!free(to) || `${to}/`.startsWith(`${p}/`)) return;
      fs.renameSync(d.at(p), d.at(to));
      say(`move ${p}/ → ${to}/`);
    } else if (kind < 96) {
      if (!notes.length) return;
      const p = r.pick(notes);
      gone(tree[p]);
      fs.rmSync(d.at(p));
      say(`delete ${p}`);
    } else {
      if (!folders.length) return;
      const p = r.pick(folders);
      for (const q of notes) if (q.startsWith(`${p}/`)) gone(tree[q]);
      fs.rmSync(d.at(p), { recursive: true });
      say(`delete ${p}/`);
    }
  };

  try {
    for (let i = 0; i < rounds; i += 1) {
      const d = r.pick(devices);
      const who = path.basename(d.home);
      for (let k = r.below(7); k > 0; k -= 1) {
        if (process.env.PAGES !== "0" && !(d instanceof MacApp) && r.below(4) === 0) await nest(d, (s) => log.push(`${who}: ${s}`));
        else change(d, who);
      }
      if (r.below(3) === 0) continue;
      w.faults = () => (r.below(12) === 0 ? r.pick(["request", "answer"]) : null);
      const dies = r.below(5) === 0 ? 5 + r.below(120) : 0;
      const got = await d.sync({ dies });
      log.push(`${who}: sync ${got.code ?? got.signal} ${got.said.trim()}`);
      // The app stops at 162 when a request is lost.
      assert.ok(got.signal || [0, 5].includes(got.code) || (d instanceof MacApp && got.code === 162), `sync answered ${got.code} ${got.said}`);
      // Two at once.
      if (r.below(4) === 0) await Promise.all(devices.map((x) => x.sync()));
    }
    w.faults = () => null;
    for (let i = 0; i < 6; i += 1) for (const d of devices) await d.settle();
    const trees = devices.map((d) => d.tree());
    assert.deepEqual(trees[1], trees[0]);
    assert.deepEqual(trees[2], trees[0]);
    const all = Object.values(trees[0]).join("\n");
    const lost = [...alive].filter(([m]) => !all.includes(m));
    assert.deepEqual(lost, []);
    // The app asks for more than its folder.
    const alone = devices.filter((d) => !(d instanceof MacApp));
    const before = w.requests;
    for (const d of alone) assert.equal((await d.sync()).code, 0);
    assert.equal(w.requests - before, alone.length, "a settled folder asks once and sends nothing");
    let held = 0;
    if (linking) {
      const where = new Map();
      for (const [p, text] of Object.entries(trees[0])) if (own(text)) where.set(own(text), [...(where.get(own(text)) ?? []), p]);
      // A note edited here and deleted there can come back as a second note with the same first line. A link may
      // have been for the one that is gone.
      const twice = new Map();
      // Where any device ever saw each note. A link that never worked from a place the app saw to a place it saw was
      // written, and the note then moved and saved as another file, before any sync looked.
      const seen = new Map();
      for (const d of devices) {
        const db = new DatabaseSync(d.indexed(), { readOnly: true });
        for (const { id, body } of db.prepare("SELECT id, body FROM history").all()) {
          if (own(body)) twice.set(own(body), (twice.get(own(body)) ?? new Set()).add(id));
        }
        const places = db.prepare("SELECT path FROM notes WHERE id=?1 UNION SELECT path FROM earlier WHERE pk=(SELECT pk FROM notes WHERE id=?1)");
        for (const [note, ids] of twice) {
          for (const id of ids) for (const { path: at } of places.all(id)) seen.set(note, (seen.get(note) ?? new Set()).add(at));
        }
        db.close();
      }
      const broken = [];
      for (const [p, text] of Object.entries(trees[0])) {
        for (const m of text?.matchAll(/(\[\[[^\]]+\]\]|\[words\]\((?:<[^>]*>|[^)]*)\))→(\d+)n/gu) ?? []) {
          const at = where.get(m[2]);
          // Deleted, or kept twice after two edits of one line.
          // One that was moved and saved as another file at once is a new note, and nothing says where it was.
          if (at?.length !== 1 || twice.get(m[2])?.size !== 1 || twice.get(own(text))?.size !== 1 || p.includes(", edited on")) continue;
          const from = [...(seen.get(own(text)) ?? [])];
          const worked = [...(seen.get(m[2]) ?? [])].some((t) => from.some((q) => goal({ [q]: "", [t]: "" }, q, m[1]) === t));
          const now = goal(trees[0], p, m[1]) === at[0];
          if (!worked && !now) continue;
          held += 1;
          if (!now) broken.push(`${p}: ${m[1]} for ${at[0]}`);
        }
      }
      assert.deepEqual(broken, []);
    }
    const beside = Object.keys(trees[0]).filter((p) => p.includes(", edited on")).length;
    console.log(`seed ${seed}: ${Object.keys(trees[0]).length} items, ${alive.size} lines, ${beside} kept beside, ${linking ? `${held} links held, ` : ""} ${w.requests} requests`);
    fs.rmSync(tmp, { recursive: true });
  } catch (e) {
    console.log(log.join("\n"));
    console.log(`seed ${seed} failed, in ${tmp}`);
    throw e;
  } finally {
    await w.stop();
  }
}

for (let s = first; s < first + seeds; s += 1) await run(s);
