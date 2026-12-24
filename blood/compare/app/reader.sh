#!/bin/bash
# On the disposable reader lane. Use the shared reference build, keeping
# every Swift test, assertion and fixture intact.
set -euo pipefail
: "${OUT:?}"
export INKLING_READER_TEST=1 INKLING_SILENT_SPEECH=1
export TEST_RUNNER_INKLING_MOTION_DATA="$(mktemp -d)"
script=blood/app/reader-run-$$.sh

sed -e 's/-only-testing:Journeys\/ShellPictures/"${only[@]}"/' -e 's/timeout 360 xcodebuild/timeout 720 xcodebuild/' blood/app/snap.sh > "$script"
chmod +x "$script"
# Both binaries run against the very same generated test bundle.
sed -e '/^if \[\[ \$# -gt 0/,/^fi$/d' \
  -e "s/'everyScreenInLightAndDark()'/'everyScreenInLightAndDark()' 'chaptersAndFootnotes()' 'aLookIsKeptAndRedrawsTheReader()' 'listeningFollowsThePassage()'/" \
  -e 's/{light,dark}-inbox.png target\/apple\/mac.xcresult/{light,dark}-{inbox,reader-footnotes,reader-chapters,reader-listening,reader-sepia,contents}.png/' \
  -e '/^app\/snap.sh iphone/,$d' blood/compare/app/runner.sh > "$RUNNER_TEMP/reader-build"
source "$RUNNER_TEMP/reader-build"
"app/${script##*/}" iphone "$@" || status=$?
exit "$status"
