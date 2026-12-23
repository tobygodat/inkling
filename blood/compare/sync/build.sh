#!/bin/sh
set -eu
cd "$(dirname "$0")"
export PATH="$HOME/.blood/bin:$HOME/.cargo/bin:$PATH"
export CARGO_PROFILE_DEV_DEBUG="${CARGO_PROFILE_DEV_DEBUG:-0}"
export CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-8}"

ROOT="$(cd ../.. && pwd)"
rm -rf target/runner
mkdir -p target/runner/compare_sync
for pkg in host core books html sync; do
    mkdir -p "target/runner/$pkg"
    cp "$ROOT/$pkg"/*.blood "target/runner/$pkg/"
done
cp "$ROOT/package.lock" target/runner/package.lock
cp driver.blood target/runner/compare_sync/driver.blood

cat > target/runner/compare_sync/package.blood <<'EOF'
Package {
    name: "compare_sync"
    version: "0.1.0"
    entry: "compare_sync.main"
    deps: [
        Dep { name: "host" }
        Dep { name: "core" }
        Dep { name: "books" }
        Dep { name: "sync" }
    ]
}
EOF
cat > target/runner/workspace.blood <<'EOF'
Workspace { members: ["host", "core", "books", "html", "sync", "compare_sync"] }
EOF

(cd target/runner && blood build compare_sync.main -o ../sync-driver)
cargo build --release -q
