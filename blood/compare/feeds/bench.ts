import fs from "node:fs";
import path from "node:path";
import { performance } from "node:perf_hooks";
import { parseFeed } from "../../../server/src/feed-xml.ts";
import PostalMime from "../../../server/node_modules/postal-mime/src/postal-mime.ts";

const enc = new TextEncoder();
const dec = new TextDecoder();

// Build a realistic ~1 MB RSS 2.0 feed (~1,048,576 bytes) with CDATA, entities, dates, links
function make1MbFeed(): { xml: string; bytes: Uint8Array } {
  const para =
    "<p>The tide rose steadily across the salt marsh &amp; flats while curlews called along the channel &#8212; notes on craft, writing, and long essays.</p>";
  const parts: string[] = [
    `<?xml version="1.0" encoding="UTF-8"?><rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:dc="http://purl.org/dc/elements/1.1/"><channel><title>The Shore &amp; Flats</title><link>https://shore.example/</link>`,
  ];
  let total = parts[0]!.length;
  let idx = 0;
  while (total < 1024 * 1024 - 512) {
    const item = `<item><guid>https://shore.example/post/${idx}</guid><title>Dispatch #${idx}: Morning &amp; Tide</title><link>https://shore.example/post/${idx}</link><dc:creator>Ana Lima</dc:creator><pubDate>Thu, 20 Nov 2026 08:00:00 GMT</pubDate><content:encoded><![CDATA[${para.repeat(5)}]]></content:encoded></item>\n`;
    parts.push(item);
    total += item.length;
    idx++;
  }
  parts.push("</channel></rss>");
  const xml = parts.join("");
  return { xml, bytes: enc.encode(xml) };
}

// Build a realistic ~1 MB multipart/alternative + multipart/related newsletter (HTML + plain + base64 inline image)
function make1MbMessage(): Uint8Array {
  const htmlChunk = `<p>This week on the web: aggregation theory, edge runtimes, and caf&eacute; conversations about writing tools.</p>\n`;
  const plainChunk = `This week on the web: aggregation theory, edge runtimes, and cafe conversations about writing tools.\n`;
  const htmlBody = `<!doctype html><html><body><article><h1>Weekly Issue</h1><img src="cid:hero@example">${htmlChunk.repeat(3200)}</article></body></html>`;
  const plainBody = plainChunk.repeat(1800);
  // Base64 inline PNG payload (~360 KB raw -> ~480 KB base64) wrapped at 76 chars
  const imgRaw = new Uint8Array(360 * 1024);
  for (let i = 0; i < imgRaw.length; i++) imgRaw[i] = (i * 31 + 17) & 0xff;
  const imgB64Raw = Buffer.from(imgRaw).toString("base64");
  const imgLines: string[] = [];
  for (let i = 0; i < imgB64Raw.length; i += 76) imgLines.push(imgB64Raw.slice(i, i + 76));

  const msg = [
    'From: "Stratechery" <email@stratechery.example>',
    "To: read@tobygodat.com",
    "Subject: =?UTF-8?Q?Weekly_Dispatch_=E2=80=94_Aggregation_and_the_Edge?=",
    "Date: Thu, 26 Nov 2026 12:00:00 +0000",
    "Message-ID: <issue-1mb@stratechery.example>",
    'Content-Type: multipart/alternative; boundary="alt_1mb"',
    "",
    "--alt_1mb",
    "Content-Type: text/plain; charset=utf-8",
    "",
    plainBody,
    "--alt_1mb",
    'Content-Type: multipart/related; boundary="rel_1mb"',
    "",
    "--rel_1mb",
    "Content-Type: text/html; charset=utf-8",
    "",
    htmlBody,
    "--rel_1mb",
    'Content-Type: image/png; name="hero.png"',
    "Content-Transfer-Encoding: base64",
    "Content-ID: <hero@example>",
    "Content-Disposition: inline",
    "",
    imgLines.join("\r\n"),
    "--rel_1mb--",
    "--alt_1mb--",
    "",
  ].join("\r\n");
  return enc.encode(msg);
}

