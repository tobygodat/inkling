// Folders of notes under `/v1/notes`. A device pulls what changed since its cursor, and pushes what it
// changed: a text on the version it was made on, a place, a deletion, or who may edit.
//
// - A text made on an older version is refused, and the device merges it or keeps both. An edit brings a
//   deleted note back, with the folders it is in.
// - Of two moves or two renames, the later wins. A move that would put a folder inside itself, or a name
//   already taken in the folder, is settled here, and the device follows.
// - Of two changes to an agent setting made at once, the stricter wins.
//
// The older apps keep `documents`. A note with `document` above 0 is also a row there: what is written here
// goes there in the same transaction, and what they write comes in here at the next request (`takeIn`).
//
// D1 has no interactive transactions, so each change is worked out from what was read and committed only
// if the clock hasn't moved since. Otherwise it is worked out again.

import { z } from "zod";
import type { Env } from "../env";
import { DOCUMENT_ID, Refused, json, readJson, sha256Hex, whole } from "../http";
import { settled } from "./documents";
import { bytesOf, nameFits } from "./names";
import { Change, type NoteChange, apply, keepFoldersInUse, nameApart } from "./settle";
import { COLUMNS, type Note, type NoteText, commit, draftOf, withFolders } from "./store";

/** The longest a device keeps, as `NOTE_LIMIT` in blood/app/note_disk.blood. */
const MAX_NOTE_BYTES = 8 * 1024 * 1024;
const PAGE = 1000;

/** Bytes of text in one answer. The first text always goes, whatever its size. */
const ANSWER_BYTES = 1_000_000;

export async function serveNotes(request: Request, env: Env): Promise<Response> {
  const url = new URL(request.url);
  const route = `${request.method} ${url.pathname}`;

  if (route === "GET /v1/notes") return listNotes(url, env);

  if (route === "POST /v1/notes") return pushNotes(request, env);

  if (route === "POST /v1/notes/texts") return readTexts(request, env);

  return json({ error: "Not found." }, 404);
}

const shown = (n: Note) => ({
  id: n.id,
  parent: n.parent,
  name: n.name,
  folder: n.folder === 1,
  version: n.version,
  hash: n.hash,
  bytes: n.bytes,
  saved_at: n.saved_at,
  device: n.device,
  reading: n.reading,
  editing: n.editing,
  trash: n.trash,
  trashed_at: n.trashed_at,
  draft: n.document > 0,
});

const CURSOR = /^(\d{1,15})\.([A-Za-z0-9_-]{0,64})$/u;

/** What changed after `after`, a page at a time: the latest state of each item, deleted ones too, without texts. */
async function listNotes(url: URL, env: Env): Promise<Response> {
  const clock = await settled(env);
  const m = CURSOR.exec(url.searchParams.get("after") ?? "0.");

  if (!m) throw new Refused(400, "That isn’t a cursor.");
  let from = Number(m[1]);
  let past = m[2] ?? "";

  // A device ahead of the server has seen what the server has since lost. It starts again.
  const reset = from > clock.seq;

  if (reset) {
    from = 0;
    past = "";
  }

  const { results } = await env.DB.prepare(
    `SELECT ${COLUMNS} FROM notes WHERE seq > ?1 OR (seq = ?1 AND id > ?2) ORDER BY seq, id LIMIT ${PAGE + 1}`,
  )
    .bind(from, past)
    .all<Note>();

  const more = results.length > PAGE;
  const page = results.slice(0, PAGE);
  const last = page.at(-1);
  const next = more && last ? `${last.seq}.${last.id}` : `${clock.seq}.${AFTER_ALL}`;

  return json({ notes: page.map((n) => shown(n)), next, more, reset });
}

/** Sorts after every id, so a cursor at the clock's value has seen all of it. */
const AFTER_ALL = "z".repeat(64);

const Wanted = z.object({
  texts: z.array(z.object({ id: z.string().regex(DOCUMENT_ID), version: whole })).max(200),
});

