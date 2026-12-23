#!/bin/bash
# Offline Mac smoke run. Build the exact Walden entries from the fixture
# generator without a full cold Rust build. The paired run uses Rust itself.
set -euo pipefail
export PATH="$HOME/.blood/bin:$PATH"
here=$(mktemp -d)
trap 'rm -rf "$here"' EXIT
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_DATA_DIR="$here"
export INKLING_READER_TEST=1 INKLING_SILENT_SPEECH=1 INKLING_FIXTURES="$here"
python3 - "$here/walden.epub" <<'PY'
import re, sys, zipfile
from pathlib import Path
path = Path("books/examples/walden.rs")
source = path.read_text()
strings = {key: text.encode() for key, _, text in re.findall(r'const (\w+): &str = r(#+)"(.*?)"\2;', source, re.S)}
with zipfile.ZipFile(sys.argv[1], "w") as book:
    for name, value in re.findall(r'put\("([^"]+)", (.+)\);', source):
        if value.startswith('br#"'):
            data = value[4:-2].encode()
        elif value.startswith('b"'):
            data = value[2:-1].encode()
        elif value.startswith('include_bytes!'):
            data = (path.parent / value.split('"')[1]).read_bytes()
        else:
            data = strings[value.split('.')[0]]
        book.writestr(name, data)
    assert len(book.namelist()) == 8
PY
cd blood
timeout 300 app/snap.sh mac
