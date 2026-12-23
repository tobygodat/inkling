// Who may send newsletters. Mail from someone new waits in `newsletter_held` until the owner
// approves or blocks them, once, through `/v1/newsletters`.

import { z } from "zod";
import type { Env } from "./env";
import { json, readJson } from "./http";

/**
 * What can wait at once, once for verified mail and once for the rest, so forgeries can't take the
 * room a real new sender needs. A letter leaves by a decision or after 30 days, so this also bounds
 * what strangers write.
 */
const MAX_HELD = 50;
const MAX_HELD_BYTES = 12.5 * 1024 * 1024;
const MAX_HELD_EACH = 10;
const HELD_MS = 30 * 24 * 60 * 60 * 1000;

/** The largest letter kept while it waits: a D1 row holds 2 MB. The sender of a larger one is asked to send it again later. */
const MAX_HELD_LETTER_BYTES = 1024 * 1024;

export interface Sender {
  address: string;
  verified: boolean;
}

export interface Letter {
  id: string;
  name: string;
  subject: string;
  published: string;
  url: string;
  dedupKey: string;
  html: string;
  bytes: number;
}

type Decision = "approved" | "blocked";

/** The owner's decision about a sender, or null for someone new. */
export async function decisionOn(env: Env, { address, verified }: Sender): Promise<Decision | null> {
  const { results } = await env.DB.prepare("SELECT verified, state FROM newsletter_senders WHERE address = ?")
    .bind(address)
    .all<{ verified: number; state: Decision }>();

  const decided = (as: boolean) => results.find((row) => (row.verified === 1) === as)?.state;
  const own = decided(verified);

  if (own) return own;

  // Approved unverified, a sender is approved once verified. Blocked verified, its address is blocked for anyone.
  if (verified) return decided(false) === "approved" ? "approved" : null;

  return decided(true) === "blocked" ? "blocked" : null;
}

const KEPT_BYTES = "COALESCE(SUM(CASE WHEN html IS NULL THEN 0 ELSE bytes END), 0)";

/** Keeps a new sender's letter. False when it has to be sent again: there is no room, it is too large, or its sender was just decided on. */
export async function hold(env: Env, { address, verified }: Sender, letter: Letter): Promise<boolean> {
  const html = letter.bytes > MAX_HELD_LETTER_BYTES ? null : letter.html;
  const as = verified ? 1 : 0;

  // A sender whose letter is too large is still listed. One statement, so letters that arrive together can't pass the limits together.
  const { meta } = await env.DB.prepare(
    `INSERT INTO newsletter_held (id, address, verified, name, subject, published, url, dedup_key, html, bytes, received_at)
     SELECT ?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11
     WHERE (SELECT count(*) < ?12 AND ${KEPT_BYTES} + ?14 <= ?15 FROM newsletter_held WHERE released = 0 AND verified = ?3)
       AND (SELECT count(*) FROM newsletter_held WHERE released = 0 AND address = ?2 AND verified = ?3) < ?13
       AND NOT EXISTS (SELECT 1 FROM newsletter_senders WHERE address = ?2 AND (verified = ?3 OR ?3 = (state = 'approved')))
     ON CONFLICT DO NOTHING`,
  )
    .bind(
      letter.id,
      address,
      as,
      letter.name,
      letter.subject,
      letter.published,
      letter.url,
      letter.dedupKey,
      html,
      letter.bytes,
      Date.now(),
      MAX_HELD,
      MAX_HELD_EACH,
      html === null ? 0 : letter.bytes,
      MAX_HELD_BYTES,
    )
    .run();

  if (html === null) return false;

  if (meta.changes > 0) return true;

  // Sent again: it is already waiting.
  return (await env.DB.prepare("SELECT 1 FROM newsletter_held WHERE id = ?").bind(letter.id).first()) !== null;
}

const Row = z.object({
  address: z.string(),
  verified: z.number().transform((verified) => verified === 1),
  name: z.string(),
  state: z.string(),
  letters: z.number(),
  subject: z.string().nullable(),
  at: z.number(),
});

