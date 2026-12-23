// Newsletters by Cloudflare Email Routing (TOB-554): mail addressed to `NEWSLETTER_ADDRESS`
// (default `read@tobygodat.com`) reaches the Worker's `email()` handler, is unpacked with
// postal-mime, and lands in `incoming` (`destination = 'inbox'`) for a syncing device to parse
// with `inkling-books`, once the owner has approved its sender (`senders.ts`).
//
// Mail there is no room for yet is an error and not a rejection: Cloudflare answers it with a
// temporary failure, so the sender tries again instead of giving up on the address.

import PostalMime from "postal-mime";
import type { Env } from "./env";
import { plainTextToHtml, prepareArticleHtml } from "./fetch";
import { MAX_ARTICLE_BYTES, sha256Hex } from "./http";
import { isVerified } from "./mail-proof";
import { decisionOn, hold, type Letter } from "./senders";

export const DEFAULT_NEWSLETTER_ADDRESS = "read@tobygodat.com";
const MAX_EMAIL_BYTES = 10 * 1024 * 1024;
const MAX_ADDRESS = 320;

/** Newsletters taken in a day before mail that can't be verified is put off: anyone can send that as an approved address. */
const MAX_UNVERIFIED_A_DAY = 50;
const DAY_MS = 24 * 60 * 60 * 1000;

/** A sender's words for a list row: on one line, without marks that hide or reorder what follows. */
const oneLine = (text: string, most: number) => text.replaceAll(/[\p{C}\p{Z}]+/gu, " ").trim().slice(0, most);

function splitAddress(address: string): [local: string, domain: string] | null {
  const trimmed = address.trim().toLowerCase();
  const at = trimmed.lastIndexOf("@");

  if (at <= 0 || at === trimmed.length - 1) return null;

  return [trimmed.slice(0, at), trimmed.slice(at + 1)];
}

/** Matches the configured address or a `+tag` variant at the same domain (e.g. `read+tech@tobygodat.com`). */
export function matchesNewsletterAddress(recipient: string, configured: string): boolean {
  const got = splitAddress(recipient);
  const want = splitAddress(configured);

  if (!got || !want) return false;

  if (got[1] !== want[1]) return false;
  const baseLocal = got[0].split("+")[0];

  return got[0] === want[0] || baseLocal === want[0];
}

