// A local Worker with its real database, and devices that sync a folder on disk with it.
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import path from "node:path";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

export const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../../..");
const { Miniflare } = createRequire(path.join(root, "server/package.json"))("miniflare");
const out = path.join(root, "blood/out/notes");

export function statements(sql) {
  const all = [];
  let cur = "";
  for (const line of sql.split("\n")) {
    if (line.trimStart().startsWith("--")) continue;
    cur += `${line}\n`;
    const whole = /\bBEGIN\b/u.test(cur) ? /END;\s*$/u.test(cur) : /;\s*$/u.test(cur);
    if (whole) {
      all.push(cur.trim());
      cur = "";
    }
  }
  return all;
}

export function bundle(entry, name) {
  const file = path.resolve(out, name);
  execFileSync("bun", ["build", entry, "--target=browser", "--format=esm", "--external=cloudflare:*", "--outfile", file], { stdio: "pipe" });
  return file;
}

export async function world(tmp, { script, migrations = 99 } = {}) {
  // Its own copy, so that several can run at once.
  script ??= bundle(path.join(root, "blood/compare/notes/entry.ts"), path.join(tmp, "worker.mjs"));
  const config = (file) => ({
    resourcePersistencePath: path.join(tmp, "server"),
    workers: [
      {
        config: {
          name: "inkling",
          compatibilityDate: "2026-04-01",
          manifest: {
            mainModule: "worker.mjs",
            modulesRoot: "/",
            modules: { "worker.mjs": { type: "esm", contents: fs.readFileSync(file, "utf8") } },
          },
          env: { DB: { type: "d1", id: "notes" }, FILES: { type: "kv", id: "files" } },
        },
      },
    ],
  });
  let mf = new Miniflare(config(script));
  const w = {
    faults: () => null,
    requests: 0,
    async migrate(from, to) {
      const db = await mf.getD1Database("DB");
      const dir = path.join(root, "server/migrations");
      for (const f of fs.readdirSync(dir).sort().slice(from, to)) for (const s of statements(fs.readFileSync(path.join(dir, f), "utf8"))) await db.prepare(s).run();
    },
    async deploy(file) {
      await mf.setOptions(config(file));
    },
    async sql(query, ...args) {
      return (await (await mf.getD1Database("DB")).prepare(query).bind(...args).all()).results;
    },
    fetch: (url, init) => mf.dispatchFetch(`http://localhost${url}`, init),
    async stop() {
      server.closeAllConnections();
      server.close();
      await mf.dispose();
    },
  };
  await w.migrate(0, migrations);

  // Requests get lost on the way there, and answers on the way back.
  const server = http.createServer(async (req, res) => {
    w.requests += 1;
    const parts = [];
    try {
      for await (const p of req) parts.push(p);
    } catch {
      return; // The device was killed while it was sending.
    }
    const fault = w.faults();
    if (fault === "request") return req.socket.destroy();
    const a = await mf.dispatchFetch(`http://localhost${req.url}`, {
      method: req.method,
      headers: { "content-type": "application/json" },
      ...(req.method === "GET" ? {} : { body: Buffer.concat(parts) }),
    });
    const body = Buffer.from(await a.arrayBuffer());
    if (a.status >= 500) console.error("server", a.status, body.toString().slice(0, 500));
    if (fault === "answer") return req.socket.destroy();
    res.writeHead(a.status, { "content-type": "application/json" });
    res.end(body);
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  w.url = `http://127.0.0.1:${server.address().port}`;
  return w;
}

export class Device {
  constructor(w, tmp, name, kind) {
    this.w = w;
    this.kind = kind;
    this.home = path.join(tmp, name);
    this.folder = path.join(this.home, "Writing");
    fs.mkdirSync(this.folder, { recursive: true });
    fs.mkdirSync(path.join(this.home, "Trash"));
    this.index = path.join(this.home, "index.sqlite");
  }

  /** Its index of the notes, once it has synced. */
  indexed() {
    return this.index;
  }

  /** `dies` milliseconds in, it is killed. */
  sync({ dies = 0, open = "" } = {}) {
    return this.run(open ? [open] : [], dies);
  }

  /** Changes a note as the app does: see device.blood. */
  change(action, at, name = "", dies = 0) {
    return this.run(["", action, at, name], dies);
  }

  run(more, dies = 0) {
    return new Promise((done) => {
      const args = [this.index, this.folder, path.join(this.home, "Trash"), this.kind, this.w.url, ...more];
      const p = spawn(this.binary ?? path.join(out, "device"), args, { stdio: ["ignore", "inherit", "pipe"] });
      let said = "";
      p.stderr.on("data", (d) => (said += d));
      if (dies) setTimeout(() => p.kill("SIGKILL"), dies);
      p.on("close", (code, signal) => done({ code, signal, said }));
    });
  }

  async settle(times = 8) {
    for (let i = 0; i < times; i += 1) {
      const before = this.tree();
      const r = await this.sync();
      assert.equal(r.code, 0, `${this.home}: ${r.code} ${r.signal} ${r.said}`);
      if (JSON.stringify(before) === JSON.stringify(this.tree())) return;
    }
  }

  /** Every folder (null) and note (its text), by path. */
  tree() {
    const all = {};
    const walk = (dir, at) => {
      for (const e of fs.readdirSync(dir, { withFileTypes: true }).sort((a, b) => (a.name < b.name ? -1 : 1))) {
        if (e.name.startsWith(".")) continue;
        if (e.isDirectory()) {
          all[at + e.name] = null;
          walk(path.join(dir, e.name), `${at + e.name}/`);
        } else all[at + e.name] = fs.readFileSync(path.join(dir, e.name), "utf8");
      }
    };
    walk(this.folder, "");
    return all;
  }

  at(p) {
    return path.join(this.folder, p);
  }
}

/** The Mac app itself, launched once for each sync. */
export class MacApp extends Device {
  constructor(w, tmp, name) {
    super(w, tmp, name, "Mac");
    fs.rmSync(this.folder, { recursive: true });
    this.folder = path.join(this.home, "Field notes");
    fs.mkdirSync(this.folder);
    this.data = path.join(this.home, "Data");
    fs.mkdirSync(this.data);
  }

  /** The app names it after the folder's identity. */
  indexed() {
    const dir = path.join(this.data, "Folders");
    const all = fs.readdirSync(dir).filter((f) => f.endsWith(".sqlite"));
    assert.equal(all.length, 1, all.join(", "));
    return path.join(dir, all[0]);
  }

  sync({ dies = 0, mode = "on" } = {}) {
    return new Promise((done) => {
      const env = { ...process.env, INKLING_SNAPSHOTS: "YES", INKLING_FAKE_AI: "1", INKLING_NOTE_PROOF: "1", INKLING_NOTE_SYNC: mode, INKLING_DATA_DIR: this.data, INKLING_PROOF_SERVER: this.w.url };
      const p = spawn(path.join(out, "Inkling.app/Contents/MacOS/Inkling"), [], { stdio: "inherit", env });
      const late = setTimeout(() => p.kill("SIGKILL"), dies ? dies * 15 : 90000);
      p.on("close", (code, signal) => (clearTimeout(late), done({ code, signal, said: "" })));
    });
  }
}