/** Everyone waiting, latest first, then everyone decided on by name. `letters` is how many are kept: none, if they were too large. */
export async function listSenders(env: Env): Promise<Response> {
  const [waiting, decided, full] = await env.DB.batch([
    // SQLite takes the other columns from the row that has the max.
    env.DB.prepare(
      `SELECT address, verified, name, 'waiting' AS state, count(html) AS letters, subject, max(received_at) AS at
       FROM newsletter_held WHERE released = 0 GROUP BY address, verified ORDER BY at DESC`,
    ),
    env.DB.prepare(
      `SELECT address, verified, name, state, 0 AS letters, NULL AS subject, decided_at AS at
       FROM newsletter_senders ORDER BY name COLLATE NOCASE, address`,
    ),
    env.DB.prepare(
      `SELECT verified FROM newsletter_held WHERE released = 0 GROUP BY verified HAVING count(*) >= ? OR ${KEPT_BYTES} >= ?`,
    ).bind(MAX_HELD, MAX_HELD_BYTES - MAX_HELD_LETTER_BYTES),
  ]);

  const senders = z.array(Row).parse([...(waiting?.results ?? []), ...(decided?.results ?? [])]);

  return json({ senders, full: (full?.results.length ?? 0) > 0 });
}

const Decided = z.object({ address: z.string().trim().toLowerCase().min(3).max(320), verified: z.boolean(), state: z.enum(["approved", "blocked"]) });

/** Approves a sender and sends its waiting letters to the Inbox, or blocks it and deletes them. */
export async function decideSender(request: Request, env: Env): Promise<Response> {
  const { address, verified, state } = await readJson(request, Decided, "Say which sender, and whether it is approved or blocked.");
  const as = verified ? 1 : 0;

  // As in `decisionOn`, approving without proof covers mail with it, and blocking with proof covers mail without.
  const mine = `address = ?1 AND verified ${state === "approved" ? ">=" : "<="} ?2 AND released = 0`;

  const decide = env.DB.prepare(
    `INSERT INTO newsletter_senders (address, verified, state, name, decided_at)
     VALUES (?1, ?2, ?3, COALESCE((SELECT name FROM newsletter_held WHERE ${mine} ORDER BY received_at DESC LIMIT 1), ?1), ?4)
     ON CONFLICT(address, verified) DO UPDATE SET state = excluded.state, decided_at = excluded.decided_at`,
  ).bind(address, as, state, Date.now());

  const onMine = (sql: string) => env.DB.prepare(sql).bind(address, as);

  if (state === "blocked") {
    await env.DB.batch([decide, onMine(`DELETE FROM newsletter_held WHERE ${mine}`)]);

    return listSenders(env);
  }

  // One transaction, so a letter is always either waiting here or on its way to a device.
  await env.DB.batch([
    decide,
    onMine(`DELETE FROM incoming WHERE state = 'failed' AND dedup_key IN (SELECT dedup_key FROM newsletter_held WHERE ${mine})`),
    onMine(
      `INSERT INTO incoming (id, source, destination, url, title, author, site, published, dedup_key, state, bytes, received_at)
       SELECT id, 'newsletter', 'inbox', url, subject, name, name, published, dedup_key, 'waiting', bytes, received_at
       FROM newsletter_held WHERE ${mine} AND html IS NOT NULL ORDER BY verified DESC
       ON CONFLICT DO NOTHING`,
    ),
    onMine(`DELETE FROM newsletter_held WHERE ${mine} AND (html IS NULL OR id NOT IN (SELECT id FROM incoming))`),
    onMine(`UPDATE newsletter_held SET released = 1 WHERE ${mine}`),
  ]);

  return listSenders(env);
}

/** An incoming page's HTML: in FILES, or still beside the letters that waited. */
export async function incomingFile(env: Env, id: string): Promise<Response> {
  const stored = await env.FILES.get(`incoming/${id}`, "stream");

  if (stored) return new Response(stored);
  const letter = await env.DB.prepare("SELECT html FROM newsletter_held WHERE id = ? AND released = 1").bind(id).first<{ html: string }>();

  return letter ? new Response(letter.html) : json({ error: "Not found." }, 404);
}

/** Deletes letters nobody decided about in 30 days. */
export async function dropExpiredLetters(env: Env): Promise<void> {
  await env.DB.prepare("DELETE FROM newsletter_held WHERE released = 0 AND received_at < ?").bind(Date.now() - HELD_MS).run();
}
