// Text, HTML entity, URL, and date helpers shared by the Worker's RSS/Atom XML parser.

import { canonicalUrl } from "./fetch";

const NAMED_ENTITIES = new Map([
  ["amp", "&"],
  ["lt", "<"],
  ["gt", ">"],
  ["quot", '"'],
  ["apos", "'"],
  ["nbsp", " "],
]);

const ENTITY_RE = /&(#x[0-9a-f]+|#[0-9]+|[a-z]+);/giu;
const CDATA_RE = /<!\[CDATA\[([\s\S]*?)\]\]>/gu;
const TAG_STRIP_RE = /<[^>]+>/gu;
const MULTI_SPACE_RE = /\s+/gu;
const ATTR_CACHE = new Map<string, RegExp>();

export const fastTrim = (s: string) =>
  s.length > 0 && s.charCodeAt(0) > 32 && s.charCodeAt(s.length - 1) > 32 ? s : s.trim();

export function decodeEntities(raw: string): string {
  if (!raw.includes("&")) return raw;

  return raw.replaceAll(ENTITY_RE, (full, entity: string) => {
    const lower = entity.toLowerCase();

    if (lower.startsWith("#x")) {
      const code = Number.parseInt(lower.slice(2), 16);

      return Number.isFinite(code) && code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : full;
    }

    if (lower.startsWith("#")) {
      const code = Math.trunc(Number(lower.slice(1)));

      return Number.isFinite(code) && code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : full;
    }

    return NAMED_ENTITIES.get(lower) ?? full;
  });
}

export function unwrapValue(raw: string): string {
  const trimmed = fastTrim(raw);

  if (trimmed.includes("<![CDATA[")) return trimmed.replaceAll(CDATA_RE, "$1").trim();

  return trimmed.includes("&") ? decodeEntities(trimmed).trim() : trimmed;
}

export function stripTags(html: string): string {
  if (!html) return "";
  const plain = html.includes("<") ? html.replaceAll(TAG_STRIP_RE, " ") : html;
  const decoded = plain.includes("&") ? decodeEntities(plain) : plain;

  if (!decoded.includes("  ") && !decoded.includes("\n") && !decoded.includes("\t") && !decoded.includes("\r")) {
    return fastTrim(decoded);
  }

  return decoded.replaceAll(MULTI_SPACE_RE, " ").trim();
}

export function attr(tag: string, name: string): string | null {
  let re = ATTR_CACHE.get(name);

  if (!re) {
    re = new RegExp(`\\b${name}\\s*=\\s*(?:"([^"]*)"|'([^']*)'|([^\\s"'=<>\\x60]+))`, "iu");
    ATTR_CACHE.set(name, re);
  }

  const match = tag.match(re);
  const value = match?.[1] ?? match?.[2] ?? match?.[3];

  return value ? decodeEntities(value).trim() : null;
}

function isSimpleHttpUrl(s: string): boolean {
  const start = s.startsWith("https://") ? 8 : s.startsWith("http://") ? 7 : 0;
  const slash = start > 0 ? s.indexOf("/", start) : -1;

  // Require an explicit path slash so bare origins canonicalize to a trailing `/`.
  if (slash <= start) return false;

  for (let i = start; i < s.length; i++) {
    const c = s.charCodeAt(i);

    if (c <= 32 || c === 35 || c === 92 || c >= 127 || (i < slash && c >= 65 && c <= 90)) return false;

    if (c === 47 && s.charCodeAt(i + 1) === 46) return false;
  }

  return true;
}

export function resolveOptionalUrl(raw: string | null, base: string): string | null {
  if (!raw) return null;
  const trimmed = fastTrim(raw);

  if (isSimpleHttpUrl(trimmed)) return trimmed;

  try {
    const resolved = new URL(trimmed, base);

    return resolved.protocol === "http:" || resolved.protocol === "https:" ? canonicalUrl(resolved.toString()) : null;
  } catch {
    return null;
  }
}

let lastDateRaw = "";
let lastDateIso = "";

export function normalizeDate(raw: string | null): string | null {
  if (!raw) return null;

  if (raw === lastDateRaw) return lastDateIso;
  const parsed = Date.parse(raw);

  if (Number.isNaN(parsed)) return raw;
  lastDateRaw = raw;
  lastDateIso = `${new Date(parsed).toISOString().slice(0, 19)}Z`;

  return lastDateIso;
}
