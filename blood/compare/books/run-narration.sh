#!/bin/bash
# Differential verification & release benchmark of Blood books.narration_reading vs Rust.
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/.blood/bin:/opt/homebrew/opt/rustup/bin:$PATH"

CORPUS="${1:-/Users/tobygodat/.t3/worktrees/inkling/codex-tob-657-audiobook-0f7db723dcbe8fb1/target/qa-657/public-domain.txt}"
OUT_DIR="../../out/compare-narration"
mkdir -p "$OUT_DIR"

echo "Building Blood compare_books (release)..."
(cd ../.. && blood build compare_books.main --release -o "out/compare-narration/compare_books")

echo "Building Rust narration compare driver (release)..."
cargo build --manifest-path rust/Cargo.toml --release --bin narration

echo "Running differential comparison against $CORPUS..."
rust/target/release/narration "$OUT_DIR/compare_books" "$CORPUS"
