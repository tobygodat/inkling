// Run from blood/server with vitest. Direct imports intentionally bypass
// the ../src/* aliases used by the unchanged Worker journeys.
import {it,expect} from "vitest"
import {canonicalUrl,requirePublicUrl} from "../../../server/src/fetch"
import {checkIdToken} from "../../../server/src/google"
import {isVerified as isVerifiedTs} from "../../../server/src/mail-proof"
import {matchesNewsletterAddress} from "../../../server/src/newsletter"
import wasm from "../../server/worker.wasm"
import {transition} from "../../server/runtime.js"
import {checkIdToken as checkBlood,isVerified as isVerifiedBlood,matchesNewsletterAddress as matchesBlood} from "../../server/worker.js"

it("compares URL, verified identity and mail policy against TypeScript",()=>{
  let seed=71
  function random(n) {
    seed=(Math.imul(seed,1664525)+1013904223)>>>0
    return seed%n
  }
  const errors=[]
  let cases=0
  const compare=(input,a,b)=>{cases++; if(a!==b) errors.push([input,a,b])}
  const attempt=f=>{try{return f()}catch{return null}}
  const urls=["http://[::1]","http://[fd00::1]","https://fda.gov","https://fcc.gov","https://232.example","http://198.20.0.1","http://198.18.0.1","http://192.0.0.1","http://224.0.0.1","http://localhost.","http://db.internal.","http://[febf::1]","http://[64:ff9b::7f00:1]","http://[2002:7f00:1::]","http://[2606:4700::1111]","https://a.internal","http://localhost","file:///tmp/x","http://0x7f000001","http://127.1","http://[::ffff:127.0.0.1]","bad URL","http://a.local"]
  for(let i=0;i<256;i++) urls.push("http://"+[172,100,10,192,169,127,0,8,198,224,240][random(11)]+"."+random(256)+"."+random(256)+".1/path#fragment")
  for(const raw of urls) {
    const expected=attempt(()=>canonicalUrl(requirePublicUrl(raw).toString()))
    const [, , [normalized]]=transition(wasm,{kind:"public",raw})
    const url=attempt(()=>{const {href,protocol,hostname}=new URL(normalized);return {href,protocol,hostname}})
    const [op,,data]=transition(wasm,{kind:"public",phase:"url",url,accept:"text/html"})
    compare(raw,expected,op==="fetch"?data[0]:null)
  }
  const config={GOOGLE_CLIENT_ID:"client"}
  for(let i=0;i<128;i++){
    const claims={iss:i&1?"accounts.google.com":"https://accounts.google.com",aud:i&2?"wrong":"client",exp:random(2000),nonce:i&4?"wrong":"abc",email:"TeSt@EXAMPLE.COM",email_verified:!(i&8)}
    const token="e30."+btoa(JSON.stringify(claims))+".sig"
    compare(i,attempt(()=>checkIdToken(config,token,"abc",1000)),attempt(()=>checkBlood(config,token,"abc",1000)))
    const to=(i&1?"READ":"other")+(i&2?"+"+random(100):"")+"@"+(i&4?"example.com":"example.org")
    compare(to,matchesNewsletterAddress(to,"read@example.com"),matchesBlood(to,"read@example.com"))
  }
  // Randomized and hostile Authentication-Results / From proof checks
  const hosts=["mx.cloudflare.net","MX.CLOUDFLARE.NET","mx.evil.example","mx.cloudflare.net (ok)","mx.cloudflare.net.evil"]
  const dmarcs=[
    "dmarc=pass header.from=shore.example",
    "DMARC = PASS header.from = SHORE.EXAMPLE",
    "dmarc=pass",
    "dmarc=fail header.from=shore.example",
    "dmarc=none",
    "dmarc=pass header.from=evil.example",
    "dmarc=pass header.from=shore.example header.from=evil.example",
    "dmarc=pass (comment; header.from=evil.example)",
    "spf=pass (x; dmarc=pass header.from=shore.example)",
    'spf=pass smtp.mailfrom="x; dmarc=pass"@evil.example',
    'spf=pass smtp.mailfrom="a\\"b; dmarc=pass"@evil.example',
    "dmarc=pass; dmarc=fail",
    "dmarc=pass (unclosed",
    "dmarc=pass) extra",
    "dmarcx=pass",
    "dmarc=passx",
  ]
  const froms=[
    "Ana <ana@shore.example>",
    "ANA@SHORE.EXAMPLE",
    "Eve <eve@evil.example>",
    "ana@shore.example, eve@evil.example",
    "ana: eve@evil.example;",
    "ana: ana@shore.example;",
    "group: ;",
    '"Quoted; Name" <ana@shore.example>',
    "=?UTF-8?Q?Ren=C3=A9?= <ana@shore.example>",
  ]
  for(let i=0;i<512;i++){
    const hdrs=[]
    if(i%5!==0) hdrs.push({key:"authentication-results",value:`${hosts[random(hosts.length)]}; spf=pass; ${dmarcs[random(dmarcs.length)]}`})
    if(i%7===0) hdrs.push({key:"authentication-results",value:`mx.cloudflare.net; dmarc=pass header.from=shore.example`})
    const fKey=i%11===0?" from ":"from"
    hdrs.push({key:fKey,value:froms[random(froms.length)]})
    if(i%13===0) hdrs.push({key:"from",value:froms[random(froms.length)]})
    compare(["verify",i,hdrs],isVerifiedTs(hdrs,"ana@shore.example"),isVerifiedBlood(hdrs,"ana@shore.example"))
  }
  console.log({cases,mismatches:errors.length})
  expect(errors).toEqual([])
})

