#!/bin/bash
# Run the independent reader smoke test on the public demo simulator.
set -euo pipefail
cd blood
script=app/reader-controls-$$.sh
trap 'rm -f "$script"' EXIT
sed 's@cp compare/app/{project.yml,FoundationJourney.swift} "$temp/"@cp compare/app/project.yml "$temp/"; cp compare/app/ReaderControls.swift "$temp/FoundationJourney.swift"@' app/snap.sh > "$script"
timeout 1100 bash "$script" iphone ReaderControls
