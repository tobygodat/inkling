// One instance per synchronous turn. No Wasm reference survives an await, even
// when a stream disconnects or an import throws. A trapped heap is discarded.
const encoder = new TextEncoder()
const decoder = new TextDecoder()
const charsetDecoders = new Map()

function getCharsetDecoder(label) {
  let td = charsetDecoders.get(label)
  if (td === undefined) {
    try { td = new TextDecoder(label, { fatal: false }) } catch { td = null }
    if (charsetDecoders.size >= 32) charsetDecoders.clear()
    charsetDecoders.set(label, td)
  }
  return td
}

export function instantiate(module) {
  let inst
  const imports = {
    env: {
      ink_decode_charset(lp, ll, bp, bl, op, oc) {
        const mem = new Uint8Array(inst.exports.memory.buffer)
        const label = decoder.decode(mem.subarray(lp >>> 0, (lp >>> 0) + (ll >>> 0)))
        const td = getCharsetDecoder(label)
        if (!td) return -1
        const utf8 = encoder.encode(td.decode(mem.subarray(bp >>> 0, (bp >>> 0) + (bl >>> 0))))
        if (utf8.length <= (oc >>> 0)) mem.set(utf8, op >>> 0)
        return utf8.length
      }
    }
  }
  inst = new WebAssembly.Instance(module, imports)
  return inst
}

export function transition(module, state) {
  return invokeWasm(module,"ink_step",encoder.encode(JSON.stringify(state)))
}

export function invokeWasm(module,entry,bytes) {
  const e = instantiate(module).exports
  e.__wasm_call_ctors()
  if(!e[entry]) throw Error("Parser unavailable")
  const input = e.blood_alloc(bytes.length,16)
  if (!input) throw Error("input allocation")
  try {
    new Uint8Array(e.memory.buffer,input,bytes.length).set(bytes)
    for (let size = Math.max(8192,bytes.length+512); size <= 64*1024*1024;) {
      const out = e.blood_alloc(size,16)
      if (!out) throw Error("output allocation")
      const capacity = size
      try {
        const n = Number(e[entry](input,bytes.length,out,size))
        if(!n) throw Error("Invalid parser input")
        if (n <= size) return JSON.parse(decoder.decode(new Uint8Array(e.memory.buffer,out,n)))
        size = n
      } finally { e.blood_free(out,capacity) }
    }
    throw Error("command too large")
  } finally { e.blood_free(input,bytes.length) }
}

// D1 cannot cancel an in-flight statement. Stop resuming the machine and
// detach the listener even if the host operation never resolves.
async function invoke(host, op, data, signal) {
  if (!signal) return host(op,data)
  let abort
  const cancelled = new Promise((_, reject) => {
    abort = () => reject(signal.reason)
    signal.addEventListener("abort", abort, {once:true})
  })
  try { return await Promise.race([host(op,data), cancelled]) }
  finally { signal.removeEventListener("abort",abort) }
}

export async function run(module, initial, host, signal, advance=transition) {
  const state = {...initial}
  try {
    for (let i=0;i<10000;i++) {
      signal?.throwIfAborted()
      const [op,next,data,memo] = advance(module,state)
      if(op==="return") return next
      if(!next) return invoke(host,op,data,signal)
      const result = await invoke(host,op,data,signal)
      state.phase=next
      if(memo) state.memo=memo
      if(result!==undefined) state[next]=result
    }
    throw Error("command limit")
  } finally {
    for(const key of Object.keys(state)) delete state[key]
  }
}
