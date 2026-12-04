// Dependency-free RSS 2.0, Atom 1.0, and RSS 1.0/RDF XML parser plus HTML feed autodiscovery.
// Keeps feed polling well under Cloudflare's 10 ms CPU limit.

import { attr, decodeEntities, fastTrim, normalizeDate, resolveOptionalUrl, stripTags, unwrapValue } from "./feed-text";

export { stripTags } from "./feed-text";

export interface ParsedFeedItem {
  guid: string;
  link: string | null;
  title: string;
  author: string | null;
  published: string | null;
  contentHtml: string | null;
  summaryHtml: string | null;
}

export interface ParsedFeed {
  title: string;
  siteUrl: string | null;
  items: ParsedFeedItem[];
}

interface LinkPick {
  link: string | null;
  fallback: string | null;
}

const LINK_TAG_RE = /<link\b[^>]*>/giu;
const isWs = (c: number) => c === 32 || c === 9 || c === 10 || c === 13;

function eqLower(xml: string, at: number, len: number, lit: string): boolean {
  if (len !== lit.length) return false;

  for (let i = 0; i < len; i++) {
    let c = xml.charCodeAt(at + i);

    if (c >= 65 && c <= 90) c += 32;

    if (c !== lit.charCodeAt(i)) return false;
  }

  return true;
}

function sameRange(xml: string, a: number, b: number, len: number): boolean {
  for (let i = 0; i < len; i++) {
    if (xml.charCodeAt(a + i) !== xml.charCodeAt(b + i)) return false;
  }

  return true;
}

function recordAtomLink(tag: string, base: string, state: LinkPick): void {
  const href = attr(tag, "href");

  if (!href) return;
  const rel = (attr(tag, "rel") ?? "alternate").toLowerCase();

  if (rel === "alternate" && !state.link) state.link = resolveOptionalUrl(href, base);
  else if (!state.fallback && rel !== "self" && rel !== "hub") state.fallback = resolveOptionalUrl(href, base);
}

// Slot indices: 1=link 2=guid 3=id 4=title 5=dc:creator 6=author 7=pubdate 8=dc:date
// 9=published 10=updated 11=content:encoded 12=content 13=description 14=summary
function classifyTag(xml: string, at: number, len: number): number {
  let c = xml.charCodeAt(at);

  if (c >= 65 && c <= 90) c += 32;

  switch (c) {
    case 116: return eqLower(xml, at, len, "title") ? 4 : 0;
    case 108: return eqLower(xml, at, len, "link") ? 1 : 0;
    case 103: return eqLower(xml, at, len, "guid") ? 2 : 0;
    case 105: return eqLower(xml, at, len, "id") ? 3 : 0;
    case 100:
      if (len === 10) return eqLower(xml, at, len, "dc:creator") ? 5 : 0;

      if (len === 11) return eqLower(xml, at, len, "description") ? 13 : 0;

      return eqLower(xml, at, len, "dc:date") ? 8 : 0;
    case 99:
      return len === 15 ? (eqLower(xml, at, len, "content:encoded") ? 11 : 0) : eqLower(xml, at, len, "content") ? 12 : 0;
    case 112:
      return len === 7 ? (eqLower(xml, at, len, "pubdate") ? 7 : 0) : eqLower(xml, at, len, "published") ? 9 : 0;
    case 97: return eqLower(xml, at, len, "author") ? 6 : 0;
    case 117: return eqLower(xml, at, len, "updated") ? 10 : 0;
    case 115: return eqLower(xml, at, len, "summary") ? 14 : 0;
    default: return 0;
  }
}

