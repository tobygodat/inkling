// The notes as rows of D1, and the one transaction that changes them.

import type { Env } from "../env";
import { bytesOf } from "./names";

export interface Note {
  id: string;
  parent: string;
  name: string;
  key: string;
  folder: number;
  version: number;
  hash: string;
  bytes: number;
  saved_at: number;
  device: string;
  parent_at: number;
  name_at: number;
  reading: number | null;
  editing: number | null;
  trash: string;
  trashed_at: number;
  /** In step with this version of the older apps' document. 0: not one. Below 0: it was one, up to there. */
  document: number;
  seq: number;
}

export interface NoteText {
  id: string;
  version: number;
  text: string;
}

/** What one request changes, before it is committed. */
export interface Draft {
  notes: Map<string, Note>;
  touched: Set<string>;
  texts: NoteText[];
  /** New notes the older apps should see too. */
  shared: Set<string>;
  /** Notes whose row in `documents` has to follow. */
  mirrored: Set<string>;
}

/** The longest text the older apps' `documents` row takes: a row of D1 holds 2 MB. */
const MAX_DOCUMENT_BYTES = 1_500_000;

/** Characters in one row of `note_texts`: at most 3 bytes each. */
const PART = 500_000;

/** Bytes of JSON in one bound value, well inside D1's 2 MB. */
const BOUND = 1_000_000;
const KEPT_VERSIONS = 50;

export const COLUMNS =
  "id, parent, name, key, folder, version, hash, bytes, saved_at, device, parent_at, name_at, reading, editing, trash, trashed_at, document, seq";

export interface Clock {
  seq: number;
  stale: number;
}

export async function clockOf(env: Env): Promise<Clock> {
  const clock = await env.DB.prepare("SELECT seq, stale FROM note_clock WHERE id = 1").first<Clock>();

  if (!clock) throw new Error("note_clock has no row.");

  return clock;
}

export const draftOf = (notes: Map<string, Note>): Draft => ({ notes, touched: new Set(), texts: [], shared: new Set(), mirrored: new Set() });

/** The items with these ids and every folder above them. */
export async function withFolders(env: Env, ids: string[]): Promise<Map<string, Note>> {
  const { results } = await env.DB.prepare(
    `WITH RECURSIVE up (id) AS (
       SELECT value FROM json_each(?)
       UNION SELECT n.parent FROM up JOIN notes n ON n.id = up.id WHERE n.parent <> ''
     ) SELECT ${COLUMNS} FROM notes WHERE id IN (SELECT id FROM up)`,
  )
    .bind(JSON.stringify(ids))
    .all<Note>();

  return new Map(results.map((n) => [n.id, n]));
}

/** Splits rows into bound values D1 takes. */
function* bound<Row>(rows: Row[]): Generator<string> {
  let part: string[] = [];
  let size = 0;

  for (const row of rows) {
    const line = JSON.stringify(row);
    const bytes = bytesOf(line);

    if (part.length > 0 && size + bytes > BOUND) {
      yield `[${part.join(",")}]`;
      part = [];
      size = 0;
    }

    part.push(line);
    size += bytes + 1;
  }

  if (part.length > 0) yield `[${part.join(",")}]`;
}

/** Never between the two halves of one character. */
export function* parts(text: string): Generator<string> {
  let at = 0;

  while (at < text.length || at === 0) {
    let end = Math.min(text.length, at + PART);
    const last = text.charCodeAt(end - 1);

    if (end < text.length && last >= 0xd8_00 && last <= 0xdb_ff) end -= 1;
    yield text.slice(at, end);

    if (end === text.length) return;
    at = end;
  }
}

