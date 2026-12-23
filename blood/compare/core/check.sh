#!/bin/bash
set -euo pipefail
export PATH="$HOME/.blood/bin:/opt/homebrew/opt/rustup/bin:$PATH"
cd "$(dirname "$0")/../.."
blood build compare_core.main -o=compare/core/runner
cd compare/core
python3 check_words.py ./runner
cargo run --locked --release -j1 -- "$@"