/** The texts asked for, as many as fit in one answer. One that is no longer kept comes back as null. */
async function readTexts(request: Request, env: Env): Promise<Response> {
  const { texts } = await readJson(request, Wanted, "Say which texts, by note and version.");

  const { results: sizes } = await env.DB.prepare(
    `SELECT t.id, t.version, sum(length(CAST(t.text AS BLOB))) AS bytes FROM json_each(?) w
     JOIN note_texts t ON t.id = json_extract(w.value, '$.id') AND t.version = json_extract(w.value, '$.version')
     GROUP BY t.id, t.version`,
  )
    .bind(JSON.stringify(texts))
    .all<{ id: string; version: number; bytes: number }>();

  const sized = new Map(sizes.map((s) => [`${s.id} ${s.version}`, s.bytes]));
  const answered: { id: string; version: number; text: string | null }[] = [];
  const found: typeof texts = [];
  let room = ANSWER_BYTES;

  for (const t of texts) {
    const size = sized.get(`${t.id} ${t.version}`);

    if (size === undefined) {
      answered.push({ id: t.id, version: t.version, text: null });
    } else if (found.length === 0 || size <= room) {
      found.push(t);
      room -= size;
    }
  }

  if (found.length > 0) {
    const { results } = await env.DB.prepare(
      `SELECT t.id, t.version, t.text FROM json_each(?) w
       JOIN note_texts t ON t.id = json_extract(w.value, '$.id') AND t.version = json_extract(w.value, '$.version')
       ORDER BY t.id, t.version, t.part`,
    )
      .bind(JSON.stringify(found))
      .all<NoteText>();

    const joined = new Map<string, string>();

    for (const r of results) {
      const at = `${r.id} ${r.version}`;
      joined.set(at, (joined.get(at) ?? "") + r.text);
    }

    for (const t of found) answered.push({ id: t.id, version: t.version, text: joined.get(`${t.id} ${t.version}`) ?? null });
  }

  return json({ texts: answered });
}

const Push = z.object({ device: z.string().max(64), changes: z.array(Change).max(200) });

/** Takes a device's changes and answers with each item as it now stands, and the texts it refused. */
async function pushNotes(request: Request, env: Env): Promise<Response> {
  const { device, changes } = await readJson(request, Push, "Those changes are incomplete.");

  for (const c of changes) {
    if (c.id === "" && (!c.folder || c.parent !== undefined || c.name !== undefined || c.text || c.trash)) {
      throw new Refused(400, "The top folder only has agent settings.");
    }

    if (c.name !== undefined && !nameFits(c.name, c.folder)) throw new Refused(400, `“${c.name}” can’t be a name here.`);

    if (c.folder && c.text) throw new Refused(400, "A folder has no text.");

    if (c.text && bytesOf(c.text.body) > MAX_NOTE_BYTES) throw new Refused(413, "Notes can be up to 8 MB.");
  }

  const hashes = new Map<NoteChange, string>();

  for (const c of changes) if (c.text) hashes.set(c, await sha256Hex(c.text.body));

  for (let tries = 0; tries < 8; tries += 1) {
    const clock = await settled(env);
    const seeds = new Set<string>();

    for (const c of changes) {
      seeds.add(c.id);

      if (c.parent) seeds.add(c.parent);
    }

    const draft = draftOf(await withFolders(env, [...seeds]));
    const refused = apply(draft, device, changes, hashes);
    await keepFoldersInUse(env, draft, changes);
    await nameApart(env, draft);

    if (await commit(env, clock, draft)) {
      const notes: ReturnType<typeof shown>[] = [];

      for (const id of new Set(changes.map((c) => c.id))) {
        const n = draft.notes.get(id);

        if (n) notes.push(shown(n));
      }

      return json({ notes, refused });
    }
  }

  throw new Refused(503, "The notes are busy. Try again in a moment.");
}
