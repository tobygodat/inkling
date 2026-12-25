// A device (a data folder and a Keychain) and the app that runs on it: the original client or the
// Blood one, a process each, whose every request passes through here and can be made to fail.
import { spawn } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import readline from "node:readline";
import { fileURLToPath } from "node:url";
import { consent } from "./world.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
const BINARY = { swift: path.join(here, "target/release/swift-client"), blood: path.join(here, "target/blood-client") };
let seed = Date.now() % 1_000_000_007;

export class Killed extends Error {}

export class Device {
  constructor(worker, root, name, kind) {
    Object.assign(this, { worker, name, kind, dir: path.join(root, name), keys: path.join(root, `${name}.keychain.json`), pages: {}, requests: [] });
    fs.mkdirSync(this.dir, { recursive: true });
    /** Decides what happens to a request: undefined, "offline" (never sent), "lost" (sent, no answer) or "kill". */
    this.fault = () => undefined;
  }

  async open(engine) {
    await this.close();
    this.engine = engine;
    const child = spawn(BINARY[engine], [], { stdio: ["pipe", "pipe", "inherit"], env: { PATH: process.env.PATH, HOME: path.join(this.dir, "home"), INKLING_FAKE_AI: "1", INKLING_DATA_DIR: this.dir } });
    child.stdin.on("error", () => {});
    this.child = child;
    this.lines = readline.createInterface({ input: child.stdout })[Symbol.asyncIterator]();
    this.write({ dir: this.dir, keys: this.keys, kind: this.kind, server: this.worker.origin, seed: (seed += 7919) });
    await this.answer();
    return this;
  }

  write(value) { this.child.stdin.write(`${JSON.stringify(value)}\n`); }

  async close(signal) {
    if (!this.child) return;
    const child = this.child;
    this.child = null;
    if (signal) child.kill(signal); else child.stdin.end();
    if (child.exitCode === null && child.signalCode === null) await new Promise((r) => child.once("close", r));
  }

  async answer() {
    for (;;) {
      const { value, done } = await this.lines.next();
      if (done) throw new Error(`${this.name} (${this.engine}) stopped`);
      const m = JSON.parse(value);
      if (m.rpc !== "http") return m;
      this.requests.push(`${m.method} ${m.url.replace(this.worker.origin, "")}`);
      const fault = this.fault(m);
      if (fault === "offline") { this.write({ offline: true }); continue; }
      const reply = await this.send(m);
      if (fault === "kill") { await this.close("SIGKILL"); throw new Killed(); }
      this.write(fault === "lost" ? { offline: true } : reply);
    }
  }

  async send(m) {
    if (!m.url.startsWith(this.worker.origin)) {
      const page = this.pages[m.url];
      return page ? { status: 200, body_b64: Buffer.from(page).toString("base64") } : { status: 404, body_b64: "" };
    }
    const headers = Object.fromEntries(m.headers);
    if (m.body_type) headers["content-type"] = m.body_type;
    const r = await fetch(m.url, { method: m.method, headers, redirect: "manual", body: m.method === "GET" || !m.body_type ? undefined : Buffer.from(m.body_b64, "base64") });
    return { status: r.status, body_b64: Buffer.from(await r.arrayBuffer()).toString("base64") };
  }

  /** Runs one command and gives back what the app said, an error too. */
  async ask(op, args = {}) {
    this.write({ op, ...args });
    return this.answer();
  }

  async do(op, args = {}) {
    const r = await this.ask(op, args);
    if (!r.ok) throw new Error(`${this.name} (${this.engine}) ${op}: ${r.error}`);
    return r.value;
  }

  async signIn() {
    const url = await this.do("begin");
    const r = await this.ask("finish", { callback: await consent(this.worker, url) });
    if (!r.ok) throw new Error(`${this.name} (${this.engine}) sign-in: ${r.error}`);
  }

  /** One sync as the app runs it. `between` happens after the fetch, before it is applied. */
  async trySync({ between, open = null, held = [] } = {}) {
    const fetched = await this.ask("fetch");
    if (between) await between();
    return fetched.ok ? this.ask("apply", { open, held }) : fetched;
  }

  async sync(options) {
    const r = await this.trySync(options);
    if (!r.ok) throw new Error(`${this.name} (${this.engine}) sync: ${r.error}`);
    return r.value;
  }

  json(file) { return JSON.parse(fs.readFileSync(path.join(this.dir, file), "utf8")); }
  file(id) { return path.join(this.dir, "documents", `${id}.md`); }
  text(id) { return fs.existsSync(this.file(id)) ? fs.readFileSync(this.file(id), "utf8") : null; }
  documents() {
    const dir = path.join(this.dir, "documents");
    return Object.fromEntries((fs.existsSync(dir) ? fs.readdirSync(dir) : []).filter((f) => f.endsWith(".md")).sort().map((f) => [f.slice(0, -3), fs.readFileSync(path.join(dir, f), "utf8")]));
  }
  signIn_() { return JSON.parse(JSON.parse(fs.readFileSync(this.keys, "utf8"))["server-sign-in"] ?? "null"); }
  index() { return fs.existsSync(path.join(this.dir, "library/library.json")) ? this.json("library/library.json").books : []; }
  setIndex(books) { fs.writeFileSync(path.join(this.dir, "library/library.json"), JSON.stringify({ ...this.json("library/library.json"), books })); }
  marks(id) {
    const file = path.join(this.dir, "library/highlights", `${id}.json`);
    return fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, "utf8")) : { highlights: [], removed: [] };
  }
}
