// Links between notes that move on one device while they are written on another.
//   node links.mjs
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { Device, world } from "./world.mjs";

/** The note a link in the note at `from` is for, as Obsidian has it, read apart from the app's own code. */
export function goal(tree, from, link) {
  const notes = Object.keys(tree).filter((p) => tree[p] !== null);
  if (!link.startsWith("[[")) {
    const raw = link.slice(link.indexOf("](") + 2, -1).replace(/^<|>$/gu, "").split("#")[0];
    const p = path.join(path.dirname(from), decodeURIComponent(raw));
    return notes.find((n) => n === p);
  }
  const want = `${link.slice(2, -2).split("|")[0].split("#")[0]}.md`.toLowerCase();
  const all = notes.filter((n) => n.toLowerCase() === want || n.toLowerCase().endsWith(`/${want}`));
  return all.find((n) => n.toLowerCase() === want) ?? all.sort((a, b) => a.length - b.length)[0];
}

if (process.argv[1] === fileURLToPath(import.meta.url)) await run();

async function run() {
  const tmp = fs.mkdtempSync("/private/tmp/inkling-notes.");
  const w = await world(tmp);
  const a = new Device(w, tmp, "mac", "Mac");
  const b = new Device(w, tmp, "phone", "iPhone");
  const meet = async () => {
    for (let i = 0; i < 3; i += 1) for (const d of [a, b]) await d.settle();
    assert.deepEqual(b.tree(), a.tree());
  };
  const start = async (files) => {
    for (const p of Object.keys(a.tree()).filter((q) => !q.includes("/"))) fs.rmSync(a.at(p), { recursive: true });
    for (const [p, text] of Object.entries(files)) {
      fs.mkdirSync(path.dirname(a.at(p)), { recursive: true });
      fs.writeFileSync(a.at(p), text);
    }
    await meet();
  };
  const did = async (d, ...what) => assert.equal((await d.change(...what)).code, 0, what.join(" "));
  const step = (name) => console.log("ok:", name);
  try {
    await start({ "Essay.md": "Words.\n", "Other.md": "One [[Essay]] two.\n" });
    await did(a, "rename", "Essay.md", "Poem");
    fs.writeFileSync(b.at("Other.md"), "One [[Essay]] and two.\n");
    fs.writeFileSync(b.at("New.md"), "Late [[Essay]] and [here](Essay.md).\n");
    await meet();
    assert.deepEqual(a.tree(), { "New.md": "Late [[Poem]] and [here](Poem.md).\n", "Other.md": "One [[Poem]] and two.\n", "Poem.md": "Words.\n" });
    step("renamed here while the link's own line was edited and a new link was written there");

    await start({ "Essay.md": "Words.\n", "Other.md": "One [[Essay]] two.\n" });
    await did(a, "rename", "Essay.md", "Poem");
    await a.settle();
    // The other device only now sends a link it wrote before it heard.
    fs.writeFileSync(b.at("New.md"), "Late [[Essay]].\n");
    await b.sync();
    await a.sync();
    await meet();
    assert.equal(a.tree()["New.md"], "Late [[Poem]].\n");
    step("a link written before the other device heard of the new name");

    await start({ "Essay.md": "Words, [o](Other.md).\n", "Other.md": "One [[Essay]] two, [e](Essay.md).\n" });
    await did(a, "rename", "Essay.md", "Poem");
    await did(b, "rename", "Essay.md", "Song");
    await meet();
    const name = Object.keys(a.tree()).find((p) => a.tree()[p].startsWith("Words"));
    assert.deepEqual(a.tree(), { [name]: "Words, [o](Other.md).\n", "Other.md": `One [[${name.slice(0, -3)}]] two, [e](${name}).\n` });
    step("renamed on both, and the links follow the name that stays");

    await start({ "Essay.md": "Words, [o](Other.md).\n", "Other.md": "One [e](Essay.md).\n" });
    await did(a, "page", "Essay.md", "First");
    await did(b, "rename", "Other.md", "Else");
    await meet();
    assert.deepEqual(a.tree(), { "Else.md": "One [e](Essay/Essay.md).\n", Essay: null, "Essay/Essay.md": "Words, [o](../Else.md).\n", "Essay/First.md": "" });
    step("a first page here while the note it links to was renamed there");
    fs.rmSync(tmp, { recursive: true });
  } finally {
    await w.stop();
  }
}