const wasmPath = path.resolve(process.cwd(), "blood/out/feeds_wasm.wasm");
const wasmBytes = fs.readFileSync(wasmPath);
const charsetDecoders = new Map<string, TextDecoder | null>();
let wasmInst!: WebAssembly.Instance;
const { instance } = await WebAssembly.instantiate(wasmBytes, {
  env: {
    ink_decode_charset(lp: number, ll: number, bp: number, bl: number, op: number, oc: number): number {
      const mem = new Uint8Array((wasmInst.exports.memory as WebAssembly.Memory).buffer);
      const label = dec.decode(mem.subarray(lp >>> 0, (lp >>> 0) + (ll >>> 0)));
      let td = charsetDecoders.get(label);
      if (td === undefined) {
        try { td = new TextDecoder(label, { fatal: false }); } catch { td = null; }
        charsetDecoders.set(label, td);
      }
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

const feed = make1MbFeed();
const feedUrl = "https://shore.example/rss.xml";
const feedUrlBytes = enc.encode(feedUrl);
const mailBytes = make1MbMessage();

const inCap = Math.max(feed.bytes.length, mailBytes.length) + 1024;
const inPtr = ex.blood_alloc(inCap, 16) >>> 0;
const urlPtr = ex.blood_alloc(256, 16) >>> 0;
const outCap = 4 * 1024 * 1024;
const outPtr = ex.blood_alloc(outCap, 16) >>> 0;

function stats(arr: number[]) {
  const s = [...arr].sort((a, b) => a - b);
  const med = s[Math.floor(s.length / 2)]!;
  return { median: med, min: s[0]!, max: s[s.length - 1]!, runs: s.length };
}

// Verify correctness first
const tsFeed = parseFeed(feed.xml, feedUrl)!;
new Uint8Array(ex.memory.buffer, inPtr, feed.bytes.length).set(feed.bytes);
new Uint8Array(ex.memory.buffer, urlPtr, feedUrlBytes.length).set(feedUrlBytes);
const blFeedJsonLen = ex.feeds_parse_feed(inPtr, feed.bytes.length, urlPtr, feedUrlBytes.length, outPtr, outCap) >>> 0;
const blFeed = JSON.parse(dec.decode(new Uint8Array(ex.memory.buffer, outPtr, blFeedJsonLen)));
if (tsFeed.items.length !== blFeed.items.length) {
  throw new Error(`Feed item count mismatch: TS=${tsFeed.items.length} Blood=${blFeed.items.length}`);
}

const tsMail = await new PostalMime().parse(mailBytes);
new Uint8Array(ex.memory.buffer, inPtr, mailBytes.length).set(mailBytes);
const blMailJsonLen = ex.feeds_parse_email(inPtr, mailBytes.length, outPtr, outCap) >>> 0;
const blMail = JSON.parse(dec.decode(new Uint8Array(ex.memory.buffer, outPtr, blMailJsonLen)));
if (tsMail.html !== blMail.html || tsMail.text !== blMail.text || tsMail.attachments.length !== blMail.attachments.length) {
  throw new Error("1 MB mail parse output mismatch!");
}

console.log(`Runtime: Node ${process.version}`);
console.log(`1 MB feed: ${feed.bytes.length} bytes (${tsFeed.items.length} items)`);
console.log(`1 MB message: ${mailBytes.length} bytes (html=${tsMail.html?.length} chars, text=${tsMail.text?.length} chars, attachments=${tsMail.attachments.length})`);

// Warmup (3 iterations each)
for (let w = 0; w < 3; w++) {
  parseFeed(feed.xml, feedUrl);
  new Uint8Array(ex.memory.buffer, inPtr, feed.bytes.length).set(feed.bytes);
  new Uint8Array(ex.memory.buffer, urlPtr, feedUrlBytes.length).set(feedUrlBytes);
  ex.feeds_parse_feed_bench(inPtr, feed.bytes.length, urlPtr, feedUrlBytes.length);

  await new PostalMime().parse(mailBytes);
  new Uint8Array(ex.memory.buffer, inPtr, mailBytes.length).set(mailBytes);
  ex.feeds_parse_email_bench(inPtr, mailBytes.length);
}

const RUNS = 9;
const feedTsTimes: number[] = [];
const feedWasmTimes: number[] = [];
const feedWasmJsonTimes: number[] = [];

let sink = 0;
for (let r = 0; r < RUNS; r++) {
  // A: TypeScript
  let t0 = performance.now();
  const f = parseFeed(feed.xml, feedUrl)!;
  sink += f.items.length;
  feedTsTimes.push(performance.now() - t0);

  // B: Blood Wasm (parse only, including copy into wasm linear memory)
  t0 = performance.now();
  new Uint8Array(ex.memory.buffer, inPtr, feed.bytes.length).set(feed.bytes);
  new Uint8Array(ex.memory.buffer, urlPtr, feedUrlBytes.length).set(feedUrlBytes);
  sink += ex.feeds_parse_feed_bench(inPtr, feed.bytes.length, urlPtr, feedUrlBytes.length) >>> 0;
  feedWasmTimes.push(performance.now() - t0);

  // C: Blood Wasm + JSON encode/decode across boundary
  t0 = performance.now();
  new Uint8Array(ex.memory.buffer, inPtr, feed.bytes.length).set(feed.bytes);
  new Uint8Array(ex.memory.buffer, urlPtr, feedUrlBytes.length).set(feedUrlBytes);
  const n = ex.feeds_parse_feed(inPtr, feed.bytes.length, urlPtr, feedUrlBytes.length, outPtr, outCap) >>> 0;
  const parsed = JSON.parse(dec.decode(new Uint8Array(ex.memory.buffer, outPtr, n)));
  sink += parsed.items.length;
  feedWasmJsonTimes.push(performance.now() - t0);
}

const mailTsTimes: number[] = [];
const mailWasmTimes: number[] = [];
const mailWasmJsonTimes: number[] = [];

for (let r = 0; r < RUNS; r++) {
  // A: TypeScript postal-mime
  let t0 = performance.now();
  const m = await new PostalMime().parse(mailBytes);
  sink += (m.html?.length ?? 0) + m.attachments.length;
  mailTsTimes.push(performance.now() - t0);

  // B: Blood Wasm (parse only, including copy into wasm linear memory)
  t0 = performance.now();
  new Uint8Array(ex.memory.buffer, inPtr, mailBytes.length).set(mailBytes);
  sink += ex.feeds_parse_email_bench(inPtr, mailBytes.length) >>> 0;
  mailWasmTimes.push(performance.now() - t0);

  // C: Blood Wasm + JSON encode/decode across boundary
  t0 = performance.now();
  new Uint8Array(ex.memory.buffer, inPtr, mailBytes.length).set(mailBytes);
  const n = ex.feeds_parse_email(inPtr, mailBytes.length, outPtr, outCap) >>> 0;
  const parsed = JSON.parse(dec.decode(new Uint8Array(ex.memory.buffer, outPtr, n)));
  sink += (parsed.html?.length ?? 0) + parsed.attachments.length;
  mailWasmJsonTimes.push(performance.now() - t0);
}

const fmt = (s: ReturnType<typeof stats>) =>
  `median=${s.median.toFixed(2)} ms (range ${s.min.toFixed(2)}..${s.max.toFixed(2)} ms, n=${s.runs})`;

console.log("\n=== 1 MB Feed (interleaved, Node V8) ===");
console.log("  TypeScript (feed-xml.ts)  :", fmt(stats(feedTsTimes)));
console.log("  Blood Wasm (parse)        :", fmt(stats(feedWasmTimes)));
console.log("  Blood Wasm (parse + JSON) :", fmt(stats(feedWasmJsonTimes)));

console.log("\n=== 1 MB Message (interleaved, Node V8) ===");
console.log("  TypeScript (postal-mime)  :", fmt(stats(mailTsTimes)));
console.log("  Blood Wasm (parse)        :", fmt(stats(mailWasmTimes)));
console.log("  Blood Wasm (parse + JSON) :", fmt(stats(mailWasmJsonTimes)));
console.log("sink:", sink);
