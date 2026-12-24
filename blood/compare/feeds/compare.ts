import fs from "node:fs";
import path from "node:path";
import crypto from "node:crypto";
import { parseFeed, discoverFeedUrl } from "../../../server/src/feed-xml.ts";
import { prepareArticleHtml, plainTextToHtml, canonicalUrl, requirePublicUrl } from "../../../server/src/fetch.ts";
import { matchesNewsletterAddress } from "../../../server/src/newsletter.ts";
import { MAX_ARTICLE_BYTES, Refused, sha256Hex } from "../../../server/src/http.ts";
import PostalMime from "../../../server/node_modules/postal-mime/src/postal-mime.ts";
import { decodeHTMLEntities } from "../../../server/node_modules/postal-mime/src/text-format.ts";
import { htmlEntities } from "../../../server/node_modules/postal-mime/src/html-entities.ts";

const enc = new TextEncoder();
const dec = new TextDecoder();
const charsetDecoders = new Map<string, TextDecoder | null>();

function getCharsetDecoder(label: string): TextDecoder | null {
  let td = charsetDecoders.get(label);
  if (td === undefined) {
    try {
      td = new TextDecoder(label, { fatal: false });
    } catch {
      td = null;
    }
    charsetDecoders.set(label, td);
  }
  return td;
}

// =============================================================================
// Wasm loader & reusable scratch buffers
// =============================================================================
const wasmPath = path.resolve(import.meta.dir, "../../out/feeds_wasm.wasm");
const wasmBytes = fs.readFileSync(wasmPath);
let wasmInst!: WebAssembly.Instance;
const { instance } = await WebAssembly.instantiate(wasmBytes, {
  env: {
    ink_decode_charset(lp: number, ll: number, bp: number, bl: number, op: number, oc: number): number {
      const mem = new Uint8Array((wasmInst.exports.memory as WebAssembly.Memory).buffer);
      const label = dec.decode(mem.subarray(lp >>> 0, (lp >>> 0) + (ll >>> 0)));
      const td = getCharsetDecoder(label);
      if (!td) return -1;
      const utf8 = enc.encode(td.decode(mem.subarray(bp >>> 0, (bp >>> 0) + (bl >>> 0))));
      if (utf8.length <= (oc >>> 0)) mem.set(utf8, op >>> 0);
      return utf8.length;
    },
  },
});
wasmInst = instance;
const ex = instance.exports as Record<string, any>;
if (ex.__wasm_call_ctors) ex.__wasm_call_ctors();

let inCap = 2 * 1024 * 1024;
let inPtr = ex.blood_alloc(inCap, 16) >>> 0;
let in2Cap = 65536;
let in2Ptr = ex.blood_alloc(in2Cap, 16) >>> 0;
let outCap = 4 * 1024 * 1024;
let outPtr = ex.blood_alloc(outCap, 16) >>> 0;

function ensureIn(len: number): number {
  if (len > inCap) {
    ex.blood_free(inPtr, inCap);
    inCap = Math.max(len, inCap * 2);
    inPtr = ex.blood_alloc(inCap, 16) >>> 0;
  }
  return inPtr;
}
function ensureIn2(len: number): number {
  if (len > in2Cap) {
    ex.blood_free(in2Ptr, in2Cap);
    in2Cap = Math.max(len, in2Cap * 2);
    in2Ptr = ex.blood_alloc(in2Cap, 16) >>> 0;
  }
  return in2Ptr;
}
function ensureOut(len: number): number {
  if (len > outCap) {
    ex.blood_free(outPtr, outCap);
    outCap = Math.max(len, outCap * 2);
    outPtr = ex.blood_alloc(outCap, 16) >>> 0;
  }
  return outPtr;
}

function callWasm2(fn: any, b1: Uint8Array, b2: Uint8Array): string {
  const p1 = ensureIn(b1.length);
  const p2 = ensureIn2(b2.length);
  new Uint8Array(ex.memory.buffer, p1, b1.length).set(b1);
  new Uint8Array(ex.memory.buffer, p2, b2.length).set(b2);
  let needed = fn(p1, b1.length, p2, b2.length, outPtr, outCap) >>> 0;
  if (needed > outCap) {
    ensureOut(needed);
    needed = fn(p1, b1.length, p2, b2.length, outPtr, outCap) >>> 0;
  }
  return dec.decode(new Uint8Array(ex.memory.buffer, outPtr, needed));
}

function callWasm1(fn: any, b1: Uint8Array): string {
  const p1 = ensureIn(b1.length);
  new Uint8Array(ex.memory.buffer, p1, b1.length).set(b1);
  let needed = fn(p1, b1.length, outPtr, outCap) >>> 0;
  if (needed > outCap) {
    ensureOut(needed);
    needed = fn(p1, b1.length, outPtr, outCap) >>> 0;
  }
  return dec.decode(new Uint8Array(ex.memory.buffer, outPtr, needed));
}

function wasmParseFeed(xml: string, url: string): any {
  const txt = callWasm2(ex.feeds_parse_feed, enc.encode(xml), enc.encode(url));
  return JSON.parse(txt);
}

function wasmDiscoverUrl(html: string, url: string): string | null {
  const txt = callWasm2(ex.feeds_discover_url, enc.encode(html), enc.encode(url));
  return JSON.parse(txt);
}

function wasmParseEmail(raw: Uint8Array): any {
  const txt = callWasm1(ex.feeds_parse_email, raw);
  return JSON.parse(txt);
}

function wasmProcessNewsletter(meta: any, raw: Uint8Array): any {
  const txt = callWasm2(ex.feeds_process_newsletter, enc.encode(JSON.stringify(meta)), raw);
  return JSON.parse(txt);
}

function wasmDecodeHtmlEntities(raw: string): string {
  return callWasm1(ex.feeds_decode_html_entities, enc.encode(raw));
}

function wasmParseFeedBytes(raw: Uint8Array, url: string): any {
  const txt = callWasm2(ex.feeds_parse_feed_bytes, raw, enc.encode(url));
  return JSON.parse(txt);
}

function wasmValidateSave(req: any): any {
  const txt = callWasm1(ex.feeds_validate_save, enc.encode(JSON.stringify(req)));
  return JSON.parse(txt);
}

// =============================================================================
// Normalization helpers for strict equality comparison
// =============================================================================
function normFeedTs(f: ReturnType<typeof parseFeed>) {
  if (!f) return null;
  return {
    title: f.title,
    site_url: f.siteUrl,
    items: f.items.map((it) => ({
      guid: it.guid,
      link: it.link,
      title: it.title,
      author: it.author,
      published: it.published,
      content_html: it.contentHtml,
      summary_html: it.summaryHtml,
    })),
  };
}

