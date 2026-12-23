// Small pieces every route uses.

import { z } from "zod";

/** A request the Worker turns down, with the sentence the device or agent sees. */
export class Refused extends Error {
  constructor(
    readonly status: number,
    message: string,
  ) {
    super(message);
  }
}

export const json = <Body>(body: Body, status = 200, headers: HeadersInit = {}) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", ...headers } });

const ENTITIES = new Map([
  ["&", "&amp;"],
  ["<", "&lt;"],
  [">", "&gt;"],
  ['"', "&quot;"],
  ["'", "&#39;"],
]);

/** For anything a client or Readwise chose, before it goes into a page. */
export const escapeHtml = (text: string) => text.replaceAll(/[&<>"']/gu, (c) => ENTITIES.get(c) ?? c);

/** A plain page for the sign-in flow: the consent form, and what went wrong. */
export function page(title: string, body: string, status = 200, headers?: Headers): Response {
  const html = `<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>${escapeHtml(title)}</title>
<style>
  :root { color-scheme: light dark; font: 17px/1.5 -apple-system, system-ui, sans-serif; }
  body { max-width: 34rem; margin: 3rem auto; padding: 0 1rem; }
  h1 { font-size: 1.5rem; font-weight: 600; }
  label { display: block; margin: .5rem 0; }
  button { font: inherit; padding: .5rem 1.25rem; margin-right: .5rem; border-radius: .5rem; }
  .note { opacity: .75; font-size: .9rem; }
</style>
<h1>${escapeHtml(title)}</h1>
${body}
</html>`;

  const h = new Headers(headers);
  h.set("content-type", "text/html; charset=utf-8");
  h.set("x-frame-options", "DENY");
  h.set("content-security-policy", "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'");

  return new Response(html, { status, headers: h });
}

export const BOOK_ID = /^[0-9a-f]{64}$/u;

/** A device's document file name: the time it was made in milliseconds, or `draft`. */
export const DOCUMENT_ID = /^[A-Za-z0-9_-]{1,64}$/u;

/** A picture a book's chapters show, as the device names it in `images/<book id>/`. */
export const IMAGE_NAME = /^[0-9]+\.[a-z0-9]{1,5}$/u;
export const COVER_NAME = /^[0-9a-f]{64}\.(jpg|png|gif|webp)$/u;
export const INCOMING_ID = /^[0-9a-f]{64}$/u;
export const FEED_ID = /^[0-9a-f]{32}$/u;

/** KV's largest value. */
export const MAX_FILE_BYTES = 25 * 1024 * 1024;

/** Largest raw HTML page or feed body the Worker fetches and keeps for a device to parse. */
export const MAX_ARTICLE_BYTES = 5 * 1024 * 1024;

const toHex = (bytes: ArrayBuffer | Uint8Array) => [...new Uint8Array(bytes)].map((b) => b.toString(16).padStart(2, "0")).join("");

export async function sha256Hex(text: string): Promise<string> {
  return toHex(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text)));
}

/** Constant-time token comparison by comparing SHA-256 digests so lengths never leak. */
export async function tokenMatches(given: string | null | undefined, expected: string | undefined): Promise<boolean> {
  if (!given || !expected) return false;
  const enc = new TextEncoder();
  const [a, b] = await Promise.all([crypto.subtle.digest("SHA-256", enc.encode(given)), crypto.subtle.digest("SHA-256", enc.encode(expected))]);

  return crypto.subtle.timingSafeEqual(a, b);
}

/** The request's body checked against `schema`, or null when it isn't JSON at all. */
export async function parseBody<T>(request: Request, schema: z.ZodType<T>): Promise<z.ZodSafeParseResult<T> | null> {
  try {
    return schema.safeParse(await request.json());
  } catch {
    return null;
  }
}

/** The request's body as `schema` describes it, or a 400 with `refusal`. */
export async function readJson<T>(request: Request, schema: z.ZodType<T>, refusal: string): Promise<T> {
  const parsed = await parseBody(request, schema);

  if (!parsed) throw new Refused(400, "That request wasn’t valid JSON.");

  if (!parsed.success) throw new Refused(400, refusal);

  return parsed.data;
}

const READ_BYTES = 256 * 1024;

/** A body read whole, or null as soon as it passes `maxBytes`. The sender may not say how long it is. */
export async function readUpTo(body: ReadableStream<Uint8Array> | null, maxBytes: number): Promise<Uint8Array | null> {
  if (!body) return new Uint8Array();

  const reader = body.getReader({ mode: "byob" });
  const chunks: Uint8Array[] = [];
  let bytes = 0;

  // In large pieces: a few megabytes in the usual 4 KB ones costs most of a request's CPU.
  for (let done = false; !done; ) {
    const read = await reader.readAtLeast(READ_BYTES, new Uint8Array(READ_BYTES));
    done = read.done;

    if (!read.value) continue;
    bytes += read.value.byteLength;

    if (bytes > maxBytes) {
      await reader.cancel();

      return null;
    }

    chunks.push(read.value);
  }

  const whole = new Uint8Array(bytes);
  let at = 0;

  for (const chunk of chunks) {
    whole.set(chunk, at);
    at += chunk.byteLength;
  }

  return whole;
}

/** A form anyone can send, refused once it is over `maxBytes` rather than read to its end. */
export async function readForm(request: Request, maxBytes: number): Promise<FormData> {
  const declared = Number(request.headers.get("content-length") ?? 0);
  const body = declared > maxBytes ? null : await readUpTo(request.body, maxBytes);

  if (!body) throw new Refused(413, "That form is larger than the server takes.");

  return new Response(body, { headers: { "content-type": request.headers.get("content-type") ?? "" } }).formData();
}

/** A count or a time in milliseconds. */
export const whole = z.int().nonnegative();
