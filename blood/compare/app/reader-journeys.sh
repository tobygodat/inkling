#!/bin/bash
# Fast subset with no InklingCore dependencies. The paired harness builds the full suite.
set -euo pipefail
export PATH="$HOME/.blood/bin:$PATH"
dir=$(mktemp -d)
export INKLING_FIXTURES="$dir" INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_DATA_DIR="$dir"
script=blood/app/reader-journeys-$$.sh
trap 'rm -rf "$dir"; rm -f "$script"' EXIT
python3 blood/compare/app/reader-walden.py "$dir/walden.epub"
export READER_SUITE="$dir/reader.swift"
export TEST_RUNNER_INKLING_MOTION_DATA="$dir/motion"
mkdir -p "$TEST_RUNNER_INKLING_MOTION_DATA"
if [[ ${1:-} == long ]]; then
    timeout 360 books/fetch-fixtures.sh
    shift
fi
cp -R apple/Snapshots/Phone "$dir/"
(cd "$dir/Phone" && git apply -) < blood/compare/app/phone-menus.patch
python3 - "$READER_SUITE" <<'PY'
import re, sys
from pathlib import Path

phone = Path(sys.argv[1]).parent / "Phone"
source = (phone / "PhoneSnapshots.swift").read_text()
start = source.index("import XCTest")
end = source.index("    @MainActor func testEveryScreenInLightAndDark")
methods = ["testAutoPaperFollowsTheAppearanceChosenWhileReading", "testChaptersAndFootnotes",
           "testReadingControlsAtLargeType", "testReadingShortcuts", "showChrome", "choose",
           "ground", "place", "launch", "openProfile", "tapTab", "row", "shoot"]
suite = source[start:end]
for name in methods:
    method, = re.findall(r"^    @MainActor (?:private )?func " + name + r"\(.*?^    }\n", source, re.M | re.S)
    suite += method
start = source.index("    @MainActor func testReaderKeepsItsPlace")
end = source.index("    @MainActor func testFindHighlights")
suite += source[start:end]
Path(sys.argv[1]).write_text(suite + "}\n" + (phone / "MotionMetrics.swift").read_text()
                             + "\n" + Path("blood/compare/app/ReaderControls.swift").read_text())
PY
sed -e 's@cp compare/app/{project.yml,FoundationJourney.swift} "$temp/"@cp compare/app/project.yml "$temp/"; cp "$READER_SUITE" "$temp/FoundationJourney.swift"@' \
    -e 's/timeout 720 xcodebuild/timeout 1050 xcodebuild/' -e 's@Journeys/\$test@Journeys/${test/ReaderJourneys/PhoneSnapshots}@' blood/app/snap.sh > "$script"
if [[ $# == 0 ]]; then
    set -- ReaderJourneys/testAutoPaperFollowsTheAppearanceChosenWhileReading ReaderJourneys/testChaptersAndFootnotes \
        ReaderJourneys/testReadingControlsAtLargeType ReaderJourneys/testReadingShortcuts
fi
timeout 1500 bash "$script" iphone "$@"
