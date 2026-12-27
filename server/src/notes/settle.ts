// Works out what a device's changes make of the notes, without writing anything.

import { z } from "zod";
import type { Env } from "../env";
import { DOCUMENT_ID, whole } from "../http";
import { bytesOf, keyOf, numbered } from "./names";
import type { Draft, Note } from "./store";

const DEEPEST = 48;
const reading = z.union([z.literal(0), z.literal(1)]).nullable();
const editing = z.union([z.literal(0), z.literal(1), z.literal(2)]).nullable();
const parentId = z.union([z.literal(""), z.string().regex(DOCUMENT_ID)]);

export const Change = z.object({
  id: parentId,
  folder: z.boolean(),
  /** Where it was put, and when. Each only if this device changed it, or the item is new. */
  parent: parentId.optional(),
  name: z.string().optional(),
  at: whole,
  /** For a new note: whether the older apps should see it too. */
  draft: z.boolean().optional(),
  text: z.object({ body: z.string(), base: whole, saved_at: whole }).optional(),
  /** Who may read and edit, and what this device last knew them to be. */
  rule: z.object({ reading, editing, was: z.object({ reading, editing }) }).optional(),
  /** Deleted, along with `group`, having seen the text's version `seen`. */
  trash: z.object({ group: z.string().regex(DOCUMENT_ID), seen: whole }).optional(),
  restore: z.boolean().optional(),
});

export type NoteChange = z.infer<typeof Change>;

const stricter = (a: number | null, b: number | null) => (a === null || b === null ? (a ?? b) : Math.min(a, b));

function revive(draft: Draft, n: Note): void {
  if (n.trash === "") return;
  n.trash = "";
  n.trashed_at = 0;
  draft.touched.add(n.id);

  if (n.document > 0) draft.mirrored.add(n.id);
}

/** Whether putting `id` in `parent` keeps the folders a tree no deeper than a device walks. */
function holds(draft: Draft, id: string, parent: string): boolean {
  let at = parent;

  for (let depth = 0; depth < DEEPEST; depth += 1) {
    if (at === "") return true;

    if (at === id) return false;
    const above = draft.notes.get(at);

    if (!above || above.folder !== 1) return false;
    at = above.parent;
  }

  return false;
}

export function apply(draft: Draft, device: string, changes: NoteChange[], hashes: Map<NoteChange, string>): string[] {
  const refused: string[] = [];

  // New folders first, so what goes in them finds them whatever order they came in.
  for (const c of changes) {
    if (draft.notes.has(c.id)) continue;

    if (c.trash || (c.id !== "" && (c.name === undefined || (!c.folder && !c.text)))) continue;
    const name = c.name ?? "";
    draft.notes.set(c.id, {
      id: c.id,
      parent: "",
      name,
      key: keyOf(name),
      folder: c.folder ? 1 : 0,
      version: 0,
      hash: "",
      bytes: 0,
      saved_at: c.at,
      device,
      parent_at: 0,
      name_at: c.at,
      reading: null,
      editing: null,
      trash: "",
      trashed_at: 0,
      document: 0,
      seq: 0,
    });

    if (c.draft && !c.folder) draft.shared.add(c.id);
    draft.touched.add(c.id);
  }

  for (const c of changes) {
    const n = draft.notes.get(c.id);

    if (!n || (n.folder === 1) !== c.folder) continue;

    if (c.parent !== undefined && c.parent !== n.parent && c.at >= n.parent_at && holds(draft, c.id, c.parent)) {
      n.parent = c.parent;
      n.parent_at = c.at;
      draft.touched.add(n.id);
    }

    if (c.name !== undefined && c.name !== n.name && c.at >= n.name_at) {
      n.name = c.name;
      n.key = keyOf(c.name);
      n.name_at = c.at;
      draft.touched.add(n.id);
    }

    if (c.rule) {
      const at_once = n.reading !== c.rule.was.reading || n.editing !== c.rule.was.editing;
      const read = at_once ? stricter(n.reading, c.rule.reading) : c.rule.reading;
      const edit = at_once ? stricter(n.editing, c.rule.editing) : c.rule.editing;

      if (read !== n.reading || edit !== n.editing) {
        n.reading = read;
        n.editing = edit;
        draft.touched.add(n.id);
      }
    }

    if (c.text) {
      const hash = hashes.get(c) ?? "";
      const lost = n.version === 0;

      if (hash === n.hash && !lost) {
        // The same words, perhaps from an answer that never reached the device.
        revive(draft, n);
      } else if (c.text.base === n.version || lost) {
        n.version = Math.max(n.version, c.text.base) + 1;
        n.hash = hash;
        n.bytes = bytesOf(c.text.body);
        n.saved_at = c.text.saved_at;
        n.device = device;
        draft.texts.push({ id: n.id, version: n.version, text: c.text.body });
        draft.touched.add(n.id);

        if (n.document > 0 || draft.shared.has(n.id)) draft.mirrored.add(n.id);
        revive(draft, n);
      } else {
        refused.push(n.id);
      }
    }

    if (c.restore) revive(draft, n);
    else if (c.trash && n.trash === "" && (c.folder || c.trash.seen === n.version)) {
      n.trash = c.trash.group;
      n.trashed_at = c.at;
      draft.touched.add(n.id);

      if (n.document > 0) draft.mirrored.add(n.id);
    }
  }

  return refused;
}