function cleanName(name: string | undefined, address: string): string {
  const trimmed = oneLine((name ?? "").trim().replaceAll(/^["']|["']$/gu, ""), 200);

  if (trimmed) return trimmed;
  const parts = splitAddress(address);

  return parts ? parts[1] : address;
}

function normalizeDate(raw: string | undefined): string {
  if (raw) {
    const parsed = Date.parse(raw);

    if (!Number.isNaN(parsed)) return new Date(parsed).toISOString().replace(/\.\d{3}Z$/u, "Z");
  }

  return new Date().toISOString().replace(/\.\d{3}Z$/u, "Z");
}

export async function receiveNewsletter(message: ForwardableEmailMessage, env: Env): Promise<void> {
  const configured = (env.NEWSLETTER_ADDRESS ?? DEFAULT_NEWSLETTER_ADDRESS).trim().toLowerCase();

  if (!matchesNewsletterAddress(message.to, configured)) {
    message.setReject("Unknown recipient.");

    return;
  }

  if (message.rawSize > MAX_EMAIL_BYTES) {
    message.setReject("That newsletter is larger than 10 MB.");

    return;
  }

  const raw = await new Response(message.raw).arrayBuffer();
  const parsed = await new PostalMime().parse(raw);
  const subject = oneLine(parsed.subject ?? "", 500) || "Untitled newsletter";
  const senderAddress = (parsed.from?.address || message.from).trim().toLowerCase();
  const senderName = cleanName(parsed.from?.name, senderAddress);
  const published = normalizeDate(parsed.date);
  const htmlBody = (parsed.html ?? "").trim();
  const textBody = (parsed.text ?? "").trim();

  if (!htmlBody && !textBody) {
    return;
  }

  if (!splitAddress(senderAddress) || senderAddress.length > MAX_ADDRESS || /[\p{C}\p{Z}]/u.test(senderAddress)) {
    message.setReject("That newsletter doesn’t say who it is from.");

    return;
  }

  const sender = { address: senderAddress, verified: isVerified(parsed.headers, senderAddress) };
  const decision = await decisionOn(env, sender);

  if (decision === "blocked") {
    message.setReject("This address doesn’t take mail from that sender.");

    return;
  }

  const messageId = (parsed.messageId ?? message.headers.get("message-id") ?? "").trim();
  const fingerprint = messageId || `${senderAddress}\n${subject}\n${published}\n${(htmlBody || textBody).slice(0, 1024)}`;
  // By sender, since anyone can put another letter's Message-ID on theirs.
  const dedupKey = `newsletter:${await sha256Hex(`${senderAddress}\n${fingerprint}`)}`;
  const existing = await env.DB.prepare("SELECT state FROM incoming WHERE dedup_key = ?").bind(dedupKey).first<{ state: string }>();

  if (existing && existing.state !== "failed") {
    return;
  }

  // Mail that only claims the address gets an id of its own, so it never stands in for the real letter.
  const id = await sha256Hex(decision ? dedupKey : `held:${sender.verified}:${sender.address}:${dedupKey}`);
  const domain = splitAddress(configured)?.[1] ?? "tobygodat.com";
  const meta = { title: subject, author: senderName, site: senderName, published };
  const html = htmlBody ? prepareArticleHtml(htmlBody, meta, { overrideHead: true }) : plainTextToHtml(textBody, meta);
  const file = new TextEncoder().encode(html);
  const url = `https://${domain}/newsletters/${id}`;
  const letter = { id, name: senderName, subject, published, url, dedupKey, html, bytes: file.byteLength };

  if (decision === null ? await hold(env, sender, letter) : await deliver(env, letter, file, sender.verified)) return;
  throw new Error("No room for that newsletter now.");
}

/** Puts an approved sender's letter in the Inbox. False when mail that can't be verified has used up its day. */
async function deliver(env: Env, letter: Letter, file: Uint8Array, verified: boolean): Promise<boolean> {
  const tooLarge = letter.bytes > MAX_ARTICLE_BYTES;

  // The row comes first and is one statement, so letters that arrive together can't pass the limit
  // together. It is `failed` until the file is there, so a letter that never got that far is taken again.
  const [, placed] = await env.DB.batch([
    env.DB.prepare("DELETE FROM incoming WHERE dedup_key = ? AND state = 'failed'").bind(letter.dedupKey),
    env.DB.prepare(
      `INSERT INTO incoming (id, source, destination, url, title, author, site, published, dedup_key, state, bytes, error, received_at)
       SELECT ?1, 'newsletter', 'inbox', ?2, ?3, ?4, ?4, ?5, ?6, ?7, ?8, ?9, ?10
       WHERE ?11 OR (SELECT count(*) FROM incoming WHERE source = 'newsletter' AND received_at > ?10 - ${DAY_MS}) < ${MAX_UNVERIFIED_A_DAY}
       ON CONFLICT DO NOTHING`,
    ).bind(
      letter.id,
      letter.url,
      letter.subject,
      letter.name,
      letter.published,
      letter.dedupKey,
      tooLarge ? "too_large" : "failed",
      letter.bytes,
      tooLarge ? "That newsletter is larger than 5 MB, which is as much as the server keeps." : "Not stored yet.",
      Date.now(),
      verified ? 1 : 0,
    ),
  ]);

  // Nothing placed: a copy sent at the same moment was, or there is no room today.
  if (!placed?.meta.changes) return (await env.DB.prepare("SELECT 1 FROM incoming WHERE dedup_key = ?").bind(letter.dedupKey).first()) !== null;

  if (tooLarge) return true;
  await env.FILES.put(`incoming/${letter.id}`, file);
  // Unless a device has taken another copy meanwhile.
  await env.DB.prepare("UPDATE incoming SET state = 'waiting', error = NULL WHERE id = ? AND state = 'failed'").bind(letter.id).run();

  return true;
}
