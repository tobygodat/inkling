#!/bin/sh
set -eu
cd "$(dirname "$0")"
export PATH="$HOME/.blood/bin:/opt/homebrew/opt/rustup/bin:$PATH"
cargo build -q -j 2
mkdir -p target/runner
cp ../../html/*.blood driver.blood target/runner/
cd target/runner
echo 'Package { name: "html", entry: "html.main" }' >package.blood
echo 'Workspace { members: ["."] }' >workspace.blood
blood build html.main -o ../reader
