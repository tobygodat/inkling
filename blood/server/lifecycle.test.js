import {expect,it} from "vitest"
import wasm from "./worker.wasm"
import {instantiate,invokeWasm,run,transition} from "./runtime.js"

const request = id => ({kind:"sync",method:"PUT",path:"/v1/documents/"+id,scope:["sync"]})
const body = text => ({text,saved_at:1,device:"mac",base:0})
const written = {results:[{version:1}]}

it("keeps interleaved continuations and D1 binds separate",async()=>{
  let release
  const wait=new Promise(resolve=>{release=resolve})
  const order=[]
  const host=id=>async(op,data)=>{
    if(op==="json") {
      if(id==="slow") await wait
      return body(id)
    }
    if(op==="sql") {
      expect(data[1]).toEqual([id,id,1,"mac",0])
      order.push(id)
      return written
    }
    return data
  }
  const slow=run(wasm,request("slow"),host("slow"))
  const fast=await run(wasm,request("fast"),host("fast"))
  release()
  expect(await slow).toEqual(fast)
  expect(order).toEqual(["fast","slow"])
})
it("recovers after a Blood trap on the second turn",async()=>{
  let calls=0
  const advance=(mod,state)=>{
    if(++calls===2) {
      const e=instantiate(mod).exports
      e.__wasm_call_ctors()
      // A null pointer with a nonempty input violates Blood's slice ABI.
      e.ink_step(0,1,0,0)
    }
    return transition(mod,state)
  }
  const host=(op,data)=>op==="json"?body("secret"):op==="sql"?written:data
  await expect(run(wasm,request("before"),host,undefined,advance)).rejects.toThrow(WebAssembly.RuntimeError)
  expect((await run(wasm,request("after"),host))[1]).toBe('{"version":1}')
})
it("discards a disconnected request while a binding is pending",async()=>{
  const controller=new AbortController()
  const commands=[]
  let resolve
  const pending=run(wasm,request("aborted"),op=>{
    commands.push(op)
    return new Promise(done=>{resolve=done})
  },controller.signal)
  controller.abort(new Error("disconnected"))
  await expect(pending).rejects.toThrow("disconnected")
  resolve(body("late"))
  expect(commands).toEqual(["json"])
})

it("keeps the daily KV purge separate from both half-hour polls",()=>{
  expect(transition(wasm,{kind:"cron",cron:"17 9 * * *"})).toEqual(["purge","",null])
  expect(transition(wasm,{kind:"cron",cron:"*/30 * * * *"})).toEqual(["schedule","",["poll","feeds"]])
})

it("verifies and stages approved mail, and skips duplicates for the same sender",async()=>{
  let existing=false
  const ops=[]
  const request={kind:"mail",to:"read+notes@tobygodat.com",from:"sender@shore.example",size:100,now:100,messageId:"<first>"}
  const host=(op,data)=>{
    ops.push(op)
    if(op==="hash") return data.startsWith("newsletter:")?"b".repeat(64):"a".repeat(64)
    if(op==="mime") return {from:{name:"Sender",address:"sender@shore.example"},subject:"A & B",text:"first\n\nsecond",published:"2026-12-01T00:00:00Z",headers:[{key:"from",value:"Sender <sender@shore.example>"}]}
    if(op==="parse") return true
    if(op==="store") {
      expect(data[0]).toEqual("incoming/"+"b".repeat(64))
      expect(data[1]).toContain("<p>first</p>\n<p>second</p>")
      expect(data[1]).toContain("<title>A &amp; B</title>")
      return
    }
    if(op==="batch") {
      expect(data[1][1][5]).toBe("newsletter:"+"a".repeat(64))
      existing=true
      return [{meta:{changes:0}},{meta:{changes:1}}]
    }
    if(op==="sql") {
      if(data[0].includes("newsletter_senders")) return {results:[{verified:1,state:"approved"}]}
      if(data[0].startsWith("SELECT")) return {results:existing?[{state:"waiting"}]:[]}
      if(data[0].startsWith("UPDATE incoming")) {
        expect(data[0]).toContain("AND state = 'failed'")
        return {meta:{changes:1}}
      }
      return {results:[]}
    }
    throw Error(op)
  }
  await run(wasm,request,host)
  expect(ops).toContain("store")
  ops.length=0
  await run(wasm,request,host)
  expect(ops).not.toContain("store")
  expect(ops).not.toContain("batch")
})