/** Writes it all at once, or nothing if anything changed since `clock` was read. */
export async function commit(env: Env, clock: Clock, draft: Draft, stale = 0): Promise<boolean> {
  if (draft.touched.size === 0) return true;
  const seq = clock.seq + 1;
  const db = env.DB;

  // The clock can't be null, so a moved one fails this statement and the batch with it.
  const batch = [db.prepare("UPDATE note_clock SET seq = CASE WHEN seq = ? THEN seq + 1 END WHERE id = 1").bind(clock.seq)];
  const latest = new Map(draft.texts.map((t) => [t.id, t.text]));

  for (const id of draft.mirrored) {
    const n = draft.notes.get(id);

    if (!n) continue;
    const text = latest.get(id);
    const deleted = n.trash === "" ? 0 : 1;

    if (n.bytes > MAX_DOCUMENT_BYTES) {
      // Too long for the older apps, so theirs stays as it was and this one goes on without it.
      // Below 0 keeps the version it left at, so only a later one of theirs comes in.
      n.document = -Math.abs(n.document);
    } else if (draft.shared.has(id)) {
      n.document = 1;
      batch.push(
        db
          .prepare("INSERT INTO documents (id, text, saved_at, device, version, deleted) VALUES (?, ?, ?, ?, 1, ?)")
          .bind(id, text ?? "", n.saved_at, n.device, deleted),
      );
    } else {
      n.document += 1;
      batch.push(
        db
          .prepare("UPDATE documents SET text = coalesce(?, text), saved_at = ?, device = ?, version = ?, deleted = ? WHERE id = ?")
          .bind(text ?? null, n.saved_at, n.device, n.document, deleted, id),
      );
    }
  }

  const rows: Note[] = [];

  for (const id of draft.touched) {
    const n = draft.notes.get(id);

    if (n) rows.push(Object.assign(n, { seq }));
  }

  const fields = COLUMNS.split(", ");

  for (const value of bound(rows)) {
    batch.push(
      db
        .prepare(
          `INSERT INTO notes (${COLUMNS}) SELECT ${fields.map((f) => `json_extract(value, '$.${f}')`).join(", ")} FROM json_each(?) WHERE true
           ON CONFLICT (id) DO UPDATE SET ${fields.slice(1).map((f) => `${f} = excluded.${f}`).join(", ")}`,
        )
        .bind(value),
    );
  }

  const pieces: { id: string; version: number; part: number; text: string }[] = [];

  for (const t of draft.texts) {
    let part = 0;

    for (const text of parts(t.text)) {
      // JSON in SQLite ends a string at a zero byte, so such a text goes in by itself.
      if (text.includes("\0")) {
        batch.push(db.prepare("INSERT OR REPLACE INTO note_texts (id, version, part, text) VALUES (?, ?, ?, ?)").bind(t.id, t.version, part, text));
      } else {
        pieces.push({ id: t.id, version: t.version, part, text });
      }

      part += 1;
    }
  }

  for (const value of bound(pieces)) {
    batch.push(
      db
        .prepare(
          `INSERT OR REPLACE INTO note_texts (id, version, part, text)
           SELECT json_extract(value, '$.id'), json_extract(value, '$.version'), json_extract(value, '$.part'), json_extract(value, '$.text') FROM json_each(?)`,
        )
        .bind(value),
    );
  }

  const old: { id: string; to: number }[] = [];

  for (const t of draft.texts) if (t.version > KEPT_VERSIONS) old.push({ id: t.id, to: t.version - KEPT_VERSIONS });

  if (old.length > 0) {
    batch.push(
      db
        .prepare(
          `DELETE FROM note_texts WHERE rowid IN (SELECT t.rowid FROM json_each(?) o JOIN note_texts t
           ON t.id = json_extract(o.value, '$.id') AND t.version <= json_extract(o.value, '$.to'))`,
        )
        .bind(JSON.stringify(old)),
    );
  }

  // The writes to `documents` above moved the clock too.
  batch.push(db.prepare("UPDATE note_clock SET seq = ?, stale = ? WHERE id = 1").bind(seq, stale));

  try {
    await db.batch(batch);
  } catch (e) {
    if ((await clockOf(env)).seq !== clock.seq) return false;
    throw e;
  }

  return true;
}
