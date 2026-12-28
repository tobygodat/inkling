// Notes that hold notes, changed apart on two devices, and beside a build from before there were any.
//   node pages.mjs [OLD_DEVICE]   OLD_DEVICE is device.blood built from a commit before pages.
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { Device, world } from "./world.mjs";

const tmp = fs.mkdtempSync("/private/tmp/inkling-notes.");
const w = await world(tmp);
const old = process.argv[2];
let n = 0;
/** A pair of devices with the same folder, on an account of its own by its names. */
async function pair(files, other) {
  n += 1;
  const a = new Device(w, tmp, `a${n}`, "Mac");
  const b = new Device(w, tmp, `b${n}`, "iPhone");
  if (other) b.binary = path.resolve(other);
  await meet(a, b);
  for (const p of Object.keys(a.tree()).filter((q) => !q.includes("/"))) fs.rmSync(a.at(p), { recursive: true });
  for (const [p, text] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(a.at(p)), { recursive: true });
    fs.writeFileSync(a.at(p), text);
  }
  await meet(a, b);
  assert.deepEqual(b.tree(), a.tree());
  return [a, b];
}
async function meet(a, b) {
  for (let i = 0; i < 3; i += 1) for (const d of [a, b]) await d.settle();
  assert.deepEqual(b.tree(), a.tree());
}
const did = async (d, ...what) => assert.equal((await d.change(...what)).code, 0, what.join(" "));
const step = (name) => console.log("ok:", name);

try {
  let [a, b] = await pair({ "Essay.md": "One.\n" });
  await did(a, "page", "Essay.md", "First");
  fs.appendFileSync(b.at("Essay.md"), "From the phone.\n");
  await meet(a, b);
  assert.deepEqual(a.tree(), { Essay: null, "Essay/Essay.md": "One.\nFrom the phone.\n", "Essay/First.md": "" });
  step("a first page here and an edit there both stay, in the page");

  [a, b] = await pair({ "Essay.md": "One.\n" });
  await did(a, "page", "Essay.md", "Here");
  await did(b, "page", "Essay.md", "There");
  await meet(a, b);
  assert.deepEqual(Object.keys(a.tree()), ["Essay", "Essay/Essay.md", "Essay/Here.md", "Essay/There.md"]);
  step("a first page on each makes one page of the note, with both");

  await did(a, "rename", "Essay/Essay.md", "Poem");
  await did(b, "page", "Essay/There.md", "Deep");
  fs.appendFileSync(b.at("Essay/Essay.md"), "Late.\n");
  await meet(a, b);
  assert.deepEqual(a.tree(), { Poem: null, "Poem/Here.md": "", "Poem/Poem.md": "One.\nLate.\n", "Poem/There": null, "Poem/There/Deep.md": "", "Poem/There/There.md": "" });
  step("renamed here while a page and words were added there");

  await did(a, "rename", "Poem/Poem.md", "Ode");
  await did(b, "rename", "Poem/Poem.md", "Song");
  await meet(a, b);
  const top = Object.keys(a.tree())[0];
  assert.ok(["Ode", "Song"].includes(top) && a.tree()[`${top}/${top}.md`] === "One.\nLate.\n", JSON.stringify(a.tree()));
  step("renamed on both, the page keeps one name and its words");

  [a, b] = await pair({});
  fs.writeFileSync(a.at("Essay.md"), "Mac.\n");
  await did(a, "page", "Essay.md", "Mac page");
  fs.writeFileSync(b.at("Essay.md"), "Phone.\n");
  await did(b, "page", "Essay.md", "Phone page");
  await meet(a, b);
  const t = a.tree();
  for (const who of ["Mac", "Phone"]) {
    const words = Object.keys(t).find((p) => t[p] === `${who}.\n`);
    assert.equal(path.basename(words), `${path.basename(path.dirname(words))}.md`, JSON.stringify(t));
    assert.ok(`${path.dirname(words)}/${who} page.md` in t, JSON.stringify(t));
  }
  step("two notes of one name, each with pages, stay two, each with its own");

  [a, b] = await pair({ "Essay/Essay.md": "One.\n", "Essay/A.md": "A.\n" });
  await did(a, "delete", "Essay/Essay.md");
  fs.appendFileSync(b.at("Essay/A.md"), "Kept.\n");
  await meet(a, b);
  assert.ok(Object.values(a.tree()).some((x) => x?.includes("Kept.")), JSON.stringify(a.tree()));
  step("deleted here, a page edited there stays");

  [a, b] = await pair({ "Same.md": "One.\n" });
  if (process.env.SAME) b.binary = path.resolve(process.env.SAME);
  for (const d of [a, b]) fs.writeFileSync(d.at("Same.md"), "Two.\n");
  await a.settle();
  fs.rmSync(a.at("Same.md"));
  await meet(a, b);
  assert.deepEqual(a.tree(), {});
  step("edited alike on both and then deleted on one, it goes on both");

  if (old) {
    [a, b] = await pair({ "Essay.md": "One.\n", "Else.md": "Else.\n" }, old);
    await did(a, "page", "Essay.md", "First");
    await did(a, "move", "Else.md", "Essay/First.md");
    await meet(a, b);
    assert.deepEqual(Object.keys(b.tree()), ["Essay", "Essay/Essay.md", "Essay/First", "Essay/First/Else.md", "Essay/First/First.md"]);
    fs.appendFileSync(b.at("Essay/First/Else.md"), "Older.\n");
    fs.renameSync(b.at("Essay"), b.at("Poem"));
    await meet(a, b);
    assert.equal(a.tree()["Poem/First/Else.md"], "Else.\nOlder.\n");
    await did(a, "rename", "Poem/First/First.md", "Second");
    fs.rmSync(b.at("Poem/Essay.md"));
    await meet(a, b);
    assert.deepEqual(Object.keys(a.tree()), ["Poem", "Poem/Second", "Poem/Second/Else.md", "Poem/Second/Second.md"]);
    step("an older build shows every note, and its edits, moves and deletions come back");
  }
  fs.rmSync(tmp, { recursive: true });
} catch (e) {
  console.log("in", tmp);
  throw e;
} finally {
  await w.stop();
}