it("rejects private redirects before the second fetch",async()=>{
  const seen=[]
  const host=(op,data)=>{
    if(op==="url") {
      const {href,protocol,hostname}=new URL(...data)
      return {href,protocol,hostname}
    }
    if(op==="fetch") {
      seen.push(data[0])
      return {status:302,headers:{location:"http://0x7f000001/admin"}}
    }
    if(op!=="cancel") throw Error(op)
  }
  const result=await run(wasm,{kind:"public",raw:"https://example.com",accept:"text/html"},host)
  expect(result.code).toBe(400)
  expect(seen).toEqual(["https://example.com/"])
})

it("lists only the imports still waiting, and every book",()=>{
  const [op,,statements]=transition(wasm,{kind:"sync",method:"GET",path:"/v1/library",scope:["sync"]})
  expect(op).toBe("batch")
  const [books,inbox,incoming]=statements.map(([sql])=>sql)
  expect(books).not.toContain("WHERE")
  expect(inbox).toContain("FROM inbox WHERE state = 'waiting'")
  expect(incoming).toContain("FROM incoming WHERE state = 'waiting'")
})

it("only validates IDs after matching a sync route",()=>{
  for(const path of ["/v1/books/bad/unknown","/v1/books/bad","/v1/incoming/bad","/v1/books/bad/images/"]) {
    const [op,,[status]]=transition(wasm,{...request("x"),method:"GET",path})
    expect(op).toBe("response")
    expect(status).toBe(404)
  }
})

it("decodes CJK mail charsets, encoded words, split sequences, and full HTML5 entities via synchronous Wasm import",()=>{
  const enc = new TextEncoder()
  // ISO-2022-JP Subject & From: "日本語" = 1B 24 42 46 7C 4B 5C 38 6C 1B 28 42 -> base64 "GyRCRnxLXDhsGyhC"
  // Shift_JIS body split across QP soft line break: 0x83 0x6E = "ハ", plus invalid trailing 0x83
  const sjisMail = enc.encode([
    "From: =?ISO-2022-JP?B?GyRCRnxLXDhsGyhC?= <news@tokyo.example>",
    "Subject: =?ISO-2022-JP?B?GyRCRnxLXDhsGyhC?=",
    "Content-Type: text/plain; charset=Shift_JIS",
    "Content-Transfer-Encoding: quoted-printable",
    "",
    "=83=",
    "=6E =83",
  ].join("\r\n"))
  const parsedSjis = invokeWasm(wasm, "ink_mail", sjisMail)
  expect(parsedSjis.subject).toBe("日本語")
  expect(parsedSjis.from).toEqual({ name: "日本語", address: "news@tokyo.example", group: null })
  expect(parsedSjis.text).toBe("ハ \uFFFD\n")

  // EUC-JP, GBK, GB18030, Big5, EUC-KR multipart/mixed + HTML named entities in html->text conversion
  const eucJpBytes = new Uint8Array([0xa1, 0xd8, 0xc0, 0xa4, 0xb3, 0xa6, 0xbf, 0xcd, 0xb8, 0xa2, 0xc0, 0xeb, 0xb8, 0xc0, 0xa1, 0xd9]) // 『世界人権宣言』
  const gbkBytes = new Uint8Array([0xd6, 0xd0, 0xce, 0xc4]) // 中文
  const big5Bytes = new Uint8Array([0xa4, 0xa4, 0xa4, 0xe5]) // 中文
  const eucKrBytes = new Uint8Array([0xc7, 0xd1, 0xb1, 0xdb]) // 한글
  const gb18030Bytes = new Uint8Array([0x81, 0x30, 0x81, 0x30]) // 4-byte GB18030 (U+0080)
  const b64 = u8 => btoa(String.fromCharCode(...u8))

  const cjkMulti = enc.encode([
    "Subject: CJK + Entities",
    'Content-Type: multipart/mixed; boundary="b"',
    "",
    "--b",
    "Content-Type: text/plain; charset=euc-jp",
    "Content-Transfer-Encoding: base64",
    "",
    b64(eucJpBytes),
    "--b",
    "Content-Type: text/plain; charset=gbk",
    "Content-Transfer-Encoding: base64",
    "",
    b64(gbkBytes),
    "--b",
    "Content-Type: text/plain; charset=big5",
    "Content-Transfer-Encoding: base64",
    "",
    b64(big5Bytes),
    "--b",
    "Content-Type: text/plain; charset=euc-kr",
    "Content-Transfer-Encoding: base64",
    "",
    b64(eucKrBytes),
    "--b",
    "Content-Type: text/plain; charset=gb18030",
    "Content-Transfer-Encoding: base64",
    "",
    b64(gb18030Bytes),
    "--b",
    "Content-Type: text/html; charset=utf-8",
    "",
    "<p>&ldquo;Hello&rdquo; &alpha; &hearts; &frac12; &NotEqualTilde; &copy &#146;</p>",
    "--b--",
    "",
  ].join("\r\n"))
  const parsedMulti = invokeWasm(wasm, "ink_mail", cjkMulti)
  expect(parsedMulti.text).toContain("『世界人権宣言』")
  expect(parsedMulti.text).toContain("中文")
  expect(parsedMulti.text).toContain("한글")
  expect(parsedMulti.text).toContain("\u0080")
  expect(parsedMulti.text).toContain("“Hello” α ♥ ½ ≂̸ © ’")
})

