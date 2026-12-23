#!/bin/sh
set -eu
cd "$(dirname "$0")"
export PATH="$HOME/.blood/bin:/opt/homebrew/opt/rustup/bin:$PATH"

mkdir -p target/runner/host target/runner/sync
cp ../../host/package.blood ../../host/host.blood target/runner/host/
cp ../../sync/contracts.blood \
   ../../sync/transport.blood \
   ../../sync/api.blood \
   ../../sync/account.blood \
   ../../sync/documents.blood \
   ../../sync/artwork.blood \
   ../../sync/library.blood \
   ../../sync/fake.blood \
   ../../sync/sync.blood \
   ../../sync/client.blood \
   driver.blood \
   target/runner/sync/
cat > target/runner/sync/package.blood <<'EOF'
Package { name: "sync", version: "0.1.0", entry: "sync.compare_main", deps: [Dep { name: "host" }] }
EOF
cat > target/runner/workspace.blood <<'EOF'
Workspace { members: ["host", "sync"] }
EOF

(cd target/runner && blood build sync.compare_main -o ../sync-driver)
cargo build --release -q -j 2
