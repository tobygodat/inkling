#!/bin/bash
# Uses the app as a person would, on a disposable Mac only: it opens windows, takes the focus and writes
# to the login's own folders. The headless captures cannot see focus, menus or a relaunch.
#   blood/ci/mac-run.sh LANE 'blood/compare/app/live-mac.sh'
# Leaves pictures and "Inkling Blood" as InklingBlood-mac.zip in $OUT.
set -uo pipefail
[[ ${GITHUB_ACTIONS:-} == true ]] || { echo 'Only for a disposable Mac.' >&2; exit 2; }
unset INKLING_SNAPSHOTS INKLING_DATA_DIR INKLING_FAKE_AI
status=0
expect() { if eval "$2"; then echo "ok: $1"; else echo "FAILED: $1"; status=1; fi; }
support="$HOME/Library/Application Support"
mkdir -p "$support/Inkling"
echo keep >"$support/Inkling/decoy.txt"
touch -t 202601010000 "$support/Inkling/decoy.txt" "$support/Inkling"
seal() { /usr/bin/stat -f '%m %z %N' "$support/Inkling" "$support/Inkling/"*; }
before=$(seal)
(cd blood && blood pkg fetch && INKLING_BUILD=$(date -u +%Y%m%d.%H%M) INKLING_BUNDLE_ID=com.tobygodat.inkling.blood INKLING_DISPLAY_NAME='Inkling Blood' ./build.sh mac) || exit 1
app="$RUNNER_TEMP/Inkling Blood.app"
ditto blood/out/mac/Inkling.app "$app"
plutil -replace CFBundleName -string 'Inkling Blood' "$app/Contents/Info.plist"
codesign --force --deep -s - "$app" && codesign --verify --deep --strict "$app" || exit 1
ditto -c -k --keepParent "$app" "$OUT/InklingBlood-mac.zip"
shasum -a 256 "$OUT/InklingBlood-mac.zip"
python3 blood/compare/app/reader-walden.py "$HOME/walden.epub"

events() { osascript -e "tell application \"System Events\" to tell process \"Inkling\" to $1"; }
press() { events "keystroke \"$1\" using {${2:-command down}}"; sleep "${3:-1.5}"; }
types() { events "keystroke \"$1\""; sleep 1; }
code() { events "key code $1"; sleep 1; }
shot() { screencapture -x "$OUT/$1.png"; }
windows() { events 'count windows'; }
drafts() { cat "$support/Inkling Blood/documents/"*.md 2>/dev/null; }

open "$app"; sleep 6
expect 'it launches' 'pgrep -qx Inkling'
shot 1-launch
types x; shot 2-stray-key
press n 'command down' 2
types '# A quiet harbour'; code 36; code 36
types 'The boats came back **one by one** with their lamps still lit.'
sleep 2; shot 3-writing
expect 'the draft is saved' '[[ $(drafts) == *"their lamps still lit."* ]]'
press z; sleep 1; shot 4-undo
press z 'command down, shift down' 2
expect 'redo brings the text back' '[[ $(drafts) == *"their lamps still lit."* ]]'
press w; expect 'Command-W closes the window' '[[ $(windows) == 0 ]]'
open "$app"; sleep 2; expect 'the Dock brings it back' '[[ $(windows) == 1 ]]'; shot 5-reopened
press o 'command down' 3
press g 'command down, shift down' 2; types "$HOME/walden.epub"; code 36; sleep 1; code 36; sleep 4
press 2 'command down' 2; shot 6-library
expect 'the book is imported' 'ls "$support/Inkling Blood/library/books" | grep -q .'
events 'click (first text field of window 1)' || events 'set focused of (first text field of window 1) to true'
sleep 1; shot 7-search-focused
types wal; shot 8-search; code 53
events 'click at {300, 170}'; sleep 2; shot 9-book
press ] 'command down' 2; shot 10-next-chapter
press , 'command down' 2; shot 11-settings; press w
osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to true'; sleep 2; shot 12-dark
osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to false'
press 3 'command down' 2
press n 'command down' 2; types 'Last words'; sleep 2; shot 12b-list; types ' again'; press q 'command down' 3
expect 'quitting saves what was just typed' '[[ $(drafts) == *"Last words again"* ]]'
expect 'it quits' '! pgrep -qx Inkling'
open "$app"; sleep 5; press 3 'command down' 2; shot 13-relaunched
expect 'the draft is still there' '[[ $(drafts) == *"A quiet harbour"*"their lamps still lit."* ]]'
expect 'no other app folder changed' '[[ $(seal) == "$before" ]]'
expect 'it makes no connection while signed out' '! lsof -nP -i -a -c Inkling | grep -q .'
pkill -x Inkling
expect 'it never crashed' '! ls "$HOME/Library/Logs/DiagnosticReports" 2>/dev/null | grep -q Inkling'
find "$support/Inkling Blood" -type f | head -40
exit "$status"