it("decodes CJK RSS feeds through ink_feed via XML encoding and HTTP charset hints",()=>{
  const enc = new TextEncoder()
  const pack = (url, charset, raw) => {
    const u = enc.encode(url), c = enc.encode(charset)
    const out = new Uint8Array(8 + u.length + c.length + raw.length)
    const dv = new DataView(out.buffer)
    dv.setUint32(0, u.length, true)
    dv.setUint32(4, c.length, true)
    out.set(u, 8); out.set(c, 8 + u.length); out.set(raw, 8 + u.length + c.length)
    return out
  }
  const head = enc.encode('<?xml version="1.0" encoding="Shift_JIS"?><rss><channel><title>')
  const jp = new Uint8Array([0x93, 0xfa, 0x96, 0x7b, 0x8c, 0xea]) // 日本語 in Shift_JIS
  const tail = enc.encode("</title><item><title>Post</title></item></channel></rss>")
  const raw = new Uint8Array(head.length + jp.length + tail.length)
  raw.set(head, 0); raw.set(jp, head.length); raw.set(tail, head.length + jp.length)

  const feed = invokeWasm(wasm, "ink_feed", pack("https://jp.example/rss.xml", "", raw))
  expect(feed.title).toBe("日本語")
  expect(feed.items).toHaveLength(1)

  // EUC-JP RSS feed without <?xml encoding?>, using HTTP Content-Type charset hint
  const eucHead = enc.encode("<rss><channel><title>")
  const eucTitle = new Uint8Array([0xc6, 0xfc, 0xcb, 0xdc, 0xb8, 0xec]) // 日本語 in EUC-JP
  const eucRaw = new Uint8Array(eucHead.length + eucTitle.length + tail.length)
  eucRaw.set(eucHead, 0); eucRaw.set(eucTitle, eucHead.length); eucRaw.set(tail, eucHead.length + eucTitle.length)
  const eucFeed = invokeWasm(wasm, "ink_feed", pack("https://jp.example/euc.xml", "euc-jp", eucRaw))
  expect(eucFeed.title).toBe("日本語")
  expect(eucFeed.items).toHaveLength(1)
})
