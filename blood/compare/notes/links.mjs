// Links between notes that move on one device while they are written on another.
//   node links.mjs          With MAC=1 the Mac app itself puts them right, as compare/app/note_links.py builds it.
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { Device, MacApp, world } from "./world.mjs";

/** The note a link in the note at `from` is for, as Obsidian has it, read apart from the app's own code. */
export function goal(tree, from, link) {
  const notes = Object.keys(tree).filter((p) => tree[p] !== null);
  if (!link.startsWith("[[")) {
    const raw = link.slice(link.indexOf("](") + 2, -1).replace(/^<|>$/gu, "").split("#")[0];
    const p = path.join(path.dirname(from), decodeURIComponent(raw));
    return notes.find((n) => n === p);
  }
  const want = `${link.slice(2, -2).split("|")[0].split("#")[0]}.md`.toLowerCase();
  if (/^\.\.?\//u.test(want)) return notes.find((n) => n.toLowerCase() === path.join(path.dirname(from).toLowerCase(), want));
  const all = notes.filter((n) => n.toLowerCase() === want || n.toLowerCase().endsWith(`/${want}`));
  return all.find((n) => n.toLowerCase() === want) ?? all.sort((a, b) => a.length - b.length)[0];
}

if (process.argv[1] === fileURLToPath(import.meta.url)) await (process.env.MAC ? app() : run());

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

    // Names no note had before: one that a deleted note had too could be for either.
    await start({ "Rain.md": "Words, [o](Other.md).\n", "Other.md": "One [[Rain]] two, [e](Rain.md).\n" });
    await did(a, "rename", "Rain.md", "Mist");
    await did(b, "rename", "Rain.md", "Fog");
    await meet();
    const name = Object.keys(a.tree()).find((p) => a.tree()[p].startsWith("Words"));
    assert.deepEqual(a.tree(), { [name]: "Words, [o](Other.md).\n", "Other.md": `One [[${name.slice(0, -3)}]] two, [e](${name}).\n` });
    step("renamed on both, and the links follow the name that stays");

    await start({ "Pond.md": "Words, [o](Reed.md).\n", "Reed.md": "One [e](Pond.md).\n" });
    await did(a, "page", "Pond.md", "First");
    await did(b, "rename", "Reed.md", "Rush");
    await meet();
    assert.deepEqual(a.tree(), { "Rush.md": "One [e](Pond/Pond.md).\n", Pond: null, "Pond/Pond.md": "Words, [o](../Rush.md).\n", "Pond/First.md": "" });
    step("a first page here while the note it links to was renamed there");

    // A link that says the way, where the top folder has another note of the new name.
    for (const [mover, writer, near, far] of [[a, b, "Heron", "Dusk"], [b, a, "Plover", "Dawn"]]) {
      await start({ [`${far}.md`]: "Different.\n", [`Work/${near}.md`]: "Near.\n", "Work/Plan.md": `One [[./${near}#Main|it]] two.\n` });
      await did(mover, "rename", `Work/${near}.md`, far);
      fs.writeFileSync(writer.at("Work/Plan.md"), `One [[./${near}#Main|it]] and two.\n`);
      fs.writeFileSync(writer.at("Work/Late.md"), `Late [[./${near}]].\n`);
      await meet();
      const settled = { Work: null, [`${far}.md`]: "Different.\n", [`Work/${far}.md`]: "Near.\n", "Work/Late.md": `Late [[./${far}]].\n`, "Work/Plan.md": `One [[./${far}#Main|it]] and two.\n` };
      assert.deepEqual(a.tree(), settled);
      await meet();
      assert.deepEqual(a.tree(), settled);
    }
    step("a link that says the way still does, with a note of the new name at the top");

    await start({ "Teal.md": "Different.\n", "Home/In.md": "", "Work/Snipe.md": "Near.\n", "Work/Deep/Log.md": "One [[../Snipe]] two.\n" });
    await did(a, "rename", "Work/Snipe.md", "Teal");
    await did(b, "move", "Work/Deep/Log.md", "Home");
    await meet();
    assert.equal(a.tree()["Home/Log.md"], "One [[../Work/Teal]] two.\n");
    assert.equal(a.tree()["Work/Teal.md"], "Near.\n");
    step("a link that says the way, whose note was renamed here while its own note moved there");

    // Where the links can't be for one note, nobody chooses for him: both texts stay, on both devices.
    // The names are new each time, so that no deleted note is the reason.
    let turn = 0;
    const both = async (what, move, ...lines) => {
      for (const flip of [false, true]) {
        turn += 1;
        const own = (text) => text.replace(/Essay|Poem|Ode/gu, (word) => `${word} ${turn}`);
        const [line, mine, theirs] = lines.map(own);
        const [one, two] = flip ? [theirs, mine] : [mine, theirs];
        await start({ [own("Essay.md")]: "Words.\n", [own("Home/Poem.md")]: "Of home.\n", [own("Work/Poem.md")]: "Of work.\n", "Other.md": `${line}\n` });
        if (move) await did(a, "rename", ...move.map(own));
        fs.writeFileSync(a.at("Other.md"), `${one}\n`);
        fs.writeFileSync(b.at("Other.md"), `${two}\n`);
        await meet();
        const kept = Object.entries(a.tree()).filter(([p]) => p.startsWith("Other")).map(([, text]) => text);
        assert.deepEqual(kept.sort(), [`${mine}\n`, `${theirs}\n`].sort(), what);
      }
      step(`both kept: ${what}`);
    };
    await both("one link pointed at two notes of one name", null, "One [[Essay]] two.", "One [[Home/Poem]] two.", "One [[Work/Poem]] two.");
    await both("the same after the note it was for was renamed", ["Essay.md", "Ode"], "One [[Essay]] two.", "One [[Home/Poem]] two.", "One [[Work/Poem]] two.");
    await both("links to notes there are none of", null, "One [[Essay]] two.", "One [[A/Gone]] two.", "One [[B/Gone]] two.");
    await both("a link to two pages of the web", null, "[r](https://example.org/docs) a", "[r](https://a.example/docs) a", "[r](https://b.example/docs) a");
    await both("a link pointed elsewhere where the other wrote", null, "One [[Essay]] two.", "One [[Work/Poem]] two.", "One [[Essay]] and two.");

    // Pictures aren't synced, so each device has its own copies. The folder the note goes to has another map.
    for (const [n, mover, other] of [[1, a, b], [2, b, a]]) {
      const [work, home] = [`Work${n}`, `Home${n}`];
      const right = `![[../${work}/map.png|300]] ![m](../${work}/map.png)\n\n`;
      // Each has a second way there from the start, which is no sign that the first was put right.
      const ways = `![w](../${work}/map.png) [s](Map.md) [t](../${work}/Map.md)\n`;
      const led = ways.replace("(Map.md)", `(../${work}/Map.md)`);
      const here = "![n](map.png) ![[./map.png]]\n";
      for (const [p, text] of [[`${work}/Plan.md`, `![[./map.png|300]] ![m](map.png)\n\nWords.\n\n${ways}`], [`${work}/Log.md`, `![[./map.png|300]] ![m](map.png)\n\nWords.\n\n${ways}`], [`${work}/Map.md`, "Of work.\n"], [`${home}/Map.md`, "Of home.\n"]]) {
        fs.mkdirSync(path.dirname(a.at(p)), { recursive: true });
        fs.writeFileSync(a.at(p), text);
      }
      await meet();
      for (const d of [a, b]) for (const dir of [work, home]) fs.writeFileSync(d.at(`${dir}/map.png`), dir);
      await did(mover, "move", `${work}/Plan.md`, home);
      fs.writeFileSync(other.at(`${work}/Plan.md`), `![[./map.png|300]] ![m](map.png)\n\nMore words.\n\n${ways}`);
      await meet();
      assert.equal(a.tree()[`${home}/Plan.md`], `${right}More words.\n\n${led}`);
      // The other device hears of the move, the links put right and new ones for the picture there all at once.
      await did(mover, "move", `${work}/Log.md`, home);
      assert.equal(mover.tree()[`${home}/Log.md`], `${right}Words.\n\n${led}`);
      fs.appendFileSync(mover.at(`${home}/Log.md`), here);
      await mover.settle();
      await meet();
      const settled = a.tree();
      assert.deepEqual(Object.keys(settled).filter((p) => p.startsWith(home) && p.includes(", edited ")), []);
      assert.equal(settled[`${home}/Log.md`], `${right}Words.\n\n${led}${here}`);
      await meet();
      assert.deepEqual(a.tree(), settled);
    }
    step("pictures beside a note that moved to where another has their name, and new links to that one");
    fs.rmSync(tmp, { recursive: true });
  } finally {
    await w.stop();
  }
}

