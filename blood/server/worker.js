import wasm from "./worker.wasm"
import {run, transition, invokeWasm} from "./runtime.js"
import {OAuthAuthorizationServer, OAuthResourceServer, insufficientScope, authorizationErrorRedirect, AuthorizationError, CimdFetchError} from "@cloudflare/workers-oauth-provider"

const encoder = new TextEncoder()
const b64 = bytes => btoa(String.fromCharCode(...new Uint8Array(bytes)))
const url64 = bytes => b64(bytes).replaceAll("+","-").replaceAll("/","_").replace(/=+$/,"")
const random = () => url64(crypto.getRandomValues(new Uint8Array(32)))
const digest = text => crypto.subtle.digest("SHA-256",encoder.encode(text))
const hex = bytes => [...new Uint8Array(bytes)].map(b=>b.toString(16).padStart(2,"0")).join("")
export const sha256Hex = async text => hex(await digest(text))
const decode = token => {
  if (typeof token !== "string") throw Error("Invalid ID token.")
  const part = token.split(".")[1]
  if (!part) throw Error("Invalid ID token.")
  try {
    return JSON.parse(atob(part.replaceAll("-","+").replaceAll("_","/")))
  } catch {
    throw Error("Invalid ID token.")
  }
}

// Cap untrusted JSON nesting iteratively so deeply nested extra fields never hit Wasm depth limits.
function capDepth(root, maxDepth = 16) {
  if (root === null || typeof root !== "object") return root
  const out = Array.isArray(root) ? [] : {}
  const stack = [[root, out, 0]]
  while (stack.length > 0) {
    const [src, dst, depth] = stack.pop()
    if (Array.isArray(src)) {
      for (let i = 0; i < src.length; i++) {
        const v = src[i]
        if (v !== null && typeof v === "object") {
          if (depth >= maxDepth) {
            dst[i] = null
          } else {
            const child = Array.isArray(v) ? [] : {}
            dst[i] = child
            stack.push([v, child, depth + 1])
          }
        } else {
          dst[i] = v
        }
      }
    } else {
      for (const k of Object.keys(src)) {
        const v = src[k]
        if (v !== null && typeof v === "object") {
          if (depth >= maxDepth) {
            dst[k] = null
          } else {
            const child = Array.isArray(v) ? [] : {}
            dst[k] = child
            stack.push([v, child, depth + 1])
          }
        } else {
          dst[k] = v
        }
      }
    }
  }
  return out
}

const READ_BYTES = 256 * 1024

async function readUpTo(body, limit) {
  if (!body) return new Uint8Array(0)
  let reader
  let byob = false
  try {
    reader = body.getReader({ mode: "byob" })
    byob = true
  } catch {
    reader = body.getReader()
  }
  const chunks = []
  let total = 0
  try {
    for (let done = false; !done; ) {
      const read = byob
        ? await reader.readAtLeast(READ_BYTES, new Uint8Array(READ_BYTES))
        : await reader.read()
      done = read.done
      if (!read.value) continue
      total += read.value.byteLength
      if (total > limit) {
        await reader.cancel()
        return null
      }
      chunks.push(read.value)
    }
    return concatBytes(chunks, total)
  } finally {
    reader.releaseLock()
  }
}

function firstValues(entries) {
  const out=Object.create(null)
  for(const [key,value] of entries) if(!(key in out)) out[key]=value
  return out
}

let cached
function servers(env) {
  const url = env.PUBLIC_URL
  if(cached?.url===url) return cached
  const [,options]=transition(wasm,{kind:"config",origin:url})
  const auth = new OAuthAuthorizationServer(options.auth)
  const resource = kind => new OAuthResourceServer({
    ...options[kind],
    validateToken:e=>(r,t)=>auth.validateToken(r,t,e),
    handler:{fetch:(req,e,ctx)=>dispatch(kind,e,req,ctx)}
  })
  cached={url,auth,mcp:resource("mcp"),sync:resource("sync")}
  return cached
}
export function checkIdToken(config,token,nonce,now=Math.floor(Date.now()/1000)) {
  const [,email]=transition(wasm,{kind:"claims",claims:decode(token),nonce,now:now*1000,client:config.GOOGLE_CLIENT_ID})
  if(!email) throw Error("Invalid claims")
  return email
}
export const authorizeUrl = (env,uri,state,verifier,nonce) => dispatch("google",env,null,null,{google:{uri,state,verifier,nonce}})
const statement = (env,[text,args]) => args.length ? env.DB.prepare(text).bind(...args) : env.DB.prepare(text)
function extractCharset(contentType) {
  if (!contentType) return ""
  const match = /;\s*charset\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s;]+))/i.exec(contentType)
  return (match?.[1] ?? match?.[2] ?? match?.[3] ?? "").trim()
}

