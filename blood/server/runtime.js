// One instance per synchronous turn. No Wasm reference survives an await, even
// when a stream disconnects or an import throws. A trapped heap is discarded.
const encoder = new TextEncoder()
const decoder = new TextDecoder()
export function transition(module, state) {
  const e = new WebAssembly.Instance(module).exports
  e.__wasm_call_ctors()
  const bytes = encoder.encode(JSON.stringify(state))
  const input = e.blood_alloc(bytes.length,16)
  if (!input) throw Error("input allocation")
  try {
    new Uint8Array(e.memory.buffer,input,bytes.length).set(bytes)
    for (let size = 8192; size <= 64*1024*1024;) {
      const out = e.blood_alloc(size,16)
      if (!out) throw Error("output allocation")
      const capacity = size
      try {
        const n = Number(e.ink_step(input,bytes.length,out,size))
        if (n <= size) return JSON.parse(decoder.decode(new Uint8Array(e.memory.buffer,out,n)))
        size = n
      } finally { e.blood_free(out,capacity) }
    }
    throw Error("command too large")
  } finally { e.blood_free(input,bytes.length) }
}

export async function run(module, initial, host, signal) {
  const state = {...initial}
  try {
    for (let i=0;i<10000;i++) {
      signal?.throwIfAborted()
      const [op,next,data,memo] = transition(module,state)
      if(op==="return") return next
      if(!next) return host(op,data)
      const result = await host(op,data)
      state.phase=next
      if(memo) state.memo=memo
      if(result!==undefined) state[next]=result
    }
    throw Error("command limit")
  } finally {
    for(const key of Object.keys(state)) delete state[key]
  }
}