/** Each time only the Mac has seen the link, so nothing else can have put it right. */
async function app() {
  const tmp = fs.mkdtempSync("/private/tmp/inkling-notes.");
  const w = await world(tmp);
  const mac = new MacApp(w, tmp, "mac");
  const phone = new Device(w, tmp, "phone", "iPhone");
  const launch = async (mode) => assert.equal((await mac.sync({ mode })).code, 0);
  const step = (name) => console.log("ok:", name);
  try {
    fs.writeFileSync(mac.at("Essay.md"), "Words.\n");
    fs.writeFileSync(mac.at("Other.md"), "One [[Essay]] and [e](Essay.md).\n");
    await launch("off");
    fs.renameSync(mac.at("Essay.md"), mac.at("Poem.md"));
    await launch("off");
    assert.equal(mac.tree()["Other.md"], "One [[Poem]] and [e](Poem.md).\n");
    for (const dir of ["Work", "Home"]) {
      fs.mkdirSync(mac.at(dir));
      fs.writeFileSync(mac.at(`${dir}/map.png`), dir);
    }
    fs.writeFileSync(mac.at("Work/Plan.md"), "![[./map.png|300]] ![m](map.png)\n");
    await launch("off");
    fs.renameSync(mac.at("Work/Plan.md"), mac.at("Home/Plan.md"));
    await launch("off");
    const plan = "![[../Work/map.png|300]] ![m](../Work/map.png)\n";
    assert.equal(mac.tree()["Home/Plan.md"], plan);
    await launch("off");
    assert.equal(mac.tree()["Home/Plan.md"], plan);
    for (const dir of ["Work", "Home"]) fs.rmSync(mac.at(`${dir}/map.png`));
    step("renamed in Finder while the app was closed, with no sync");

    await launch("on");
    await phone.settle();
    assert.deepEqual(phone.tree(), mac.tree());
    assert.equal((await phone.change("rename", "Poem.md", "Song")).code, 0);
    await phone.settle();
    fs.writeFileSync(mac.at("Late.md"), "Late [[Poem]] and [p](Poem.md).\n");
    await launch("on");
    assert.equal(mac.tree()["Late.md"], "Late [[Song]] and [p](Song.md).\n");
    step("renamed on the phone, linked from a note only the Mac has");

    await phone.settle();
    assert.equal((await phone.change("page", "Song.md", "First")).code, 0);
    await phone.settle();
    fs.writeFileSync(mac.at("Later.md"), "Later [[Song]] and [s](Song.md).\n");
    await launch("on");
    assert.equal(mac.tree()["Later.md"], "Later [[Song]] and [s](Song/Song.md).\n");
    await phone.settle();
    await launch("on");
    assert.deepEqual(phone.tree(), mac.tree());
    step("given its first page on the phone, linked from a note only the Mac has");
    fs.rmSync(tmp, { recursive: true });
  } catch (e) {
    console.log("in", tmp, mac.tree());
    throw e;
  } finally {
    await w.stop();
  }
}