function normAddrTs(a: any) {
  if (!a) return null;
  if (a.group) {
    return {
      name: a.name ?? "",
      address: "",
      group: a.group.map((m: any) => ({ name: m.name ?? "", address: m.address ?? "" })),
    };
  }
  return { name: a.name ?? "", address: a.address ?? "", group: null };
}

function sha256Buf(buf: ArrayBuffer | Uint8Array | string): { len: number; sha: string } {
  const u8 = typeof buf === "string" ? enc.encode(buf) : buf instanceof Uint8Array ? buf : new Uint8Array(buf);
  const sha = crypto.createHash("sha256").update(u8).digest("hex");
  return { len: u8.byteLength, sha };
}

async function normEmailTs(raw: Uint8Array) {
  try {
    const email = await new PostalMime().parse(raw);
    return {
      ok: true,
      error_code: null,
      from: normAddrTs(email.from),
      sender: normAddrTs(email.sender),
      to: (email.to ?? []).map(normAddrTs),
      cc: (email.cc ?? []).map(normAddrTs),
      bcc: (email.bcc ?? []).map(normAddrTs),
      reply_to: (email.replyTo ?? []).map(normAddrTs),
      delivered_to: email.deliveredTo ?? null,
      return_path: email.returnPath ?? null,
      subject: email.subject ?? null,
      message_id: email.messageId ?? null,
      in_reply_to: email.inReplyTo ?? null,
      references: email.references ?? null,
      date: email.date ?? null,
      html: email.html ?? null,
      text: email.text ?? null,
      attachments: (email.attachments ?? []).map((a: any) => {
        const { len, sha } = sha256Buf(a.content ?? new Uint8Array(0));
        return {
          filename: a.filename ?? null,
          mime_type: a.mimeType,
          disposition: a.disposition ?? null,
          content_id: a.contentId ?? null,
          description: a.description ?? null,
          related: Boolean(a.related),
          rfc822_depth_exceeded: Boolean(a.rfc822DepthExceeded),
          method: a.method ?? null,
          content_len: len,
          content_sha256: sha,
        };
      }),
    };
  } catch (e: any) {
    return {
      ok: false,
      error_code: e?.code ?? "ERR",
      from: null,
      sender: null,
      to: [],
      cc: [],
      bcc: [],
      reply_to: [],
      delivered_to: null,
      return_path: null,
      subject: null,
      message_id: null,
      in_reply_to: null,
      references: null,
      date: null,
      html: null,
      text: null,
      attachments: [],
    };
  }
}

function diffObjects(a: any, b: any, prefix = ""): string | null {
  if (a === b) return null;
  if (a === null || b === null || typeof a !== typeof b) {
    return `${prefix || "$"}: TS=${JSON.stringify(a)?.slice(0, 120)} vs Blood=${JSON.stringify(b)?.slice(0, 120)}`;
  }
  if (Array.isArray(a)) {
    if (!Array.isArray(b)) return `${prefix}: array vs non-array`;
    if (a.length !== b.length) return `${prefix}.length: TS=${a.length} vs Blood=${b.length}`;
    for (let i = 0; i < a.length; i++) {
      const d = diffObjects(a[i], b[i], `${prefix}[${i}]`);
      if (d) return d;
    }
    return null;
  }
  if (typeof a === "object") {
    const keys = new Set([...Object.keys(a), ...Object.keys(b)]);
    for (const k of keys) {
      const d = diffObjects(a[k], b[k], prefix ? `${prefix}.${k}` : k);
      if (d) return d;
    }
    return null;
  }
  return `${prefix}: TS=${JSON.stringify(a)?.slice(0, 120)} vs Blood=${JSON.stringify(b)?.slice(0, 120)}`;
}

// Deterministic PRNG (xorshift32)
let seed = 0x12345678;
function rng(): number {
  seed ^= seed << 13;
  seed ^= seed >>> 17;
  seed ^= seed << 5;
  return (seed >>> 0) / 0x100000000;
}
function pick<T>(arr: readonly T[]): T {
  return arr[Math.floor(rng() * arr.length)]!;
}
function randInt(max: number): number {
  return Math.floor(rng() * max);
}

// =============================================================================
// 1. Existing Inkling Fixtures (feeds, newsletters, save)
// =============================================================================
console.log("=== 1. Inkling Fixtures ===");
let fixtureMismatches = 0;

const LONG_BODY = "The tide rose steadily across the salt marsh while curlews called along the channel. ".repeat(8);
const FEED_FIXTURES: [string, string, string][] = [
  [
    "RSS_FEED",
    "https://shore.example/rss.xml",
    `<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>The Shore &amp; Flats</title>
    <link>https://shore.example/</link>
    <item>
      <guid>shore-1</guid>
      <title><![CDATA[Morning on the Marsh]]></title>
      <link>https://shore.example/marsh</link>
      <dc:creator>Ana Lima</dc:creator>
      <pubDate>Thu, 20 Nov 2026 08:00:00 GMT</pubDate>
      <content:encoded><![CDATA[<p>${LONG_BODY}</p>]]></content:encoded>
    </item>
  </channel>
</rss>`,
  ],
  [
    "ATOM_FEED",
    "https://notes.example/atom.xml",
    `<?xml version="1.0" encoding="utf-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <title>Field Notes</title>
  <link href="https://notes.example/" rel="alternate"/>
  <entry>
    <id>tag:notes.example,2026:post-1</id>
    <title>Winter Birds</title>
    <link href="/winter-birds" rel="alternate"/>
    <author><name>Samira Chen</name></author>
    <updated>2026-11-22T10:00:00Z</updated>
    <summary>A short teaser only.</summary>
  </entry>
</feed>`,
  ],
];

for (const [name, url, xml] of FEED_FIXTURES) {
  const ts = normFeedTs(parseFeed(xml, url));
  const bl = wasmParseFeed(xml, url);
  const d = diffObjects(ts, bl);
  if (d) {
    fixtureMismatches++;
    console.log(`MISMATCH fixture ${name}: ${d}`);
  }
}

const SITE_HOME = `<!doctype html><html><head><title>The Shore</title><link rel="alternate" type="application/rss+xml" href="/rss.xml"></head><body>Home</body></html>`;
if (discoverFeedUrl(SITE_HOME, "https://shore.example/") !== wasmDiscoverUrl(SITE_HOME, "https://shore.example/")) {
  fixtureMismatches++;
  console.log("MISMATCH discoverFeedUrl SITE_HOME");
}