import {serveSync} from "../../../server/src/sync"
import {Refused} from "../../../server/src/http"
import {run} from "../../server/runtime.js"

it("compares device validation, conflicts and writes against TypeScript",async()=>{
  const cases=[]
  const id="ab".repeat(32)
  for(let i=0;i<80;i++) {
    const valid={device:"phone",text:"Draft "+i,base:i%3,saved_at:i}
    const wrong=[-1,1.5,Number.MAX_SAFE_INTEGER+1,null,"",{},false][i%7]
    cases.push(["/v1/documents/"+(i%9===0?"..%2Fx":"draft"),{...valid,...(i%4?{}:{base:wrong})}])
    cases.push(["/v1/books/"+id+"/position",{chapter:i,fraction:i%3===0?wrong:0.2,at:i}])
    cases.push(["/v1/books/"+id+"/chapters/0",{title:"Chapter",text:i%2?wrong:"First page"}])
  }
  const errors=[]
  for(const [path,body] of cases) {
    const row={id:"draft",text:"Prior",saved_at:2,device:"mac",version:3,deleted:1}
    const calls=[]
    const query=(sql,args)=>{
      calls.push(args)
      if(sql.startsWith("SELECT")) return row
      if(sql.startsWith("INSERT INTO documents")) return {version:1}
      if(sql.startsWith("UPDATE documents")) return null
      return {meta:{changes:1}}
    }
    const DB={prepare:sql=>({bind:(...args)=>({first:()=>query(sql,args),run:()=>query(sql,args)})})}
    const req=new Request("http://localhost"+path,{method:"PUT",body:JSON.stringify(body)})
    const original=await serveSync(req,{DB},{auth:{scope:["sync"]}}).catch(e=>{
      if(e instanceof Refused) return Response.json({error:e.message},{status:e.status})
      throw e
    })
    const expected=[original.status,await original.text()]
    const actual=await run(wasm,{kind:"sync",scope:["sync"],method:"PUT",path},(op,data)=>{
      if(op==="json") return body
      if(op==="sql"){
        const v=query(...data)
        return v?.meta?v:{results:v?[v]:[]}
      }
      if(op==="response") return data.slice(0,2)
      throw Error(op)
    })
    if(JSON.stringify(expected)!==JSON.stringify(actual)) errors.push([path,body,expected,actual])
  }
  console.log({cases:cases.length,mismatches:errors.length})
  expect(errors.slice(0,3)).toEqual([])
})
