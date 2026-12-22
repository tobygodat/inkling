import wasm from "./worker.wasm"
import {run, transition} from "./runtime.js"
import {OAuthAuthorizationServer, OAuthResourceServer, insufficientScope, authorizationErrorRedirect, AuthorizationError, CimdFetchError} from "@cloudflare/workers-oauth-provider"

const encoder = new TextEncoder()
const b64 = bytes => btoa(String.fromCharCode(...new Uint8Array(bytes)))
const url64 = bytes => b64(bytes).replaceAll("+","-").replaceAll("/","_").replace(/=+$/,"")
const random = () => url64(crypto.getRandomValues(new Uint8Array(32)))
const digest = text => crypto.subtle.digest("SHA-256",encoder.encode(text))
const hex = bytes => [...new Uint8Array(bytes)].map(b=>b.toString(16).padStart(2,"0")).join("")
export const sha256Hex = async text => hex(await digest(text))
const decode = token => JSON.parse(atob(token.split(".")[1].replaceAll("-","+").replaceAll("_","/")))

let cached
function servers(env) {
  const url = env.PUBLIC_URL
  if(cached?.url===url) return cached
  const resources = {mcp:url+"/mcp",sync:url+"/v1"}
  const auth = new OAuthAuthorizationServer({
    issuer:url,resources:Object.values(resources),defaultResource:resources.mcp,
    scopesSupported:["library:read","draft:read","sync","offline_access"],
    clientRegistrationEndpoint:"/oauth/register",clientIdMetadataDocumentEnabled:true,
    allowPrivateUseRedirectUris:true,refreshTokenIdleTTL:60*24*60*60
  })
  const resource = (kind,resource_name,scope) => new OAuthResourceServer({
    resourceMetadata:{resource:resources[kind],authorization_servers:[url],resource_name},
    requiredScopes:[scope],
    validateToken:e=>(r,t)=>auth.validateToken(r,t,e),
    handler:{fetch:(req,e,ctx)=>dispatch(kind,e,req,ctx)}
  })
  cached={url,auth,mcp:resource("mcp","Inkling","library:read"),sync:resource("sync","Inkling sync","sync")}
  return cached
}
export function checkIdToken(config,token,nonce,now=Math.floor(Date.now()/1000)) {
  const [,email]=transition(wasm,{kind:"claims",claims:decode(token),nonce,now:now*1000,client:config.GOOGLE_CLIENT_ID})
  if(!email) throw Error("Invalid claims")
  return email
}
export const authorizeUrl = (env,uri,state,verifier,nonce) => dispatch("google",env,null,null,{google:{uri,state,verifier,nonce}})
const statement = (env,[text,args]) => args.length ? env.DB.prepare(text).bind(...args) : env.DB.prepare(text)
async function dispatch(kind,env,req,ctx,extra={}) {
  const url = req && new URL(req.url)
  const state={kind,path:url?.pathname,method:req?.method,query:url && Object.fromEntries(url.searchParams),
    origin:env.PUBLIC_URL,owner:env.OWNER_EMAIL,client:env.GOOGLE_CLIENT_ID,secret:env.GOOGLE_CLIENT_SECRET,
    scope:ctx?.auth?.scope,now:Date.now(),iso:new Date().toISOString(),jitter:Math.floor(Math.random()*1000),length:Number(req?.headers.get("content-length")),
    authorization:req?.headers.get("authorization"),hasBody:!!req?.body,type:req?.headers.get("content-type"),...extra}
  let headers=new Headers(), approved, resumed, buffer, stream
  const api=()=>servers(env).auth.getOAuthApi(env)
  async function host(op,data) {
    switch(op) {
      case "parse": {
        const value=transition(wasm,{kind:"parser",input:data})
        if(Array.isArray(value)) throw Error("Parser unavailable")
        return value
      }
      case "reject": return extra.message.setReject(data)
      case "purge": return ctx.waitUntil(servers(env).auth.purgeExpiredData(env))
      case "schedule": for(const task of data) ctx.waitUntil(dispatch(task,env)); return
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
        return {status:res.status,headers:Object.fromEntries(res.headers),bytes:Number(res.headers.get("content-length")??NaN)}
      }
      case "read": {
        if(!stream) return ""
        const reader=stream.getReader()
        const decoder=new TextDecoder()
        let total=0,text=""
        try {
          while(total<=data) {
            const {done,value}=await reader.read()
            if(done) return text+decoder.decode()
            total+=value.length
            if(total<=data) text+=decoder.decode(value,{stream:true})
          }
          await reader.cancel()
          return null
        } finally { reader.releaseLock() }
      }
      case "child": return dispatch(data[0],env,req,ctx,data[1])
      case "attempt": return dispatch(data[0],env,req,ctx,data[1]).catch(()=>null)
      case "sequence":
        for(const item of data[2]) await dispatch(data[0],env,req,ctx,{...data[1],item})
        return data[3]
      case "hashes": return Promise.all(data.map(sha256Hex))
      case "status": return (await fetch(data[0],{headers:data[1]})).status
      case "send": return fetch(data[0],{method:"POST",headers:data[1],body:JSON.stringify(data[2])}).then(r=>r.ok,()=>false)
      case "times": return data.map(x=>Date.parse(x))
      case "lists": return Promise.all(data.map(async ([url,query,headers])=>{
        const response=await fetch(url+"?"+new URLSearchParams(query),{headers})
        return response.ok ? response.json() : null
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
      case "equal": {
        const [name,given]=data
        if(!given || !env[name]) return false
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
        const form=await req.formData()
        return {...Object.fromEntries(form),scope:form.getAll("scope")}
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
        const res=await fetch(data[0],{method:"POST",headers:{"content-type":"application/x-www-form-urlencoded"},body:new URLSearchParams(data[1])})
        if(!res.ok) throw Error("exchange failed")
        return res.json()
      }
      case "decode": return decode(data)
      case "denied": headers.set("location",authorizationErrorRedirect(resumed.request,"access_denied")); return new Response(null,{status:302,headers})
      case "complete": return (await api().completeAuthorization({...data,request:resumed.request,scope:resumed.request.scope})).redirectTo
      case "json": return req.json().catch(()=>undefined)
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
  async email(message,env,ctx) {
    ctx.waitUntil(dispatch("mail",env,null,ctx,{message,to:message.to,size:message.rawSize,messageId:message.headers.get("message-id"),configured:env.NEWSLETTER_ADDRESS??"read@tobygodat.com"}))
  },
  async fetch(req,env,ctx) {
    try { return await dispatch("request",env,req,ctx) }
    catch(e) { console.error(e); return dispatch("error",env) }
  }
}
export const pushHighlightsToReadwise=(env,token)=>dispatch("push",env,null,null,{token})
export const poll=env=>dispatch("poll",env)
export const pollFeeds=env=>dispatch("feeds",env)
export const matchesNewsletterAddress=(to,configured)=>transition(wasm,{kind:"matches",to,configured})[1]