// Newsletter fixtures
const MULTIPART_NEWSLETTER = [
  'From: "Stratechery" <email@stratechery.example>',
  "To: read@tobygodat.com",
  "Subject: Aggregation and the Edge",
  "Date: Thu, 26 Nov 2026 12:00:00 +0000",
  "Message-ID: <issue-42@stratechery.example>",
  'Content-Type: multipart/alternative; boundary="b1"',
  "",
  "--b1",
  "Content-Type: text/plain; charset=utf-8",
  "",
  "Plain text edition.",
  "--b1",
  "Content-Type: text/html; charset=utf-8",
  "",
  "<html><body><article><h1>Aggregation and the Edge</h1><p>This week on the web.</p></article></body></html>",
  "--b1--",
  "",
].join("\r\n");

const PLAIN_NEWSLETTER = [
  'From: "Matt Levine" <mlevine@bloomberg.example>',
  "To: read+finance@tobygodat.com",
  "Subject: Money Stuff: Bonds",
  "Date: Fri, 27 Nov 2026 14:00:00 +0000",
  "Message-ID: <issue-99@bloomberg.example>",
  "Content-Type: text/plain; charset=utf-8",
  "",
  "First paragraph of the letter.",
  "",
  "Second paragraph with a <tag> & details.",
  "",
].join("\r\n");

