// Run from blood/server with vitest. Direct imports intentionally bypass
// the ../src/* aliases used by the unchanged Worker journeys.
import {it,expect} from "vitest"
import {canonicalUrl,requirePublicUrl} from "../../../server/src/fetch"
import {checkIdToken} from "../../../server/src/google"
import {matchesNewsletterAddress} from "../../../server/src/newsletter"
import wasm from "../../server/worker.wasm"
import {transition} from "../../server/runtime.js"
import {checkIdToken as checkBlood,matchesNewsletterAddress as matchesBlood} from "../../server/worker.js"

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
  const urls=["http://[::1]","http://[fd00::1]","https://fda.gov","https://a.internal","http://localhost","file:///tmp/x","http://0x7f000001","http://127.1","http://[::ffff:127.0.0.1]","bad URL","http://a.local"]
  for(let i=0;i<256;i++) urls.push("http://"+[172,100,10,192,169,127,0,8][random(8)]+"."+random(256)+"."+random(256)+".1/path#fragment")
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
  console.log({cases,mismatches:errors.length})
  expect(errors).toEqual([])
})
