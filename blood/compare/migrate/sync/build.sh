#!/bin/sh
# Builds both clients: target/release/swift-client from ffi/src, and target/blood-client from blood/sync.
set -eu
cd "$(dirname "$0")"
export PATH="$HOME/.blood/bin:/opt/homebrew/opt/rustup/bin:$PATH"
ROOT="$(cd ../../../.. && pwd)"

# The app's own ffi crate, without narration's native libraries, and with a way to a test server.
rm -rf target/ffi target/runner
mkdir -p target/ffi target/runner/migrate_sync target/runner/importing
cp -R "$ROOT/ffi/src" target/ffi/src
sed -e '/^#\[cfg(target_vendor = "apple")\]$/d' -e '/^mod kokoro;$/d' "$ROOT/ffi/src/lib.rs" > target/ffi/src/lib.rs
cat >> target/ffi/src/sync.rs <<'END'

impl SyncClient {
    pub fn open_with(data: String, kind: String, server: String, transport: Arc<dyn Transport>, keys: Box<dyn KeyStore>) -> Arc<SyncClient> {
        let paths = Paths { dir: data.into() };
        let state = sync::load_state(&paths, &kind);
        Arc::new(SyncClient { paths, transport, server, keys, state: Mutex::new(state), settled: Mutex::default(), headless: false })
    }
}
END
cat > target/ffi/Cargo.toml <<END
[package]
name = "inkling-ffi"
version = "0.1.0"
edition = "2024"
[dependencies]
inkling-books = { path = "$ROOT/books" }
inkling-core = { path = "$ROOT/core" }
inkling-sync = { path = "$ROOT/sync" }
uniffi = "0.33"
END
cargo build --release -q

for pkg in host core books html sync; do
    mkdir -p "target/runner/$pkg"
    cp "$ROOT/blood/$pkg"/*.blood "target/runner/$pkg/"
done
cp "$ROOT/blood/importing/article.blood" target/runner/importing/
cp "$ROOT/blood/package.lock" target/runner/
cp client.blood target/runner/migrate_sync/
cat > target/runner/importing/package.blood <<'END'
Package { name: "importing", version: "0.1.0", deps: [Dep { name: "host" }, Dep { name: "books" }, Dep { name: "html" }] }
END
cat > target/runner/migrate_sync/package.blood <<'END'
Package {
    name: "migrate_sync"
    version: "0.1.0"
    entry: "migrate_sync.main"
    deps: [Dep { name: "host" }, Dep { name: "core" }, Dep { name: "books" }, Dep { name: "importing" }, Dep { name: "sync" }]
}
END
sed 's/members: \[.*\]/members: ["host", "core", "books", "html", "importing", "sync", "migrate_sync"]/' "$ROOT/blood/workspace.blood" > target/runner/workspace.blood
(cd target/runner && blood build migrate_sync.main -o ../blood-client)
