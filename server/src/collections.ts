// His collections under `/v1/collections`: one shelf for all devices, kept as they send it. A device takes
// what is here, joins it with its own (blood/books/collections.blood, where two copies join the same way in
// any order) and writes the result on the version it took. A write on an older one is refused with 409, so
// it joins again and nothing a device decided is lost.

import { z } from "zod";
import type { Env } from "./env";
import { Refused, json, readUpTo, whole } from "./http";
import { parts } from "./notes/store";

/** Room for about 40,000 pieces in collections. */
const MAX_SHELF_BYTES = 8 * 1024 * 1024;

// Loose, so a field a newer app adds is kept for the other devices rather than dropped here.
const Shelf = z.looseObject({
  version: z.literal(1),
  sorting: z.boolean(),
  sorting_at: whole,
  collections: z.array(z.looseObject({ id: z.string().min(1), name: z.string().min(1) })),
  members: z.array(z.looseObject({ collection: z.string().min(1), item: z.string().min(1), inside: z.boolean(), by_hand: z.boolean(), at: whole })),
});

const ShelfWrite = z.object({ base: whole, shelf: Shelf });

export async function serveCollections(request: Request, env: Env): Promise<Response> {
  if (request.method === "GET") return getCollections(env);

  if (request.method === "PUT") return putCollections(request, env);

  return json({ error: "Not found." }, 404);
}

/** The latest shelf and its version, or version 0 and null before the first write. */
async function getCollections(env: Env, status = 200): Promise<Response> {
  const { results } = await env.DB.prepare(
    "SELECT version, text FROM collection_parts WHERE version = (SELECT max(version) FROM collection_parts) ORDER BY part",
  ).all<{ version: number; text: string }>();

  const shelf = results.map((row) => row.text).join("");

  // Put together as text: it was checked on its way in.
  return new Response(`{"version":${results[0]?.version ?? 0},"shelf":${shelf || "null"}}`, { status, headers: { "content-type": "application/json" } });
}

async function putCollections(request: Request, env: Env): Promise<Response> {
  const body = await readUpTo(request.body, MAX_SHELF_BYTES);

  if (!body) throw new Refused(413, "Those collections are larger than the server takes.");
  const write = shelfWrite(body);
  const version = write.base + 1;
  const texts = [...parts(JSON.stringify(write.shelf))];

  // One transaction. Each part goes in only while `base` is still the latest, and part 0, which makes this
  // one the latest, goes in last.
  const latest = "(SELECT coalesce(max(version), 0) FROM collection_parts WHERE part = 0)";
  const insert = env.DB.prepare(`INSERT INTO collection_parts (version, part, text) SELECT ?, ?, ? WHERE ${latest} = ?`);

  const taken = await env.DB.batch([
    ...texts.map((text, part) => insert.bind(version, part, text, write.base)).toReversed(),
    env.DB.prepare(`DELETE FROM collection_parts WHERE version < ${latest}`),
  ]);

  return taken[0]?.meta.changes === 1 ? json({ version }) : getCollections(env, 409);
}

function shelfWrite(body: Uint8Array): z.infer<typeof ShelfWrite> {
  let sent: z.ZodSafeParseResult<z.infer<typeof ShelfWrite>>;

  try {
    sent = ShelfWrite.safeParse(JSON.parse(new TextDecoder().decode(body)));
  } catch {
    throw new Refused(400, "That request wasn’t valid JSON.");
  }

  if (!sent.success) throw new Refused(400, "Collections need the shelf and the version it was made on.");

  return sent.data;
}