function parseEntry(xml: string, start: number, limit: number, base: string, isAtom: boolean, endTag: string, items: ParsedFeedItem[]): number {
  const links: LinkPick = { link: null, fallback: null };
  const s: (string | null)[] = [null, null, null, null, null, null, null, null, null, null, null, null, null, null, null];
  let pos = xml.indexOf("<", start);
  let nextPos = limit;

  while (pos !== -1 && pos < limit) {
    const first = xml.charCodeAt(pos + 1);

    if (first === 47 && eqLower(xml, pos + 2, endTag.length, endTag) && xml.charCodeAt(pos + 2 + endTag.length) === 62) {
      nextPos = pos + 3 + endTag.length;
      break;
    }

    if (first === 33 || first === 47 || first === 63) {
      const marker = first === 33 && xml.startsWith("<!--", pos) ? "-->" : first === 33 && xml.startsWith("<![CDATA[", pos) ? "]]>" : ">";
      const stop = xml.indexOf(marker, pos + 2);
      pos = stop === -1 ? -1 : xml.indexOf("<", stop + marker.length);
      continue;
    }

    const tagStart = pos;
    let nameEnd = pos + 1;

    while (nameEnd < limit && xml.charCodeAt(nameEnd) !== 62 && xml.charCodeAt(nameEnd) !== 47 && !isWs(xml.charCodeAt(nameEnd))) nameEnd++;
    const nameLen = nameEnd - (pos + 1);
    const gt = xml.charCodeAt(nameEnd) === 62 ? nameEnd : xml.indexOf(">", nameEnd);

    if (gt === -1 || gt >= limit) break;
    const code = classifyTag(xml, pos + 1, nameLen);

    if (xml.charCodeAt(gt - 1) === 47) {
      if (code === 1 && isAtom) recordAtomLink(xml.slice(tagStart, gt + 1), base, links);
      pos = xml.indexOf("<", gt + 1);
      continue;
    }

    let val: string | null = null;
    const nextLt = xml.indexOf("<", gt + 1);

    if (nextLt !== -1 && nextLt < limit && xml.charCodeAt(nextLt + 1) === 47 && xml.charCodeAt(nextLt + 2 + nameLen) === 62 && sameRange(xml, pos + 1, nextLt + 2, nameLen)) {
      if (code !== 0) {
        const raw = fastTrim(xml.slice(gt + 1, nextLt));
        val = (raw.includes("&") ? decodeEntities(raw).trim() : raw) || null;
      }

      pos = xml.indexOf("<", nextLt + 3 + nameLen);
    } else if (nextLt !== -1 && nextLt < limit && xml.charCodeAt(nextLt + 1) === 33 && xml.startsWith("<![CDATA[", nextLt)) {
      const cdataEnd = xml.indexOf("]]>", nextLt + 9);
      const closeTag = cdataEnd !== -1 && cdataEnd < limit ? xml.indexOf("</", cdataEnd + 3) : -1;
      const closeGt = closeTag !== -1 && closeTag < limit ? xml.indexOf(">", closeTag + 2) : -1;

      if (closeGt !== -1 && closeGt < limit) {
        if (code !== 0) val = fastTrim(xml.slice(nextLt + 9, cdataEnd)) || null;
        pos = xml.indexOf("<", closeGt + 1);
      } else {
        pos = xml.indexOf("<", gt + 1);
      }
    } else {
      const close = `</${xml.slice(pos + 1, nameEnd)}>`;
      const closeAt = xml.indexOf(close, gt + 1);

      if (closeAt !== -1 && closeAt < limit) {
        if (code !== 0) val = unwrapValue(xml.slice(gt + 1, closeAt)) || null;
        pos = xml.indexOf("<", closeAt + close.length);
      } else {
        pos = xml.indexOf("<", gt + 1);
      }
    }

    if (code === 1) {
      if (isAtom) recordAtomLink(xml.slice(tagStart, gt + 1), base, links);
      else if (!links.link && val) links.link = resolveOptionalUrl(val, base);
    } else if (code > 1 && !s[code] && val) {
      s[code] = val;
    }
  }

  const chosenLink = links.link ?? links.fallback;
  const itemTitle = stripTags(s[4] ?? "") || chosenLink || "Untitled";
  const authorRaw = s[6];
  let author: string | null = null;

  if (isAtom && authorRaw) {
    const m = authorRaw.match(/<name(?:\s[^>]*)?>([\s\S]*?)<\/name>/iu);
    author = stripTags(m?.[1] ? unwrapValue(m[1]) : authorRaw) || null;
  } else {
    author = s[5] ?? authorRaw ? stripTags(s[5] ?? authorRaw ?? "") || null : null;
  }

  const published = normalizeDate(isAtom ? (s[9] ?? s[10] ?? null) : (s[7] ?? s[8] ?? s[9] ?? s[10] ?? null));
  const id = isAtom ? s[3] : s[2];

  items.push({
    guid: id ?? chosenLink ?? `${itemTitle}|${published ?? ""}`,
    link: chosenLink,
    title: itemTitle,
    author,
    published,
    contentHtml: isAtom ? (s[12] ?? null) : (s[11] ?? s[12] ?? null),
    summaryHtml: isAtom ? (s[14] ?? null) : (s[13] ?? s[14] ?? null),
  });

  return nextPos;
}

