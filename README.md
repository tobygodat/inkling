# Inkling

A minimal writing and reading app for Mac and iPhone over a shared Rust core (`core/`, `books/`, `mcp/`, `sync/`, `ffi/`), a native SwiftUI app (`apple/`), and an optional single-owner Cloudflare Worker (`server/`).

[iPhone reading, sharing and signing](apple/README.md)

## Check

```sh
export PATH=/opt/homebrew/opt/rustup/bin:$PATH
books/fetch-fixtures.sh && cargo test --workspace && cargo clippy --workspace --all-targets --all-features -- -D warnings
cd server && bun install && bun run lint && bun run check && bun run test
```

## Install on the Mac

```sh
apple/install.sh
```
