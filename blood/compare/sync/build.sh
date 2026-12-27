#!/bin/sh
set -eu
cd "$(dirname "$0")"
export PATH="$HOME/.blood/bin:$HOME/.cargo/bin:$PATH"
export CARGO_PROFILE_DEV_DEBUG="${CARGO_PROFILE_DEV_DEBUG:-0}"
export CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-8}"

ROOT="$(cd ../.. && pwd)"
rm -rf target/runner
mkdir -p target/runner/compare_sync target/runner/importing
for pkg in host core books html sync; do
    mkdir -p "target/runner/$pkg"
    cp "$ROOT/$pkg"/*.blood "target/runner/$pkg/"
done
cp "$ROOT/importing/article.blood" target/runner/importing/article.blood
cp "$ROOT/package.lock" target/runner/package.lock
cp driver.blood lib_driver.blood target/runner/compare_sync/

cat > target/runner/importing/package.blood <<'EOF'
Package {
    name: "importing"
    version: "0.1.0"
    deps: [
        Dep { name: "host" }
        Dep { name: "books" }
        Dep { name: "html" }
    ]
}
EOF
cat > target/runner/compare_sync/package.blood <<'EOF'
Package {
    name: "compare_sync"
    version: "0.1.0"
    entry: "compare_sync.main"
    deps: [
        Dep { name: "host" }
        Dep { name: "core" }
        Dep { name: "books" }
        Dep { name: "importing" }
        Dep { name: "sync" }
    ]
}
EOF
sed 's/members: \[.*\]/members: ["host", "core", "books", "html", "importing", "sync", "compare_sync"]/' "$ROOT/workspace.blood" > target/runner/workspace.blood

(cd target/runner && blood build compare_sync.main -o ../sync-driver)
cargo build --release -q
