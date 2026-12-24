// Local CPU, excluding the network, OAuth provider and Cloudflare storage.
import {readFileSync} from "node:fs"
import {gzipSync} from "node:zlib"
import {run} from "../../server/runtime.js"
const bytes=readFileSync(new URL("../../server/worker.wasm",import.meta.url))
const wasm=new WebAssembly.Module(bytes)
console.log({wasm:bytes.length,gzip:gzipSync(bytes).length})
const sync={kind:"sync",scope:["sync"],method:"GET",path:"/v1/library"}
const mcp={kind:"mcp",scope:["library:read"],method:"POST",path:"/mcp"}
const row={id:"a".repeat(64),title:"The Waves",author:"Virginia Woolf",format:"Epub",chapters:12,cover:null,added:1,chapter:1,fraction:0.5,position_at:1,source_url:null,inbox:0}
const json={id:1,method:"tools/list"}
async function measure(label,request,body,size=1,iterations=250){
  const batch=[{results:Array(size).fill(row)},{results:[]},{results:[]}]
  function host(op,data){
    switch(op){
      case "batch": return batch
      case "json": return body
      case "sql": return {results:[{version:1}]}
      case "response": if(data[0]!==200) throw Error(label); return data
      default: throw Error(op)
    }
  }
  for(let i=0;i<10;i++) await run(wasm,request,host)
  const start=process.cpuUsage()
  for(let i=0;i<iterations;i++) await run(wasm,request,host)
  const {user,system}=process.cpuUsage(start)
  console.log(label,iterations,((user+system)/iterations/1000).toFixed(3),"ms CPU/request")
}
await measure("GET /",{path:"/"})
await measure("MCP tools/list",mcp,json)
await measure("GET library, 100 books",sync,null,100,100)
for(const size of [1024,102400,1048576]){
  await measure("PUT document "+size,{...sync,path:"/v1/documents/draft",method:"PUT"},{text:"x".repeat(size),device:"mac",saved_at:1,base:0},1,size>1024?30:250)
}