function packFeedFrame(url, charset, rawBytes) {
  const u = encoder.encode(url)
  const c = encoder.encode(charset)
  const out = new Uint8Array(8 + u.length + c.length + rawBytes.length)
  const dv = new DataView(out.buffer)
  dv.setUint32(0, u.length, true)
  dv.setUint32(4, c.length, true)
  out.set(u, 8)
  out.set(c, 8 + u.length)
  out.set(rawBytes, 8 + u.length + c.length)
  return out
}

function concatBytes(chunks, total) {
  if (chunks.length === 1) return chunks[0]
  const out = new Uint8Array(total)
  let offset = 0
  for (const chunk of chunks) {
    out.set(chunk, offset)
    offset += chunk.length
  }
  return out
}

async function dispatch(kind,env,req,ctx,extra={}) {
  const url = req && new URL(req.url)
  const {message,_rawFeed,...fields}=extra
  const needsAuthHeader = kind === "request" && (url?.pathname === "/save" || url?.pathname === "/builds" || url?.pathname.startsWith("/builds/"))
  const state={kind,path:url?.pathname,method:req?.method,query:url && firstValues(url.searchParams),
    origin:env.PUBLIC_URL,owner:env.OWNER_EMAIL,client:env.GOOGLE_CLIENT_ID,hasSecret:Boolean(env.GOOGLE_CLIENT_SECRET),
    scope:ctx?.auth?.scope,now:Date.now(),iso:new Date(Date.now()).toISOString(),jitter:Math.floor(Math.random()*1000),length:Number(req?.headers.get("content-length")),
    authorization:needsAuthHeader ? req?.headers.get("authorization") : undefined,hasBody:!!req?.body,type:req?.headers.get("content-type"),...fields}
  let headers=new Headers(), approved, resumed, buffer, stream
  let rawFeed=_rawFeed ?? null
  const api=()=>servers(env).auth.getOAuthApi(env)
  async function host(op,data) {
    switch(op) {
      case "mime": {
        const bytes = await readUpTo(message.raw, 10 * 1024 * 1024)
        if (!bytes) throw Error("Newsletter exceeded 10 MB.")
        return invokeWasm(wasm,"ink_mail",bytes)
      }
      case "parse": {
        if (data[0]==="feed" && rawFeed && rawFeed.url===data[2]) {
          return invokeWasm(wasm,"ink_feed",packFeedFrame(data[2],rawFeed.charset,rawFeed.bytes))
        }
        if (data[0]==="verify") {
          return invokeWasm(wasm,"ink_verify",encoder.encode(JSON.stringify(data.slice(1))))
        }
        const value=transition(wasm,{kind:"parser",input:data})
        if(Array.isArray(value)) throw Error("Parser unavailable")
        return value
      }
      case "reject": return message.setReject(data)
      case "purge":
        ctx.waitUntil(servers(env).auth.purgeExpiredData(env).then(()=>undefined))
        ctx.waitUntil(dispatch("purge_letters",env))
        return
      case "schedule": {
        const first=dispatch(data[0],env)
        ctx.waitUntil(first)
        if(data.length>1) ctx.waitUntil(first.catch(()=>undefined).then(()=>dispatch(data[1],env)))
        return
      }
      case "hash": return sha256Hex(data)
      case "store": return env.FILES.put(data[0],encoder.encode(data[1]))
      case "url": {
        try {
          const {href,protocol,hostname}=new URL(...data)
          return {href,protocol,hostname}
        } catch { return null }
      }
      case "fetch": {
        const res=await fetch(...data)
        stream=res.body
        if (extra._rawFeed) {
          extra._rawFeed.url=data[0]
          extra._rawFeed.charset=extractCharset(res.headers.get("content-type"))
          extra._rawFeed.bytes=null
        }
        return {status:res.status,ok:res.ok,noBody:!res.body,headers:Object.fromEntries(res.headers),bytes:Number(res.headers.get("content-length")??NaN)}
      }
      case "read": {
        if(!stream) return ""
        const all=await readUpTo(stream,data)
        if(!all) return null
        if (extra._rawFeed) extra._rawFeed.bytes=all
        return new TextDecoder().decode(all)
      }
      case "child": {
        const slot={url:null,charset:"",bytes:null}
        const res=await dispatch(data[0],env,req,ctx,{...data[1],_rawFeed:data[0]==="public"?slot:undefined})
        if (data[0]==="public" && slot.bytes) rawFeed=slot
        return res
      }
      case "tryChild": {
        const slot={url:null,charset:"",bytes:null}
        try {
          const value=await dispatch(data[0],env,req,ctx,{...data[1],_rawFeed:data[0]==="public"?slot:undefined})
          if (data[0]==="public" && slot.bytes) rawFeed=slot
          return {ok:true,value}
        } catch (e) {
          return {ok:false,error:e instanceof Error ? e.message : String(e ?? "")}
        }
      }
      case "attempt": {
        const slot={url:null,charset:"",bytes:null}
        const res=await dispatch(data[0],env,req,ctx,{...data[1],_rawFeed:data[0]==="public"?slot:undefined}).catch(()=>null)
        if (data[0]==="public" && slot.bytes) rawFeed=slot
        return res
      }
      case "sequence":
        for(const item of data[2]) await dispatch(data[0],env,req,ctx,{...data[1],item})
        return data[3]
      case "hashes": return Promise.all(data.map(sha256Hex))
      case "status": return (await fetch(data[0],{headers:data[1]})).status
      case "send": return fetch(data[0],{method:"POST",headers:data[1],body:JSON.stringify(data[2])}).then(r=>r.ok,()=>false)
      case "times": return data.map(x=>Date.parse(x))
      case "lists": return Promise.all(data.map(async ([url,query,headers])=>{
        const response=await fetch(url+"?"+new URLSearchParams(query),{headers})
        return response.ok ? capDepth(await response.json()) : null
      }))
      case "download": {
        const res=await fetch(data)
        stream=res.body
        return {ok:res.ok && !!stream,status:res.status,bytes:Number(res.headers.get("content-length")??NaN)}
      }
      case "cancel": return stream?.cancel()
      case "storeStream": return env.FILES.put(data,stream).then(()=>true,()=>false)
      case "seal": case "open": {
        const bytes=x=>Uint8Array.from(atob(x),c=>c.charCodeAt(0))
        const raw=bytes(env.SECRET_KEY)
        if(raw.length!==32) throw Error("Invalid key size")
        const key=await crypto.subtle.importKey("raw",raw,"AES-GCM",false,["encrypt","decrypt"])
        if(op==="seal") {
          const iv=crypto.getRandomValues(new Uint8Array(data[0]))
          return [b64(iv),b64(await crypto.subtle.encrypt({name:"AES-GCM",iv},key,encoder.encode(data[1])))]
        }
        return new TextDecoder().decode(await crypto.subtle.decrypt({name:"AES-GCM",iv:bytes(data[0])},key,bytes(data[1])))
      }
      case "headers": for(const [k,v] of Object.entries(data)) headers.set(k,v); return
      case "error": throw Error(data)
      case "equal": {
        const [name,given]=data
        if(!env[name]) return false
        return crypto.subtle.timingSafeEqual(...await Promise.all([given,env[name]].map(digest)))
      }
      case "random": return hex(crypto.getRandomValues(new Uint8Array(data)))
      case "hmac": {
        const [info,message,sig]=data
        const raw=Uint8Array.from(atob(env.SECRET_KEY),x=>x.charCodeAt(0))
        const base=await crypto.subtle.importKey("raw",raw,"HKDF",false,["deriveKey"])
        const key=await crypto.subtle.deriveKey({name:"HKDF",hash:"SHA-256",salt:new Uint8Array(),info:encoder.encode(info)},base,{name:"HMAC",hash:"SHA-256",length:256},false,["sign","verify"])
        if(sig) return crypto.subtle.verify("HMAC",key,Uint8Array.fromHex(sig),encoder.encode(message))
        return hex(await crypto.subtle.sign("HMAC",key,encoder.encode(message)))
      }
      case "r2put": await env.BUILDS.put(data[0],req.body,data[1]); return
      case "r2list": return (await env.BUILDS.list(data)).objects
      case "r2delete": return env.BUILDS.delete(data)
      case "r2get": case "r2head": {
        const object=await env.BUILDS[op==="r2get"?"get":"head"](data)
        stream=object?.body
        return object?.customMetadata ?? null
      }
      case "format": return {encoded:encodeURIComponent(data[0]),date:new Date(data[1]*1000).toUTCString()}
      case "response": {
        const [status,body,h]=data
        for(const [k,v] of Object.entries(h)) headers.set(k,v)
        return new Response(body,{status,headers})
      }
      case "oauth": return servers(env)[data].fetch(req,env,ctx)
      case "insufficient": return insufficientScope(ctx.auth,data)
      case "consent": {
        const oauth=api()
        const request=await oauth.parseAuthRequest(req)
        const details=await oauth.describeConsent(request)
        const consent=await oauth.beginConsent(request)
        headers=consent.headers
        return {...details,handle:consent.handle}
      }
      case "form": {
        const limit=typeof data==="number" ? data : Infinity
        const declared=Number(req.headers.get("content-length") ?? 0)
        const body=declared>limit ? null : await readUpTo(req.body,limit)
        if(!body) return null
        const form=await new Response(body,{headers:{"content-type":req.headers.get("content-type") ?? ""}}).formData()
        return {...firstValues(form),scope:form.getAll("scope")}
      }
      case "deny": headers=(await api().denyConsent(req,data)).headers; return
      case "approve": approved=await api().approveConsent(req,data[0],{scope:data[1]}); return approved.request.scope
      case "upstream": {
        const google={verifier:random(),nonce:random()}
        const up=await api().beginUpstream({...approved.request,scope:data},{headers:approved.headers,data:google})
        headers=up.headers
        return {...google,state:up.state}
      }
      case "pkce": {
        const [base,params]=data
        params.code_challenge=url64(await digest(params.code_challenge))
        return base+"?"+new URLSearchParams(params)
      }
      case "finish": resumed=await api().finishUpstream(req); headers=resumed.headers; return resumed.data
      case "postForm": {
        const params = new URLSearchParams(data[1])
        if (env.GOOGLE_CLIENT_SECRET) params.set("client_secret", env.GOOGLE_CLIENT_SECRET)
        const res=await fetch(data[0],{method:"POST",headers:{"content-type":"application/x-www-form-urlencoded"},body:params})
        if(!res.ok) throw Error("exchange failed")
        return capDepth(await res.json())
      }
      case "decode": return decode(data)
      case "denied": return authorizationErrorRedirect(resumed.request,data)
      case "complete": return (await api().completeAuthorization({...data,request:resumed.request,scope:resumed.request.scope})).redirectTo
      case "json": return req.json().then(v=>capDepth(v),()=>undefined)
      case "sql": return statement(env,data).all()
      case "batch": return env.DB.batch(data.map(x=>statement(env,x)))
      case "buffer": buffer=await req.arrayBuffer(); return buffer.byteLength
      case "put": return env.FILES.put(data,buffer)
      case "delete": return env.FILES.delete(data)
      case "exists": {
        const file=await env.FILES.get(data,"stream")
        await file?.cancel()
        return !!file
      }
      case "get": stream=await env.FILES.get(data,"stream"); return !!stream
      case "stream": return new Response(stream,{headers:{...Object.fromEntries(headers),...data}})
      default: throw Error("Unknown command "+op)
    }
  }
  try { return await run(wasm,state,host,req?.signal) }
  catch(e) {
    if(e instanceof AuthorizationError || e instanceof CimdFetchError)
      return run(wasm,{...state,phase:"authError",authError:{cimd:e instanceof CimdFetchError,description:e.description,redirectTo:e.redirectTo}},host)
    throw e
  }
}
export default {
  async scheduled(controller,env,ctx) { await dispatch("cron",env,null,ctx,{cron:controller.cron}) },
  // Awaited, so a rejection or an error reaches the sender before Cloudflare says the mail arrived.
  async email(message,env) {
    await dispatch("mail",env,null,null,{message,to:message.to,size:message.rawSize,messageId:message.headers.get("message-id"),configured:env.NEWSLETTER_ADDRESS,from:message.from})
  },
  async fetch(req,env,ctx) {
    try { return await dispatch("request",env,req,ctx) }
    // A JSON parse error quotes the text it stopped at, which can be a reply from Google.
    catch(e) { console.error(e instanceof SyntaxError ? e.name : e); return dispatch("error",env,null,null,{failedPath:new URL(req.url).pathname}) }
  }
}
export const PURGE_CRON="17 9 * * *"
export const pushHighlightsToReadwise=(env,token)=>dispatch("push",env,null,null,{token})
export const poll=env=>dispatch("poll",env)
export const pollFeeds=env=>dispatch("feeds",env)
export const matchesNewsletterAddress=(to,configured)=>transition(wasm,{kind:"matches",to,configured})[1]
export const isVerified=(headers,address)=>invokeWasm(wasm,"ink_verify",encoder.encode(JSON.stringify([headers,address])))
export const hold=(env,sender,letter)=>dispatch("hold",env,null,null,{sender,letter})
export function requirePublicUrl(raw) {
  let parsed
  try { parsed=new URL(raw) } catch { throw Error("That isn’t a full web address.") }
  const [,err]=transition(wasm,{kind:"public_url",url:{href:parsed.href,protocol:parsed.protocol,hostname:parsed.hostname}})
  if(err) throw Error(err)
  return parsed
}
