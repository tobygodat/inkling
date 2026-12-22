# Inkling Worker

Run from this directory with Blood 0.0.19 on the PATH. The local Wrangler
configuration contains only test binding IDs. No deployment command is included.

```sh
export PATH="$HOME/.blood/bin:$PATH"
bun install --frozen-lockfile
bun run check
bun run lint
bun run test
node ../compare/server/cpu.mjs
```

The build uses the sibling `blood/feeds` package when available. For separate
checkouts set `INKLING_FEEDS` to its absolute path. The build copies Blood
sources to a temporary workspace here, links the XML and raw MIME adapters
and deletes that workspace. Without those sources the standalone fixture
adapter refuses parsing. The three feed journeys and newsletter delivery then
fail. The suite always runs the unchanged reference tests, with direct helper
imports resolved to this Worker. The differential driver imports the reference
TypeScript explicitly. Only tests need Zod and PostalMime.

## Request lifecycle

The runtime calls `ink_step` with a JSON envelope holding the request, phase,
prior binding results and optional Blood continuation data. It receives
`[operation, nextPhase, arguments, optionalMemo]`. The operation name selects
a binding. An empty phase ends the machine. Nested machines have independent
envelopes. SQL text and bindings are separate throughout.

A fresh instance executes each synchronous turn. The input and output buffers
are freed in finally blocks, and no Wasm pointer crosses an await. A trap
discards that instance. Disconnects stop further commands, including after
late completion of an already issued operation. A binding may still finish
a write already in flight. File and build streams stay in the host. Raw MIME
goes directly to the parser export without UTF-8 conversion.

The CPU driver measures local Node process CPU for warmed Wasm and command
serialization with in-memory binding results. It excludes OAuth provider
work, network and storage, and cannot establish the Cloudflare CPU limit for
every request. The Vitest journeys use local workerd, D1, KV and R2.