for (const [name, raw, to, mid] of [
  ["MULTIPART_NEWSLETTER", MULTIPART_NEWSLETTER, "read@tobygodat.com", "<issue-42@stratechery.example>"],
  ["PLAIN_NEWSLETTER", PLAIN_NEWSLETTER, "read+finance@tobygodat.com", "<issue-99@bloomberg.example>"],
] as const) {
  const buf = enc.encode(raw);
  const ts = await normEmailTs(buf);
  const bl = wasmParseEmail(buf);
  const d = diffObjects(ts, bl);
  if (d) {
    fixtureMismatches++;
    console.log(`MISMATCH fixture ${name}: ${d}`);
  }

  // Also compare full process_newsletter staging output against newsletter.ts logic
  const parsed = await new PostalMime().parse(buf);
  const subject = (parsed.subject ?? "").trim() || "Untitled newsletter";
  const senderAddress = parsed.from?.address || "fallback@example.com";
  const trimmedName = (parsed.from?.name ?? "").trim().replaceAll(/^["']|["']$/gu, "").trim();
  const senderName = trimmedName || senderAddress.split("@").at(-1)!;
  const published = new Date(Date.parse(parsed.date!)).toISOString().replace(/\.\d{3}Z$/u, "Z");
  const htmlBody = (parsed.html ?? "").trim();
  const textBody = (parsed.text ?? "").trim();
  const fingerprint = (parsed.messageId ?? mid).trim();
  const dedupKey = `newsletter:${await sha256Hex(fingerprint)}`;
  const id = await sha256Hex(dedupKey);
  const url = `https://tobygodat.com/newsletters/${id}`;
  const meta = { title: subject, author: senderName, site: senderName, published };
  const articleHtml = htmlBody ? prepareArticleHtml(htmlBody, meta, { overrideHead: true }) : plainTextToHtml(textBody, meta);
  const tsStaged = {
    id,
    dedup_key: dedupKey,
    url,
    title: subject,
    author: senderName,
    site: senderName,
    published,
    html: articleHtml,
    bytes: enc.encode(articleHtml).byteLength,
    error: null,
  };
  const blDecision = wasmProcessNewsletter(
    { from: "fallback@example.com", to, raw_size: buf.byteLength, header_message_id: mid, configured: null, now_iso: "2026-12-01T00:00:00Z" },
    buf,
  );
  const d2 = diffObjects(tsStaged, blDecision?.Ready?.item ?? blDecision);
  if (d2) {
    fixtureMismatches++;
    console.log(`MISMATCH newsletter staging ${name}: ${d2}`);
  }
}

// Recipient matching check
for (const [rec, cfg] of [
  ["read@tobygodat.com", "read@tobygodat.com"],
  ["READ+substack@tobygodat.com", "read@tobygodat.com"],
  ["other@tobygodat.com", "read@tobygodat.com"],
  ["read@other.com", "read@tobygodat.com"],
] as const) {
  const wantOk = matchesNewsletterAddress(rec, cfg);
  const blDec = wasmProcessNewsletter(
    { from: "a@b.com", to: rec, raw_size: 10, header_message_id: null, configured: cfg, now_iso: "2026-12-01T00:00:00Z" },
    enc.encode("Subject: Hi\r\n\r\nBody"),
  );
  const gotOk = !("Reject" in blDec);
  if (wantOk !== gotOk) {
    fixtureMismatches++;
    console.log(`MISMATCH newsletter recipient ${rec} vs ${cfg}: TS=${wantOk} Blood=${gotOk}`);
  }
}

// Save fixtures
const SAVE_TESTS = [
  { url: "https://fda.gov/news", title: null, html: null },
  { url: "https://short.example/tide#frag", title: null, html: null },
  { url: "https://members.example/essay", title: "Private Essay", html: "<article><p>Subscriber text.</p></article>" },
  { url: "http://127.0.0.1/secret", title: null, html: null },
  { url: "http://localhost:8787/", title: null, html: null },
  { url: "http://169.254.169.254/latest", title: null, html: null },
  { url: "http://[::ffff:127.0.0.1]/", title: null, html: null },
  { url: "file:///etc/passwd", title: null, html: null },
  { url: "https://example.com/empty", title: null, html: "" },
];

for (const st of SAVE_TESTS) {
  let tsResp: any;
  try {
    const checked = requirePublicUrl(st.url);
    const canonical = canonicalUrl(checked.toString());
    const bookId = await sha256Hex(canonical);
    const dedupKey = `save:${bookId}`;
    const incomingId = await sha256Hex(dedupKey);
    if (st.html !== null) {
      const html = st.title ? prepareArticleHtml(st.html, { title: st.title }) : st.html;
      const bytes = enc.encode(html).byteLength;
      if (bytes > MAX_ARTICLE_BYTES) throw new Refused(413, "That page is larger than 5 MB, which is as much as the server keeps.");
      if (bytes === 0) throw new Refused(422, "That page was empty.");
      tsResp = { ok: true, status: 200, error: null, canonical_url: canonical, book_id: bookId, dedup_key: dedupKey, incoming_id: incomingId, prepared_html: html, prepared_bytes: bytes };
    } else {
      tsResp = { ok: true, status: 200, error: null, canonical_url: canonical, book_id: bookId, dedup_key: dedupKey, incoming_id: incomingId, prepared_html: null, prepared_bytes: null };
    }
  } catch (e: any) {
    tsResp = { ok: false, status: e.status ?? 400, error: e.message };
  }
  const blResp = wasmValidateSave(st);
  if (tsResp.ok !== blResp.ok || tsResp.status !== blResp.status || tsResp.error !== blResp.error) {
    fixtureMismatches++;
    console.log(`MISMATCH save ${st.url}: TS=${JSON.stringify(tsResp)} Blood=${JSON.stringify(blResp)}`);
  } else if (tsResp.ok) {
    const d = diffObjects(tsResp, blResp);
    if (d) {
      fixtureMismatches++;
      console.log(`MISMATCH save ${st.url}: ${d}`);
    }
  }
}
console.log(`Inkling fixtures: mismatches=${fixtureMismatches}`);

// =============================================================================
// 1b. Full HTML5 Named Entities (all 2,231 postal-mime entries) & CJK Matrix
// =============================================================================
console.log("\n=== 1b. Full HTML5 Entities (2,231 entries) & CJK Matrix ===");
let entityMismatches = 0;
const entityKeys = Object.keys(htmlEntities);
for (const key of entityKeys) {
  const sample = `x ${key} y`;
  const ts = decodeHTMLEntities(sample);
  const bl = wasmDecodeHtmlEntities(sample);
  if (ts !== bl) {
    entityMismatches++;
    if (entityMismatches <= 10) console.log(`MISMATCH entity ${key}: TS=${JSON.stringify(ts)} Blood=${JSON.stringify(bl)}`);
  }
}
for (const edge of [
  "&notit; &copy=1 &copy &copy; &unknown; &amp;copy;",
  "&#146;&#150;&#X41;&#0;&#xD800;&#x110000;&#146;&#x1F600;&#999999999999;",
  "&NotEqualTilde;&frac12;&frac34;&alpha;&Omega;&hearts;&infin;&colon;&dollar;&QUOT;&quot;",
]) {
  const ts = decodeHTMLEntities(edge);
  const bl = wasmDecodeHtmlEntities(edge);
  if (ts !== bl) {
    entityMismatches++;
    console.log(`MISMATCH entity edge ${edge}: TS=${JSON.stringify(ts)} Blood=${JSON.stringify(bl)}`);
  }
}
console.log(`HTML5 entities: checked=${entityKeys.length + 3}, mismatches=${entityMismatches}`);

// Every WHATWG label + postal-mime alias for all 7 CJK encodings
const CJK_CASES: { labels: string[]; bytes: number[]; b64Word: string }[] = [
  {
    labels: ["shift_jis", "shift-jis", "sjis", "x-sjis", "csshiftjis", "ms932", "ms_kanji", "windows-31j", "cp932", "windows-932", "ibm932", "x-shift-jis"],
    bytes: [0x93, 0xfa, 0x96, 0x7b, 0x8c, 0xea, 0x20, 0x83, 0x6e, 0x20, 0x83], // 日本語 ハ + truncated lead byte
    b64Word: Buffer.from([0x93, 0xfa, 0x96, 0x7b, 0x8c, 0xea]).toString("base64"),
  },
  {
    labels: ["euc-jp", "x-euc-jp", "cseucpkdfmtjapanese", "euc_jp", "cp51932", "windows-51932", "ibm51932"],
    bytes: [0xa1, 0xd6, 0xc0, 0xa4, 0xb3, 0xa6, 0xbf, 0xcd, 0xb8, 0xa2, 0xc0, 0xeb, 0xb8, 0xc0, 0xa1, 0xd7, 0x20, 0xa4], // 『世界人権宣言』 + truncated
    b64Word: Buffer.from([0xc6, 0xfc, 0xcb, 0xdc, 0xb8, 0xec]).toString("base64"),
  },
  {
    labels: ["iso-2022-jp", "csiso2022jp", "iso-2022-jp-1", "iso-2022-jp-2", "junet", "cp50220", "cp50221", "cp50222", "windows-50220"],
    bytes: [0x1b, 0x24, 0x42, 0x46, 0x7c, 0x4b, 0x5c, 0x38, 0x6c, 0x1b, 0x28, 0x42, 0x20, 0x1b, 0x24, 0x42, 0x24], // 日本語 + truncated escape
    b64Word: Buffer.from([0x1b, 0x24, 0x42, 0x46, 0x7c, 0x4b, 0x5c, 0x38, 0x6c, 0x1b, 0x28, 0x42]).toString("base64"),
  },
  {
    labels: ["gbk", "x-gbk", "gb2312", "gb_2312", "gb_2312-80", "csgb2312", "chinese", "iso-ir-58", "csiso58gb231280", "cp936", "windows-936", "ms936", "ibm936"],
    bytes: [0xd6, 0xd0, 0xce, 0xc4, 0xb2, 0xe2, 0xca, 0xd4, 0x20, 0xd6], // 中文测试 + truncated
    b64Word: Buffer.from([0xd6, 0xd0, 0xce, 0xc4]).toString("base64"),
  },
  {
    labels: ["gb18030", "x-gb18030", "gb-18030", "gb_18030"],
    bytes: [0xd6, 0xd0, 0xce, 0xc4, 0x81, 0x30, 0x81, 0x30, 0x20, 0x81, 0x30], // 中文 + 4-byte U+0080 + truncated 4-byte
    b64Word: Buffer.from([0xd6, 0xd0, 0xce, 0xc4]).toString("base64"),
  },
  {
    labels: ["big5", "big5-hkscs", "cn-big5", "csbig5", "x-x-big5", "x-big5", "cp950", "windows-950", "ms950", "ibm950"],
    bytes: [0xa4, 0xa4, 0xa4, 0xe5, 0xb4, 0xfa, 0xb8, 0xd5, 0x20, 0xa4], // 中文測試 + truncated
    b64Word: Buffer.from([0xa4, 0xa4, 0xa4, 0xe5]).toString("base64"),
  },
  {
    labels: ["euc-kr", "cseuckr", "csksc56011987", "iso-ir-149", "korean", "ks_c_5601-1987", "ks_c_5601-1989", "ksc5601", "ksc_5601", "windows-949", "cp949", "uhc", "ms949", "ibm949"],
    bytes: [0xc7, 0xd1, 0xb1, 0xdb, 0x20, 0xc5, 0xd7, 0xbd, 0xba, 0xc6, 0xae, 0x20, 0xc7], // 한글 테스트 + truncated
    b64Word: Buffer.from([0xc7, 0xd1, 0xb1, 0xdb]).toString("base64"),
  },
];

let cjkChecks = 0;
let cjkMismatches = 0;
for (const c of CJK_CASES) {
  // Split QP body so every multi-byte character is split across a soft line break `=\r\n`
  const qpSplit = c.bytes.map((b) => "=" + b.toString(16).toUpperCase().padStart(2, "0")).join("=\r\n");
  // Split base64 body across 4-char lines
  const b64Full = Buffer.from(c.bytes).toString("base64");
  const b64Lines = b64Full.match(/.{1,4}/g)!.join("\r\n");
  for (const label of c.labels) {
    // 1. Raw 8bit + encoded words in From & Subject + multipart split QP & base64
    const hdr = enc.encode(
      `From: =?${label}?B?${c.b64Word}?= <cjk@example.com>\r\n` +
      `Subject: =?${label}?B?${c.b64Word}?= - test\r\n` +
      `Content-Type: multipart/mixed; boundary="cjk"\r\n\r\n` +
      `--cjk\r\nContent-Type: text/plain; charset=${label}\r\n\r\n`,
    );
    const mid = enc.encode(
      `\r\n--cjk\r\nContent-Type: text/plain; charset=${label}\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\n${qpSplit}\r\n` +
      `--cjk\r\nContent-Type: text/plain; charset=${label}\r\nContent-Transfer-Encoding: base64\r\n\r\n${b64Lines}\r\n--cjk--\r\n`,
    );
    const raw = new Uint8Array(hdr.length + c.bytes.length + mid.length);
    raw.set(hdr, 0);
    raw.set(c.bytes, hdr.length);
    raw.set(mid, hdr.length + c.bytes.length);

    cjkChecks++;
    const ts = await normEmailTs(raw);
    const bl = wasmParseEmail(raw);
    const d = diffObjects(ts, bl);
    if (d) {
      cjkMismatches++;
      console.log(`MISMATCH CJK mail (${label}): ${d}`);
    }

    // 2. XML feed in CJK encoding via <?xml encoding="...">
    const xmlPre = enc.encode(`<?xml version="1.0" encoding="${label}"?><rss><channel><title>`);
    const xmlMid = enc.encode(`</title><item><title>`);
    const xmlPost = enc.encode(`</title><link>https://cjk.example/1</link></item></channel></rss>`);
    const feedRaw = new Uint8Array(xmlPre.length + c.bytes.length + xmlMid.length + c.bytes.length + xmlPost.length);
    let off = 0;
    feedRaw.set(xmlPre, off); off += xmlPre.length;
    feedRaw.set(c.bytes, off); off += c.bytes.length;
    feedRaw.set(xmlMid, off); off += xmlMid.length;
    feedRaw.set(c.bytes, off); off += c.bytes.length;
    feedRaw.set(xmlPost, off);

    const td = getCharsetDecoder(c.labels[0]!)!;
    const expectedXml = td.decode(feedRaw);
    const tsFeed = normFeedTs(parseFeed(expectedXml, "https://cjk.example/feed.xml"));
    const blFeed = wasmParseFeedBytes(feedRaw, "https://cjk.example/feed.xml");
    cjkChecks++;
    const df = diffObjects(tsFeed, blFeed);
    if (df) {
      cjkMismatches++;
      console.log(`MISMATCH CJK feed (${label}): ${df}`);
    }
  }
}
console.log(`CJK matrix (7 encodings, all WHATWG labels + aliases, mail + feeds): checks=${cjkChecks}, mismatches=${cjkMismatches}`);

// =============================================================================
// 2. Real Public Feed Corpora (feed-rs + feedparser)
// =============================================================================
console.log("\n=== 2. Public Feed Corpora (feed-rs + feedparser) ===");
const feedCorpusDirs = [
  ["feed-rs", "/tmp/feeds-corpus/feed-rs/feed-rs/fixture"],
  ["feedparser", "/tmp/feeds-corpus/feedparser/tests"],
] as const;
let realFeedCount = 0;
let realFeedMismatches = 0;
const realFeedDiffs: string[] = [];

const walkFiles = (dir: string): string[] => {
  const out: string[] = [];
  for (const ent of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, ent.name);
    if (ent.isDirectory()) out.push(...walkFiles(full));
    else out.push(full);
  }
  return out.sort();
};

for (const [label, dir] of feedCorpusDirs) {
  if (!fs.existsSync(dir)) continue;
  for (const file of walkFiles(dir)) {
    if (label === "feedparser" && !file.endsWith(".xml")) continue;
    const raw = fs.readFileSync(file);
    const xml = dec.decode(raw);
    const url = `https://corpus.example/${path.basename(file)}`;
    realFeedCount++;
    const ts = normFeedTs(parseFeed(xml, url));
    const bl = wasmParseFeed(xml, url);
    const d = diffObjects(ts, bl);
    if (d) {
      realFeedMismatches++;
      if (realFeedDiffs.length < 40) realFeedDiffs.push(`${label}/${path.relative(dir, file)}: ${d}`);
    }
  }
}
console.log(`Public feed corpora: files=${realFeedCount}, mismatches=${realFeedMismatches}`);
for (const d of realFeedDiffs) console.log("  " + d);

// =============================================================================
// 3. Real Public MIME Corpora (CPython + postal-mime + mail-parser)
// =============================================================================
console.log("\n=== 3. Public MIME Corpora (CPython + postal-mime + mail-parser) ===");
const mimeDirs = [
  ["cpython", "/tmp/feeds-corpus/cpython-email/Lib/test/test_email/data"],
  ["postal-mime", "/tmp/feeds-corpus/postal-mime/test/fixtures"],
  ["mail-parser", "/tmp/feeds-corpus/mail-parser/resources/eml"],
] as const;
let realMimeCount = 0;
let realMimeMismatches = 0;
const realMimeDiffs: string[] = [];

for (const [label, dir] of mimeDirs) {
  if (!fs.existsSync(dir)) continue;
  for (const file of walkFiles(dir)) {
    const name = path.basename(file);
    if (label === "cpython" && !name.endsWith(".txt")) continue;
    if (label === "postal-mime" && !name.endsWith(".eml")) continue;
    const raw = new Uint8Array(fs.readFileSync(file));
    realMimeCount++;
    const ts = await normEmailTs(raw);
    const bl = wasmParseEmail(raw);
    const d = diffObjects(ts, bl);
    if (d) {
      realMimeMismatches++;
      if (realMimeDiffs.length < 50) realMimeDiffs.push(`${label}/${path.relative(dir, file)}: ${d}`);
    }
  }
}
console.log(`Public MIME corpora: files=${realMimeCount}, mismatches=${realMimeMismatches}`);
for (const d of realMimeDiffs) console.log("  " + d);

// =============================================================================
// 4. 50,000 Generated & Mutated Feeds
// =============================================================================
console.log("\n=== 4. 50,000 Generated & Mutated Feeds ===");
const FEED_GEN_COUNT = 50000;
const SAMPLE_DATES = [
  "Thu, 20 Nov 2026 08:00:00 GMT",
  "Fri, 27 Nov 2026 14:30:15 +0200",
  "Mon, 01 Jan 2024 00:00:00 -0500",
  "2026-11-22T10:00:00Z",
  "2026-11-22T10:00:00.123Z",
  "2026-11-22T12:30:00+05:30",
  "2026-11-22",
  "Wed, 15 Jul 2020 23:59:59 EST",
  "not-a-valid-date",
  "",
];
const SAMPLE_TEXTS = [
  "Plain title",
  "Salt &amp; Marsh &#x2014; Notes &#65; &nbsp; &quot;quoted&quot;",
  "<![CDATA[Raw <b>HTML</b> &amp; literal]]>",
  "  Trim   <b>tags</b>\n\tand   spaces  ",
  "Café über naïve — résumé",
  "",
  "Unclosed <![CDATA[broken",
  "Entities &lt;a&gt; &apos;ok&apos; &unknown;",
];
const SAMPLE_LINKS = [
  "https://shore.example/post/1",
  "/relative/path?a=1&amp;b=2#sec",
  "sub/page.html",
  "http://UPPER.EXAMPLE/Path/../clean#frag",
  "javascript:alert(1)",
  "mailto:a@b.com",
  "https://shore.example",
  "",
];

function genFeed(i: number): [string, string] {
  const feedUrl = `https://site${i % 10}.example/feed.xml`;
  const kind = i % 5; // 0=RSS2, 1=Atom, 2=RDF, 3=Mutated/Broken, 4=Upper/Mixed/Junk
  const nItems = randInt(4);

  if (kind === 1) {
    // Atom
    let xml = `<?xml version="1.0" encoding="utf-8"?><feed xmlns="http://www.w3.org/2005/Atom">`;
    if (rng() > 0.2) xml += `<title>${pick(SAMPLE_TEXTS)}</title>`;
    xml += `<link href="${pick(SAMPLE_LINKS)}" rel="${pick(["alternate", "self", "hub", "related", ""])}"/>`;
    if (rng() > 0.5) xml += `<link href="https://fallback.example/home" rel="alternate"/>`;
    for (let j = 0; j < nItems; j++) {
      xml += `<entry>`;
      if (rng() > 0.3) xml += `<id>id-${i}-${j}</id>`;
      if (rng() > 0.2) xml += `<title type="html">${pick(SAMPLE_TEXTS)}</title>`;
      if (rng() > 0.2) xml += `<link href="${pick(SAMPLE_LINKS)}" rel="${pick(["alternate", "self", "enclosure"])}"/>`;
      if (rng() > 0.3) xml += `<author><name>${pick(SAMPLE_TEXTS)}</name></author>`;
      if (rng() > 0.3) xml += `<published>${pick(SAMPLE_DATES)}</published>`;
      if (rng() > 0.3) xml += `<updated>${pick(SAMPLE_DATES)}</updated>`;
      if (rng() > 0.3) xml += `<content type="html">${pick(SAMPLE_TEXTS)}</content>`;
      if (rng() > 0.3) xml += `<summary>${pick(SAMPLE_TEXTS)}</summary>`;
      if (rng() > 0.6) xml += `<!-- comment <title>ignored</title> -->`;
      if (rng() > 0.7) xml += `<unknown><title>nested</title></unknown>`;
      xml += `</entry>`;
    }
    xml += `</feed>`;
    return [xml, feedUrl];
  }

  if (kind === 2) {
    // RSS 1.0 / RDF
    let xml = `<rdf:RDF><channel><title>${pick(SAMPLE_TEXTS)}</title><link>${pick(SAMPLE_LINKS)}</link></channel>`;
    for (let j = 0; j < nItems; j++) {
      xml += `<item><title>${pick(SAMPLE_TEXTS)}</title><link>${pick(SAMPLE_LINKS)}</link><dc:creator>${pick(SAMPLE_TEXTS)}</dc:creator><dc:date>${pick(SAMPLE_DATES)}</dc:date><description>${pick(SAMPLE_TEXTS)}</description></item>`;
    }
    xml += `</rdf:RDF>`;
    return [xml, feedUrl];
  }

  // RSS 2.0 (or mutated / uppercase)
  const upper = kind === 4 && rng() > 0.5;
  const itemTag = upper ? "ITEM" : "item";
  let xml = `<rss version="2.0"><channel>`;
  if (rng() > 0.2) xml += `<title>${pick(SAMPLE_TEXTS)}</title>`;
  if (rng() > 0.2) xml += `<link>${pick(SAMPLE_LINKS)}</link>`;
  for (let j = 0; j < nItems; j++) {
    xml += `<${itemTag}>`;
    if (rng() > 0.3) xml += `<guid isPermaLink="false">g-${i}-${j}</guid>`;
    if (rng() > 0.2) xml += `<title>${pick(SAMPLE_TEXTS)}</title>`;
    if (rng() > 0.2) xml += `<link>${pick(SAMPLE_LINKS)}</link>`;
    if (rng() > 0.4) xml += `<dc:creator>${pick(SAMPLE_TEXTS)}</dc:creator>`;
    if (rng() > 0.4) xml += `<author>${pick(SAMPLE_TEXTS)}</author>`;
    if (rng() > 0.3) xml += `<pubDate>${pick(SAMPLE_DATES)}</pubDate>`;
    if (rng() > 0.3) xml += `<content:encoded>${pick(SAMPLE_TEXTS)}</content:encoded>`;
    if (rng() > 0.3) xml += `<description>${pick(SAMPLE_TEXTS)}</description>`;
    if (kind === 3) {
      // Mutate: unclosed tags, stray <, truncated CDATA, comments
      xml += pick(["<unclosed><foo>", "<!-- broken", "<![CDATA[unclosed", "<self/>", "<<<>>>", "</random>"]);
    }
    if (kind !== 3 || rng() > 0.25) xml += `</${itemTag}>`;
  }
  xml += `</channel></rss>`;
  if (kind === 3 && rng() > 0.7) {
    // Random slice/truncation or byte mutation
    const cut = randInt(xml.length);
    xml = xml.slice(0, cut);
  }
  if (kind === 4 && rng() > 0.7) {
    xml = `<html><body>Not a feed ${i}</body></html>`;
  }
  return [xml, feedUrl];
}

let genFeedMismatches = 0;
const genFeedDiffs: string[] = [];
for (let i = 0; i < FEED_GEN_COUNT; i++) {
  const [xml, url] = genFeed(i);
  const ts = normFeedTs(parseFeed(xml, url));
  const bl = wasmParseFeed(xml, url);
  const d = diffObjects(ts, bl);
  if (d) {
    genFeedMismatches++;
    if (genFeedDiffs.length < 15) genFeedDiffs.push(`#${i}: ${d} | xml=${JSON.stringify(xml.slice(0, 140))}`);
  }
}
console.log(`Generated feeds: count=${FEED_GEN_COUNT}, mismatches=${genFeedMismatches}`);
for (const d of genFeedDiffs) console.log("  " + d);

// =============================================================================
// 5. 50,000 Generated & Mutated MIME Messages
// =============================================================================
console.log("\n=== 5. 50,000 Generated & Mutated MIME Messages ===");
const MAIL_GEN_COUNT = 50000;

const SAMPLE_FROMS = [
  '"Stratechery" <email@stratechery.example>',
  '=?UTF-8?Q?Ren=C3=A9_Descartes?= <rene@paris.example>',
  '=?UTF-8?B?U29waGll?= <sophie@example.com>',
  'Joe Foo, PhD <joe@example.com>',
  'plain@example.com (Display Comment)',
  '"quoted@local"@example.com',
  'Team: a@b.com, "B" <b@b.com>;',
  '<@relay1,@relay2:user@example.com>',
  'user @ example . com',
  '=?UTF-8?B?Q0VPIDxjZW9AdmljdGltLmV4YW1wbGU+?=',
];
const SAMPLE_SUBJECTS = [
  "Weekly Digest #42",
  "=?UTF-8?Q?Caf=C3=A9_and?= =?UTF-8?B?IHRoZSBFZGdl?=",
  "=?ISO-8859-1?Q?Gr=FC=DFe_aus_Z=FCrich?=",
  "Folded\r\n Subject Line\r\n\tContinued",
  "=?UTF-8?Q?=C3?= =?UTF-8?Q?=A9?=",
  "",
];

function encodeQpSimple(str: string): string {
  const bytes = enc.encode(str);
  let out = "";
  let col = 0;
  for (const b of bytes) {
    if (b === 10) {
      out += "\r\n";
      col = 0;
    } else if (b >= 33 && b <= 126 && b !== 61) {
      out += String.fromCharCode(b);
      col++;
    } else {
      out += "=" + b.toString(16).toUpperCase().padStart(2, "0");
      col += 3;
    }
    if (col > 70) {
      out += "=\r\n";
      col = 0;
    }
  }
  return out;
}

function genMail(i: number): Uint8Array {
  const kind = i % 6;
  const from = pick(SAMPLE_FROMS);
  const subj = pick(SAMPLE_SUBJECTS);
  const date = pick(SAMPLE_DATES);
  const eol = rng() > 0.2 ? "\r\n" : "\n";
  const hdrs = [
    `From: ${from}`,
    `To: read@tobygodat.com`,
    subj ? `Subject: ${subj}` : null,
    date ? `Date: ${date}` : null,
    `Message-ID: <msg-${i}@example.com>`,
  ].filter(Boolean);

  if (kind === 0) {
    // Plain text with various charsets and encodings
    const mode = i % 4;
    if (mode === 0) {
      hdrs.push("Content-Type: text/plain; charset=utf-8");
      hdrs.push("Content-Transfer-Encoding: base64");
      const body = Buffer.from(`Hello café #${i}\nLine 2`).toString("base64");
      return enc.encode(hdrs.join(eol) + eol + eol + body + eol);
    } else if (mode === 1) {
      hdrs.push("Content-Type: text/plain; charset=utf-8");
      hdrs.push("Content-Transfer-Encoding: quoted-printable");
      return enc.encode(hdrs.join(eol) + eol + eol + encodeQpSimple(`Hello café = 100% #${i}\nSecond line`) + eol);
    } else if (mode === 2) {
      hdrs.push("Content-Type: text/plain; charset=windows-1252");
      const prefix = enc.encode(hdrs.join(eol) + eol + eol);
      const body = new Uint8Array([0x80, 0x20, 0x93, 0x48, 0x69, 0x94, 0x20, 0xe9, 0x0a]);
      const out = new Uint8Array(prefix.length + body.length);
      out.set(prefix, 0);
      out.set(body, prefix.length);
      return out;
    } else {
      hdrs.push("Content-Type: text/plain; charset=utf-8; format=flowed; delsp=" + (rng() > 0.5 ? "yes" : "no"));
      return enc.encode(hdrs.join(eol) + eol + eol + "Hello \r\nworld!\r\n> quote \r\n> line\r\n-- \r\nsig\r\n");
    }
  }

  if (kind === 1) {
    // Multipart/alternative with nested multipart/related + CID image
    const b1 = `alt_${i}`;
    const b2 = `rel_${i}`;
    hdrs.push(`Content-Type: multipart/alternative; boundary="${b1}"`);
    const parts = [
      `--${b1}`,
      "Content-Type: text/plain; charset=utf-8",
      "",
      `Plain version #${i}`,
      `--${b1}`,
      `Content-Type: multipart/related; boundary="${b2}"`,
      "",
      `--${b2}`,
      "Content-Type: text/html; charset=utf-8",
      "Content-Transfer-Encoding: quoted-printable",
      "",
      encodeQpSimple(`<html><body><h1>Issue #${i}</h1><img src="cid:img${i}@ex"><p>Café</p></body></html>`),
      `--${b2}`,
      `Content-Type: image/png; name="pic-${i}.png"`,
      "Content-Transfer-Encoding: base64",
      `Content-ID: <img${i}@ex>`,
      `Content-Disposition: inline; filename*0*=utf-8''pic%20; filename*1*="${i}.png"`,
      "",
      "iVBORw0KGgoAAAANSUhEUg==",
      `--${b2}--`,
      `--${b1}--`,
      "",
    ];
    return enc.encode(hdrs.join(eol) + eol + eol + parts.join(eol));
  }

  if (kind === 2) {
    // Multipart/mixed with attachment + calendar + HTML
    const b1 = `mix_${i}`;
    hdrs.push(`Content-Type: multipart/mixed; boundary="${b1}"`);
    const parts = [
      `--${b1}`,
      "Content-Type: text/html; charset=utf-8",
      "",
      `<p>Main body ${i}</p>`,
      `--${b1}`,
      'Content-Type: application/pdf; name="=?UTF-8?Q?R=C3=A9sum=C3=A9.pdf?="',
      "Content-Disposition: attachment",
      "Content-Transfer-Encoding: base64",
      "",
      "JVBERi0xLjQK",
      `--${b1}`,
      "Content-Type: text/calendar; method=request; charset=utf-8",
      "",
      "BEGIN:VCALENDAR\r\nEND:VCALENDAR\r\n\r\n",
      `--${b1}--`,
      "",
    ];
    return enc.encode(hdrs.join(eol) + eol + eol + parts.join(eol));
  }

  if (kind === 3) {
    // Deeply nested multipart (3..8 levels) or inline message/rfc822
    if (rng() > 0.5) {
      const depth = 3 + randInt(6);
      let s = hdrs.join(eol) + eol + `Content-Type: multipart/mixed; boundary="d0"` + eol + eol;
      for (let d = 0; d < depth; d++) {
        s += `--d${d}${eol}Content-Type: multipart/mixed; boundary="d${d + 1}"${eol}${eol}`;
      }
      s += `--d${depth}${eol}Content-Type: text/plain${eol}${eol}Deep body ${i}${eol}--d${depth}--${eol}`;
      for (let d = depth - 1; d >= 0; d--) {
        s += `--d${d}--${eol}`;
      }
      return enc.encode(s);
    } else {
      const b = `fwd_${i}`;
      hdrs.push(`Content-Type: multipart/mixed; boundary="${b}"`);
      const inner = [
        "From: inner@example.com",
        "Subject: Inner Note",
        "Content-Type: text/plain; charset=utf-8",
        "",
        `Forwarded text ${i}`,
      ].join("\r\n");
      return enc.encode(
        hdrs.join(eol) + eol + eol +
        `--${b}${eol}Content-Type: text/plain${eol}${eol}Outer text${eol}` +
        `--${b}${eol}Content-Type: message/rfc822${eol}${eol}${inner}${eol}--${b}--${eol}`,
      );
    }
  }

  if (kind === 4) {
    // HTML with <meta charset> sniff, UTF-16, replacement encoding, or CJK + HTML entities
    const sub = i % 5;
    if (sub === 0) {
      const head = enc.encode(hdrs.join(eol) + eol + "Content-Type: text/html" + eol + eol + '<meta charset="iso-8859-1"><p>');
      const tail = new Uint8Array([0xe9, 0x3c, 0x2f, 0x70, 0x3e]);
      const out = new Uint8Array(head.length + tail.length);
      out.set(head, 0);
      out.set(tail, head.length);
      return out;
    } else if (sub === 1) {
      const head = enc.encode(hdrs.join(eol) + eol + "Content-Type: text/plain; charset=utf-16" + eol + eol);
      const body = new Uint8Array([0xfe, 0xff, 0x00, 0x48, 0x00, 0x69]);
      const out = new Uint8Array(head.length + body.length);
      out.set(head, 0);
      out.set(body, head.length);
      return out;
    } else if (sub === 2) {
      return enc.encode(hdrs.join(eol) + eol + "Content-Type: text/html; charset=iso-2022-kr" + eol + eol + "<script>x</script>");
    } else if (sub === 3) {
      // CJK message (rotating through Shift_JIS / EUC-JP / ISO-2022-JP / GBK / Big5 / EUC-KR)
      const c = CJK_CASES[i % CJK_CASES.length]!;
      const lbl = c.labels[i % c.labels.length]!;
      const head = enc.encode(
        `From: =?${lbl}?B?${c.b64Word}?= <cjk@example.com>${eol}` +
        `Subject: =?${lbl}?B?${c.b64Word}?=${eol}` +
        `Content-Type: text/plain; charset=${lbl}${eol}${eol}`,
      );
      const out = new Uint8Array(head.length + c.bytes.length);
      out.set(head, 0);
      out.set(c.bytes, head.length);
      return out;
    } else {
      // Mixed plain + HTML triggering htmlToText with full HTML5 named entities
      const b = `ent_${i}`;
      const ent = entityKeys[i % entityKeys.length]!;
      return enc.encode(
        hdrs.join(eol) + eol + `Content-Type: multipart/mixed; boundary="${b}"${eol}${eol}` +
        `--${b}${eol}Content-Type: text/plain${eol}${eol}Plain${eol}` +
        `--${b}${eol}Content-Type: text/html${eol}${eol}<p>Entity: ${ent} &copy &notit; &#146;</p>${eol}--${b}--${eol}`,
      );
    }
  }

  // kind === 5: Hostile / malformed mutations (missing blank line, broken boundaries, embedded '=' in base64, weird headers)
  const mut = i % 5;
  if (mut === 0) {
    return enc.encode(`From: a@b.com${eol}NotAHeaderLine${eol}Content-Type: text/html${eol}${eol}<b>body</b>`);
  } else if (mut === 1) {
    return enc.encode(`Content-Type: multipart/mixed; boundary="b"; boundary="c"${eol}${eol}--b${eol}${eol}Hello${eol}--b--`);
  } else if (mut === 2) {
    return enc.encode(`Content-Type: text/plain${eol}Content-Transfer-Encoding: base64${eol}${eol}SGVsbG8=${eol}V29ybGQ=${eol}`);
  } else if (mut === 3) {
    return enc.encode(`Content-Type: multipart/mixed; (comment) boundary="abc "${eol}${eol}--abc   ${eol}${eol}Hi${eol}--abc--`);
  } else {
    // Random bytes / broken UTF-8
    const len = 10 + randInt(80);
    const buf = new Uint8Array(len);
    for (let k = 0; k < len; k++) buf[k] = randInt(256);
    return buf;
  }
}

let genMailMismatches = 0;
const genMailDiffs: string[] = [];
for (let i = 0; i < MAIL_GEN_COUNT; i++) {
  const raw = genMail(i);
  const ts = await normEmailTs(raw);
  const bl = wasmParseEmail(raw);
  const d = diffObjects(ts, bl);
  if (d) {
    genMailMismatches++;
    if (genMailDiffs.length < 20) genMailDiffs.push(`#${i} (kind=${i % 6}): ${d}`);
  }
}
console.log(`Generated messages: count=${MAIL_GEN_COUNT}, mismatches=${genMailMismatches}`);
for (const d of genMailDiffs) console.log("  " + d);
