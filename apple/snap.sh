#!/bin/bash
# Renders every native screen in Light and Dark and asserts what they show (ADR 0007).
#
#   apple/snap.sh mac [test…]                    offscreen on the Mac, in a test bundle: nothing takes focus
#   apple/snap.sh iphone <udid>[,<udid>…] [test…]  on booted Simulators, through XCUITest, headless
#
# The iPhone app is built once, then its journeys share out over the Simulators given, so more
# Simulators finish sooner. INKLING_SNAP_SHARD=<i>/<n> runs the i-th of n shares, on either.
#
# Named tests run alone: a Mac one as `signInSyncInboxFeedsAndReadwise()`, an iPhone one as
# `testSignInSyncInboxFeedsAndReadwise`.
#
# Screenshots go to docs/screenshots/apple/<mac|iphone>/, or to INKLING_SNAP_OUT. Both run on a temp
# data folder with the fake model, from the demo in apple/Demo and the fixture books. Runs only on
# a Mac with Xcode and XcodeGen; apple/core.sh must have built InklingCore first.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(pwd)
where=${1:?usage: apple/snap.sh mac [test…] | iphone <udid> [test…]}
out="${INKLING_SNAP_OUT:-$root/docs/screenshots/apple}"
books/fetch-fixtures.sh >/dev/null
xcodegen generate --spec apple/project.yml --project apple --quiet
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
export TEST_RUNNER_INKLING_DEMO="$root/apple/Demo"
export TEST_RUNNER_INKLING_FIXTURES="$root/target/fixtures"
export TEST_RUNNER_INKLING_FAKE_AI=1
export TEST_RUNNER_INKLING_FAKE_DELAY_MS="${INKLING_FAKE_DELAY_MS:-5}"
derived="$root/target/apple"
# The result bundle stays in target/apple for a failure to be read: xcrun xcresulttool get test-results tests --path <it>.
rm -rf "$derived/$where".xcresult "$derived/$where"-*.xcresult
status=0

# share <test…>: the tests INKLING_SNAP_SHARD=<i>/<n> keeps, for one of n machines. They are dealt
# longest first to the share with the fewest seconds so far, by what each took on a GitHub runner.
share() {
  python3 - "${INKLING_SNAP_SHARD:-1/1}" "$@" <<'EOF'
import sys
seconds = {"testEveryScreenInLightAndDark": 170,
           "testSignInSyncInboxFeedsAndReadwise": 85, "testAskAnswersWithACitationAcrossTabs": 60, "testSwipeAPageBackAndTurnItRound": 110,
           "testWritingPage": 50, "testChaptersAndFootnotes": 45,
           "everyScreenInLightAndDark()": 23, "theAskBarAnswersFromTheLibraryAndKeepsOneConversation()": 13,
           "signInSyncInboxFeedsAndReadwise()": 12, "theAskBarFoldsWhileThePageScrollsOn()": 8, "chaptersAndFootnotes()": 5,
           "writingLiveMarkdownDocumentsAndInlineReview()": 5, "aLookIsKeptAndRedrawsTheReader()": 4, "listeningFollowsThePassage()": 3}
took = lambda run: seconds.get(run.split("@")[0], 1 if run.endswith("()") else 60)
i, n = map(int, sys.argv[1].split("/"))
shares = [[0, []] for _ in range(n)]
for run in sorted(sys.argv[2:], key=lambda run: (-took(run), run)):
    share = min(shares, key=lambda share: share[0])
    share[0] += took(run)
    share[1].append(run)
print(" ".join(shares[i - 1][1]))
EOF
}