/** Parses an RSS 2.0, Atom 1.0, or RSS 1.0/RDF XML document, or returns null if it isn't a feed. */
export function parseFeed(xml: string, feedUrl: string): ParsedFeed | null {
  const lead = xml.slice(0, 2048);
  let isAtom = /<feed(?:\s[^>]*)?>/iu.test(lead);
  let isRss = !isAtom && /<(?:rss|rdf:RDF|channel)(?:\s[^>]*)?>/iu.test(lead);

  if (!isAtom && !isRss) {
    isAtom = /<feed(?:\s[^>]*)?>/iu.test(xml);
    isRss = !isAtom && /<(?:rss|rdf:RDF|channel)(?:\s[^>]*)?>/iu.test(xml);
  }

  if (!isAtom && !isRss) return null;
  const tagName = isAtom ? "entry" : "item";
  const open = `<${tagName}`;
  let cursor = xml.indexOf(open);
  const header = cursor === -1 ? xml : xml.slice(0, cursor);
  const headerTitle = header.match(/<title(?:\s[^>]*)?>([\s\S]*?)<\/title>/iu)?.[1];
  const title = stripTags(headerTitle ? unwrapValue(headerTitle) : "") || new URL(feedUrl).hostname;
  const headerLinks: LinkPick = { link: null, fallback: null };

  if (isAtom) {
    for (const tag of header.match(LINK_TAG_RE) ?? []) recordAtomLink(tag, feedUrl, headerLinks);
  } else {
    const m = header.match(/<link(?:\s[^>]*)?>([\s\S]*?)<\/link>/iu)?.[1];
    headerLinks.link = resolveOptionalUrl(m ? unwrapValue(m) : null, feedUrl);
  }

  const siteUrl = headerLinks.link ?? headerLinks.fallback;
  const base = siteUrl ?? feedUrl;
  const items: ParsedFeedItem[] = [];

  if (cursor === -1) {
    for (const match of xml.matchAll(new RegExp(`<${tagName}(?:\\s[^>]*)?>([\\s\\S]*?)</${tagName}>`, "giu"))) {
      const body = match[1] ?? "";
      parseEntry(body, 0, body.length, base, isAtom, tagName, items);
    }
  } else {
    while (cursor !== -1) {
      const after = cursor + open.length;
      const ch = xml.charCodeAt(after);

      if (ch !== 62 && !isWs(ch)) {
        cursor = xml.indexOf(open, after);
        continue;
      }

      const gt = ch === 62 ? after : xml.indexOf(">", after);

      if (gt === -1) break;
      const nextPos = parseEntry(xml, gt + 1, xml.length, base, isAtom, tagName, items);
      cursor = xml.indexOf(open, nextPos);
    }
  }

  return { title, siteUrl, items };
}

/** Finds `<link rel="alternate" type="application/rss+xml|application/atom+xml" href="...">` in HTML. */
export function discoverFeedUrl(html: string, pageUrl: string): string | null {
  const headEnd = html.indexOf("</head>");

  for (const match of (headEnd === -1 ? html : html.slice(0, headEnd)).matchAll(LINK_TAG_RE)) {
    const tag = match[0];

    if (!(attr(tag, "rel") ?? "").toLowerCase().split(/\s+/u).includes("alternate")) continue;
    const type = (attr(tag, "type") ?? "").toLowerCase();

    if (type !== "application/rss+xml" && type !== "application/atom+xml") continue;
    const href = resolveOptionalUrl(attr(tag, "href"), pageUrl);

    if (href) return href;
  }

  return null;
}
