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