case "$where" in
  mac)
    shift
    only=()
    for test in "$@"; do only+=("-only-testing:InklingMacSnapshots/MacSnapshots/$test"); done
    if [ $# -eq 0 ] && [ -n "${INKLING_SNAP_SHARD:-}" ]; then
      # Skip what the other shares run, so a test this doesn't find runs in every share, not in none.
      all=($(sed -n 's/^ *@Test.* func \([A-Za-z0-9]*\)().*/\1()/p' apple/Snapshots/Mac/*.swift))
      mine=" $(share "${all[@]}") "
      [ "$mine" != "  " ] || { echo "FAIL share $INKLING_SNAP_SHARD has no tests" >&2; exit 1; }
      for test in "${all[@]}"; do
        [[ "$mine" == *" $test "* ]] || only+=("-skip-testing:InklingMacSnapshots/MacSnapshots/$test")
      done
    fi
    mkdir -p "$out/mac"
    TEST_RUNNER_INKLING_SNAP_OUT="$out" xcodebuild test -project apple/Inkling.xcodeproj -scheme MacSnapshots \
      -destination 'platform=macOS' -derivedDataPath "$derived" CODE_SIGNING_ALLOWED=NO \
      -resultBundlePath "$derived/mac.xcresult" ${only[@]+"${only[@]}"} -quiet || status=$?
    ;;
  iphone)
    IFS=, read -r -a devices <<<"${2:?usage: apple/snap.sh iphone <udid>[,<udid>…] [test…]}"
    shift 2
    tests=("$@")
    journeys=$(grep -lE '(class|extension) PhoneSnapshots' apple/Snapshots/Phone/*.swift)
    if [ ${#tests[@]} -eq 0 ]; then
      # testTypingBenchmark5000Words is apple/bench.sh's.
      while read -r test; do tests+=("$test"); done < <(grep -ho 'func test[A-Za-z0-9]*' $journeys | cut -c6- | grep -v '^testTypingBenchmark')
    fi
    # A journey that runs in both appearances runs as one in each: test@light and test@dark.
    both=$(awk '/func test/ { match($0, /test[A-Za-z0-9]*/); test = substr($0, RSTART, RLENGTH) } /for name in appearances/ { print test }' $journeys)
    all=()
    for test in "${tests[@]}"; do
      if grep -qx "$test" <<<"$both"; then all+=("$test@light" "$test@dark"); else all+=("$test"); fi
    done
    runs=($(share "${all[@]}"))
    [ ${#runs[@]} -gt 0 ] || { echo "FAIL share ${INKLING_SNAP_SHARD:-1/1} has no journeys" >&2; exit 1; }
    # One Simulator takes its share in one test run, which installs and launches the test runner
    # once. Several take one journey at a time.
    if [ ${#devices[@]} -gt 1 ]; then units=("${runs[@]}"); else units=("${runs[*]}"); fi
    want=0
    for unit in "${units[@]}"; do want=$((want + $(tr ' ' '\n' <<<"$unit" | sed 's/@.*//' | sort -u | wc -l))); done
    # Isolate the App Group and share-sheet name so the test can't queue its
    # fixture in a regular Inkling installation on this Simulator.
    xcodebuild build-for-testing -project apple/Inkling.xcodeproj -scheme PhoneSnapshots \
      -destination 'generic/platform=iOS Simulator' -derivedDataPath "$derived" \
      INKLING_BUNDLE_ID=com.tobygodat.inkling.native.snaps INKLING_DISPLAY_NAME="Inkling QA" CODE_SIGN_IDENTITY=- -quiet
    echo "ok   built for testing after ${SECONDS}s"
    xctestrun=$(ls "$derived"/Build/Products/PhoneSnapshots_*.xctestrun | head -1)
    logs="$derived/iphone-logs"
    rm -rf "$logs"
    mkdir -p "$temp/queue" "$logs"
    for i in "${!units[@]}"; do echo "${units[$i]}" >"$temp/queue/$(printf %03d "$i")"; done
    for udid in "${devices[@]}"; do
      (
        xcrun simctl bootstatus "$udid" -b >/dev/null
        echo "ok   $udid booted after ${SECONDS}s"
        xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3
        # A new Simulator covers the keyboard with the slide-to-type tip the first time a journey
        # types, and the rest of the typing is lost. Both domains have held the flag across iOS versions.
        for domain in com.apple.Preferences com.apple.keyboard.preferences; do
          xcrun simctl spawn "$udid" defaults write "$domain" DidShowContinuousPathIntroduction -bool true
        done
        # Each Simulator takes the next unit no other has taken: a journey (test@appearance) or a
        # share of them.
        for item in "$temp"/queue/[0-9][0-9][0-9]; do
          mv "$item" "$item.$udid" 2>/dev/null || continue
          unit=$(cat "$item.$udid")
          name=$(basename "$item")
          only=()
          for run in $unit; do
            case " ${only[*]-} " in *"/${run%@*} "*) ;; *) only+=("-only-testing:InklingPhoneSnapshots/PhoneSnapshots/${run%@*}") ;; esac
          done
          start=$SECONDS
          if TEST_RUNNER_INKLING_SNAP_DATA="$temp/data" TEST_RUNNER_INKLING_SNAP_APPEARANCE="$unit" \
            xcodebuild test-without-building -xctestrun "$xctestrun" -destination "platform=iOS Simulator,id=$udid" \
            -resultBundlePath "$derived/iphone-$name.xcresult" "${only[@]}" \
            -test-timeouts-enabled YES -maximum-test-execution-time-allowance 900 >"$logs/$name.log" 2>&1; then
            echo "ok   $unit, $((SECONDS - start))s"
          else
            echo "FAIL $unit, $((SECONDS - start))s"
          fi
          grep -oE "PhoneSnapshots test[A-Za-z0-9]*\]' (passed|failed) \([0-9.]+ seconds" "$logs/$name.log" | sed "s/^PhoneSnapshots /     /; s/\]'//; s/$/)/" || true
        done
        xcrun simctl status_bar "$udid" clear
      ) &
    done
    wait
    # Every journey must pass: one that skips proves nothing.
    python3 - "$want" "$out/iphone" "$temp/attachments" "$derived"/iphone-*.xcresult <<'EOF' || status=1
import json, os, shutil, subprocess, sys
want, dst, tmp, bundles = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4:]
os.makedirs(dst, exist_ok=True)
passed = failed = skipped = 0
for n, bundle in enumerate(bundles):
    run = lambda *args: subprocess.run(["xcrun", "xcresulttool", *args, "--path", bundle], capture_output=True, text=True)
    summary = run("get", "test-results", "summary")
    if summary.returncode:
        failed += 1
        continue
    s = json.loads(summary.stdout)
    passed, failed, skipped = passed + s["passedTests"], failed + s["failedTests"], skipped + s["skippedTests"]
    if run("export", "attachments", "--output-path", f"{tmp}/{n}").returncode:
        continue
    for test in json.load(open(f"{tmp}/{n}/manifest.json")):
        for a in test["attachments"]:
            name = a["suggestedHumanReadableName"].split("_")[0]
            if name.startswith("iphone-"):
                shutil.copy(f"{tmp}/{n}/{a['exportedFileName']}", f"{dst}/{name.removeprefix('iphone-')}.png")
if failed or skipped or passed != want:
    sys.exit(f"{passed} passed, {failed} failed, {skipped} skipped of {want} journeys")
EOF
    ;;
  *) echo "usage: apple/snap.sh mac [test…] | iphone <udid> [test…]" >&2; exit 2 ;;
esac
if [ "$status" -ne 0 ]; then
  echo "FAIL apple/snap.sh $where:" >&2
  for bundle in "$derived/$where"*.xcresult; do
    xcrun xcresulttool get test-results tests --path "$bundle" | grep -B1 '"Failure Message"' | grep '"name"' >&2 || true
  done
  exit "$status"
fi
echo "ok   apple/snap.sh $where: screenshots in $out/$where"
