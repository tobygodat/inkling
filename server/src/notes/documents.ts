// The older apps' side: what they wrote to `documents` comes in among the notes.

import type { Env } from "../env";
import { Refused, sha256Hex } from "../http";
import { bytesOf, keyOf, nameFor } from "./names";
import { keepFoldersInUse, nameApart } from "./settle";
import { type Clock, type Draft, type Note, clockOf, commit, draftOf, withFolders } from "./store";

interface DocumentRow {
  id: string;
  text: string;
  saved_at: number;
  device: string;
  version: number;
  deleted: number;
}

/** The clock, once everything the older apps wrote is among the notes. */
export async function settled(env: Env): Promise<Clock> {
  for (let tries = 0; tries < 64; tries += 1) {
    const clock = await clockOf(env);

    if (clock.stale === 0) return clock;
    await takeIn(env, clock);
  }

  throw new Refused(503, "The notes are busy. Try again in a moment.");
}

/** Some of what the older apps wrote. When there is no more, the clock stops being stale. */
async function takeIn(env: Env, clock: Clock): Promise<void> {
  // One deleted before it was ever a note stays only where it is.
  const { results } = await env.DB.prepare(
    `SELECT d.id, d.text, d.saved_at, d.device, d.version, d.deleted FROM documents d LEFT JOIN notes n ON n.id = d.id
     WHERE (n.id IS NULL AND d.deleted = 0) OR (n.id IS NOT NULL AND abs(n.document) <> d.version) ORDER BY d.saved_at LIMIT 20`,
  ).all<DocumentRow>();

  if (results.length === 0) {
    await env.DB.prepare("UPDATE note_clock SET stale = 0 WHERE id = 1 AND seq = ?").bind(clock.seq).run();

    return;
  }

  const draft = draftOf(await withFolders(env, results.map((d) => d.id)));

  for (const d of results) {
    const hash = await sha256Hex(d.text);
    let n = draft.notes.get(d.id);

    if (n && n.document <= 0 && n.hash !== hash) {
      // The same id, but never in step: both texts stay, each as a note, and the older apps see both.
      await keepApart(env, draft, d, hash, n);
      continue;
    }

    if (!n) {
      const name = nameFor(d.text);
      n = {
        id: d.id,
        parent: "",
        name,
        key: keyOf(name),
        folder: 0,
        version: 0,
        hash: "",
        bytes: 0,
        saved_at: d.saved_at,
        device: d.device,
        parent_at: 0,
        name_at: 0,
        reading: null,
        editing: null,
        trash: "",
        trashed_at: 0,
        document: d.version,
        seq: 0,
      };
      draft.notes.set(d.id, n);
    }

    if (n.hash !== hash) {
      n.version += 1;
      n.hash = hash;
      n.bytes = bytesOf(d.text);
      draft.texts.push({ id: d.id, version: n.version, text: d.text });
    }

    n.saved_at = d.saved_at;
    n.device = d.device;
    n.document = d.version;
    draft.touched.add(d.id);

    if (d.deleted === 0) {
      n.trash = "";
      n.trashed_at = 0;
    } else if (n.trash === "") {
      n.trash = d.id;
      n.trashed_at = d.saved_at;
    }
  }

  await keepFoldersInUse(env, draft, []);
  await nameApart(env, draft);
  // There may be more.
  await commit(env, clock, draft, 1);
}

async function keepApart(env: Env, draft: Draft, d: DocumentRow, hash: string, n: Note): Promise<void> {
  const id = crypto.randomUUID();
  const name = nameFor(d.text);
  draft.notes.set(id, {
    ...n,
    id,
    name,
    key: keyOf(name),
    version: 1,
    hash,
    bytes: bytesOf(d.text),
    saved_at: d.saved_at,
    device: d.device,
    parent_at: 0,
    name_at: 0,
    reading: null,
    editing: null,
    trash: "",
    trashed_at: 0,
    document: 0,
  });
  draft.texts.push({ id, version: 1, text: d.text });
  draft.touched.add(id);
  draft.shared.add(id);
  draft.mirrored.add(id);

  const { results } = await env.DB.prepare("SELECT text FROM note_texts WHERE id = ? AND version = ? ORDER BY part").bind(n.id, n.version).all<{ text: string }>();
  n.document = d.version;
  // A new version of the same words, so `commit` sends them to `documents`.
  n.version += 1;
  draft.texts.push({ id: n.id, version: n.version, text: results.map((r) => r.text).join("") });
  draft.touched.add(n.id);
  draft.mirrored.add(n.id);
}

/**
 * Which of the older apps' documents an agent may read: those in folders the owner opened to agents. Before
 * any device keeps folders there is nothing to go by but the consent given at sign-in, as before.
 */
export const READABLE = `(NOT EXISTS (SELECT 1 FROM notes WHERE notes.id = documents.id) OR coalesce((
  WITH RECURSIVE up (id, reading, parent, depth) AS (
    SELECT id, reading, parent, 0 FROM notes WHERE notes.id = documents.id
    UNION ALL SELECT n.id, n.reading, n.parent, up.depth + 1 FROM up JOIN notes n ON n.id = up.parent WHERE up.id <> ''
  ) SELECT reading FROM up WHERE reading IS NOT NULL ORDER BY depth LIMIT 1), 0) = 1)`;

/** What an agent hears when there is writing, but none it may read. */
export const CLOSED = "The writer hasn’t opened a folder to agents. They can allow reading in Inkling, in the folder’s agent settings.";