/** A folder stays while something live is in it, and a deleted one comes back for what is put in it. */
export async function keepFoldersInUse(env: Env, draft: Draft, changes: NoteChange[]): Promise<void> {
  const gone: string[] = [];

  for (const c of changes) if (c.trash && c.folder && draft.touched.has(c.id) && draft.notes.get(c.id)?.trash) gone.push(c.id);

  if (gone.length > 0) {
    const { results } = await env.DB.prepare(
      "SELECT id, parent FROM notes WHERE trash = '' AND parent IN (SELECT value FROM json_each(?))",
    )
      .bind(JSON.stringify(gone))
      .all<{ id: string; parent: string }>();

    for (const child of results) {
      const known = draft.notes.get(child.id);

      if (known && (known.trash !== "" || known.parent !== child.parent)) continue;
      const folder = draft.notes.get(child.parent);

      if (folder) revive(draft, folder);
    }
  }

  for (const id of draft.touched) {
    // Up to the top each time: a folder passed before may have been brought back since.
    for (let n = draft.notes.get(id); n && n.trash === "" && n.parent !== ""; n = draft.notes.get(n.parent)) {
      const above = draft.notes.get(n.parent);

      if (above) revive(draft, above);
      else n.parent = "";
    }
  }
}

interface Sibling {
  id: string;
  parent: string;
  key: string;
}

/** Live items with these places, besides those being changed. */
async function siblings(env: Env, draft: Draft, places: [parent: string, key: string][]): Promise<Set<string>> {
  const { results } = await env.DB.prepare(
    `SELECT n.id, n.parent, n.key FROM json_each(?) w
     JOIN notes n ON n.parent = json_extract(w.value, '$[0]') AND n.key = json_extract(w.value, '$[1]') WHERE n.trash = '' AND n.id <> ''`,
  )
    .bind(JSON.stringify(places))
    .all<Sibling>();

  const taken = new Set<string>();

  for (const s of results) if (!draft.touched.has(s.id)) taken.add(`${s.parent}/${s.key}`);

  return taken;
}

/** Gives a number to a name another item in the folder has. */
export async function nameApart(env: Env, draft: Draft): Promise<void> {
  let open: Note[] = [];

  for (const id of draft.touched) {
    const n = draft.notes.get(id);

    if (n && n.trash === "" && n.id !== "") open.push(n);
  }

  // Whoever had the name longest keeps it.
  open.sort((a, b) => a.name_at - b.name_at || (a.id < b.id ? -1 : 1));
  const settledKeys = new Set<string>();
  const wanted = new Map(open.map((n) => [n.id, n.name]));

  for (let n = 1; open.length > 0; n += 1) {
    const taken = await siblings(env, draft, open.map((o) => [o.parent, o.key]));
    const left: Note[] = [];

    for (const o of open) {
      const place = `${o.parent}/${o.key}`;

      if (taken.has(place) || settledKeys.has(place)) {
        o.name = numbered(wanted.get(o.id) ?? o.name, o.folder === 1, n + 1);
        o.key = keyOf(o.name);
        left.push(o);
      } else {
        settledKeys.add(place);
      }
    }

    open = left;
  }
}
