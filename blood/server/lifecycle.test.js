import {expect,it} from "vitest"
import wasm from "./worker.wasm"
import {run,transition} from "./runtime.js"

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
      const e=new WebAssembly.Instance(mod).exports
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

it("stages parsed mail and skips duplicate envelopes before reading MIME",async()=>{
  let existing=false
  const ops=[]
  const request={kind:"mail",to:"read+notes@tobygodat.com",size:100,now:100,messageId:"<first>"}
  const host=(op,data)=>{
    ops.push(op)
    if(op==="hash") return data.startsWith("newsletter:")?"b".repeat(64):"a".repeat(64)
    if(op==="mime") return {from:{name:"Sender"},subject:"A & B",text:"first\n\nsecond",published:"2026-12-01T00:00:00Z"}
    if(op==="store") {
      expect(data[0]).toEqual("incoming/"+"b".repeat(64))
      expect(data[1]).toContain("<p>first</p>\n<p>second</p>")
      expect(data[1]).toContain("<title>A &amp; B</title>")
      return
    }
    if(op==="sql") {
      if(data[0].startsWith("SELECT")) return {results:existing?[{state:"waiting"}]:[]}
      expect(data[1][6]).toBe("newsletter:"+"a".repeat(64))
      existing=true
      return {results:[]}
    }
    throw Error(op)
  }
  await run(wasm,request,host)
  expect(ops).toContain("store")
  ops.length=0
  await run(wasm,request,host)
  expect(ops).toEqual(["hash","sql"])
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

it("only validates IDs after matching a sync route",()=>{
  for(const path of ["/v1/books/bad/unknown","/v1/books/bad","/v1/incoming/bad","/v1/books/bad/images/"]) {
    const [op,,[status]]=transition(wasm,{...request("x"),method:"GET",path})
    expect(op).toBe("response")
    expect(status).toBe(404)
  }
})
