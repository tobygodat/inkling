#!/usr/bin/env node
// Real SIGKILL (`kill -9`) crash-recovery test loop against the compiled Blood `sync-driver`.
// Spawns `sync-driver` in `kill_churn` mode, kills it with SIGKILL at swept delays while it is
// actively writing drafts, library.json, highlights, settings, sync.json, and syncing with Fake,
// then restarts a fresh process in `kill_verify` mode and asserts zero lost/corrupt data and zero
// resurrected deletes.

import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import readline from "node:readline";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const driverBin = path.join(__dirname, "target", "sync-driver");

assert.ok(fs.existsSync(driverBin), `Missing ${driverBin}; build sync-driver first`);

const ROUNDS = Number(process.env.KILL_ROUNDS || 40);

function runVerify(root, serverFile, round, stage) {
  return new Promise((resolve, reject) => {
    const child = spawn(driverBin, [], { stdio: ["pipe", "pipe", "inherit"] });
    const rl = readline.createInterface({ input: child.stdout });
    let out = null;
    rl.on("line", (line) => {
      out = JSON.parse(line);
      child.stdin.end();
    });
    child.on("close", (code) => {
      if (!out) return reject(new Error(`kill_verify exited ${code} without output`));
      resolve(out);
    });
    child.stdin.write(
      `${JSON.stringify({ mode: "kill_verify", root, server_file: serverFile, round: String(round), stage })}\n`,
    );
  });
}

async function runKillRound(root, serverFile, round, delayMs) {
  let lastStage = "";
  let completedNormally = false;
  let killed = false;

  await new Promise((resolve) => {
    const child = spawn(driverBin, [], { stdio: ["pipe", "pipe", "pipe"] });
    const rl = readline.createInterface({ input: child.stdout });
    rl.on("line", (line) => {
      try {
        const msg = JSON.parse(line);
        if (msg.committed) lastStage = msg.committed;
        if (msg.done) {
          completedNormally = true;
          child.stdin.end();
        }
      } catch {
        // Partial line right as SIGKILL hit.
      }
    });
    const timer = setTimeout(() => {
      if (!completedNormally && child.exitCode === null) {
        killed = true;
        child.kill("SIGKILL");
      }
    }, delayMs);
    child.on("close", () => {
      clearTimeout(timer);
      resolve();
    });
    child.stdin.write(
      `${JSON.stringify({ mode: "kill_churn", root, server_file: serverFile, round: String(round) })}\n`,
    );
  });

  const verified = await runVerify(root, serverFile, round, lastStage);
  assert.equal(
    verified.ok,
    true,
    `round=${round} delayMs=${delayMs} killed=${killed} stage=${lastStage}: verify failed: ${JSON.stringify(verified)}`,
  );
  return { killed, lastStage };
}

async function main() {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "blood-kill9-"));
  const dataDir = path.join(tmpDir, "data");
  const serverFile = path.join(tmpDir, "server.json");
  fs.mkdirSync(dataDir, { recursive: true });

  let killedCount = 0;
  const stageHits = new Map();
  try {
    for (let r = 0; r < ROUNDS; r++) {
      // Sweep 0..39ms so SIGKILL hits across startup, doc writes, sync, library, highlights, settings, incoming.
      const delayMs = (r % 20) * 2 + (r % 3);
      const { killed, lastStage } = await runKillRound(dataDir, serverFile, r, delayMs);
      if (killed) killedCount += 1;
      stageHits.set(lastStage || "<before-first-commit>", (stageHits.get(lastStage || "<before-first-commit>") || 0) + 1);
    }
    assert.ok(killedCount > 0, "Expected at least one round to be interrupted by SIGKILL");
    const summary = [...stageHits.entries()].map(([k, v]) => `${k}=${v}`).join(", ");
    console.log(`PASS kill-9: ${ROUNDS} rounds (${killedCount} SIGKILLed mid-flight), stages=[${summary}], 0 data loss / 0 corrupt JSON / 0 resurrected deletes`);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
