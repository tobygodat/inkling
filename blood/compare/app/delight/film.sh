#!/bin/bash
# Films the fixed 18-clip delight suite on a disposable headless iPhone 17 Pro simulator.
#
#   blood/compare/app/delight/film.sh [--swift] [--rebuild] [--build] [clip ...]
#
# --build only builds the app and the test runner, so a pass waiting its turn to film can start at once.
# Outputs one h264 .mp4 per clip named by move under blood/out/delight/<blood|swift>/
# (override with INKLING_DELIGHT_OUT; INKLING_DELIGHT_REDUCED=1 films with Reduce Motion), plus meta.json with duration and host load per clip.
# INKLING_DELIGHT_DARK=1 films dark, INKLING_DELIGHT_PAPER=sepia|night on that reading paper,
# INKLING_DELIGHT_TEXT=AccessibilityXXXL at that text size, INKLING_DELIGHT_CONTRAST=1 with Increase
# Contrast and INKLING_DELIGHT_PHONE=iPhone-13-mini on another iPhone. The clip `tour` leaves a still
# of every screen, and what is under 44 pt, in the folder tour. `tour-lists`, -reader, -writing, -profile
# and -account each do one part.
# With INKLING_DELIGHT_ACCESS=1 the tour also leaves a .tree of what VoiceOver reads on each screen.
# INKLING_DELIGHT_SWITCHES="ButtonShapes EnhanceTextLegibility DifferentiateWithoutColor" turns those on
# as Settings does. EnhanceTextLegibility is Bold Text.
# More reader moves, filmed only by name, are in DelightReader.swift and DelightWriting.swift, and Profile's, the forms' and
# the tab bar's in DelightProfile.swift. Answers at a real model's pace are in DelightAsk.swift.
# INKLING_DELIGHT_UDID films on your own simulator. One that was off is booted for the pass and
# shut down after it: many left running at once swamp the Mac.
# INKLING_DELIGHT_APP films a bundle built earlier, for a before clip.
set -euo pipefail

script_dir=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$script_dir/../../../.." && pwd)
blood_dir="$root/blood"

export PATH="$HOME/.blood/bin:$PATH"
export INKLING_SNAPSHOTS=YES
export INKLING_FAKE_AI=1
export INKLING_SILENT_SPEECH=1
export INKLING_BUNDLE_ID=com.tobygodat.inkling.bloodjudge
export INKLING_DISPLAY_NAME="Inkling Judge"

INKLING_DELIGHT_UDID=${INKLING_DELIGHT_UDID:-${INKLING_DELIGHT_SIM:-}}
target=blood
rebuild=0
build_only=0
clips=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --swift) target=swift; shift ;;
    --rebuild) rebuild=1; shift ;;
    --build) build_only=1; shift ;;
    -h|--help)
      awk 'NR>1{if(!/^#/)exit;sub(/^# ?/,"");print}' "$0"
      exit 0
      ;;
    *) clips+=("$1"); shift ;;
  esac
done

cache="$blood_dir/out/delight/cache"
out_dir="${INKLING_DELIGHT_OUT:-$blood_dir/out/delight/$target}"
mkdir -p "$cache" "$out_dir"

newer_than() {
  local stamp=$1; shift
  [[ ! -f "$stamp" ]] && return 0
  [[ -n $(find "$@" -type f -newer "$stamp" 2>/dev/null | head -n 1) ]]
}

# Ensure book fixtures exist once.
if [[ ! -f "$root/target/fixtures/walden.epub" ]]; then
  "$root/books/fetch-fixtures.sh" >/dev/null
fi

# 1. Build target simulator app only if sources changed.
app_bundle="$cache/$target/Inkling.app"
app_stamp="$cache/$target/.stamp"
if [[ -n "${INKLING_DELIGHT_APP:-}" ]]; then
  app_bundle=$INKLING_DELIGHT_APP
elif [[ $target == blood ]]; then
  if [[ $rebuild == 1 || ! -d "$app_bundle" ]] || newer_than "$app_stamp" \
    "$blood_dir/app" "$blood_dir/native" "$blood_dir/core" "$blood_dir/books" \
    "$blood_dir/markup" "$blood_dir/sources" "$blood_dir/host" "$blood_dir/sync" \
    "$blood_dir/speech" "$blood_dir/rendering" "$blood_dir/html" "$blood_dir/pdftext" \
    "$blood_dir/build.sh" "$root/apple/fonts" "$root/apple/Demo" "$root/apple/Info.plist"; then
    echo "build blood simulator app ($INKLING_BUNDLE_ID)..."
    (cd "$blood_dir" && blood pkg fetch >/dev/null && INKLING_SHARE=NO ./build.sh sim >/dev/null)
    rm -rf "$app_bundle"
    mkdir -p "$cache/blood"
    ditto "$blood_dir/out/sim/Inkling.app" "$app_bundle"
    touch "$app_stamp"
  else
    echo "reuse cached blood simulator app"
  fi
else
  if [[ ! -d "$root/apple/InklingCore/InklingFFI.xcframework" ]]; then
    echo "FAIL apple/InklingCore/InklingFFI.xcframework missing (run apple/core.sh or copy it)" >&2
    exit 1
  fi
  if [[ $rebuild == 1 || ! -d "$app_bundle" ]] || newer_than "$app_stamp" \
    "$root/apple/Inkling" "$root/apple/ShareExtension" "$root/apple/Info.plist" \
    "$root/apple/project.yml" "$root/apple/InklingCore/Sources" \
    "$root/apple/InklingCore/InklingFFI.xcframework"; then
    echo "build swift simulator app ($INKLING_BUNDLE_ID, Release)..."
    xcodegen generate --spec "$root/apple/project.yml" --project "$root/apple" --quiet
    xcodebuild build -project "$root/apple/Inkling.xcodeproj" -scheme Inkling -configuration Release \
      -destination 'generic/platform=iOS Simulator' -derivedDataPath "$cache/swift-derived" \
      INKLING_BUNDLE_ID="$INKLING_BUNDLE_ID" INKLING_DISPLAY_NAME="$INKLING_DISPLAY_NAME" \
      CODE_SIGN_IDENTITY=- -quiet
    rm -rf "$app_bundle"
    mkdir -p "$cache/swift"
    ditto "$cache/swift-derived/Build/Products/Release-iphonesimulator/Inkling.app" "$app_bundle"
    touch "$app_stamp"
  else
    echo "reuse cached swift simulator app"
  fi
fi

# 2. Build Proof XCUITest runner once (reusing apple/Snapshots/Phone + DelightJourneys.swift).
proof_dir="$cache/proof"
proof_stamp="$proof_dir/.stamp"
proof_derived="$proof_dir/derived"
products="$proof_derived/Build/Products"
if [[ $rebuild == 1 || -z $(ls "$products"/DelightProof_*.xctestrun 2>/dev/null || true) ]] || newer_than "$proof_stamp" \
  "$script_dir/DelightJourneys.swift" "$script_dir/DelightReader.swift" "$script_dir/DelightProfile.swift" "$script_dir/DelightTour.swift" "$script_dir/DelightWriting.swift" "$script_dir/DelightAsk.swift" "$script_dir/Touches.swift" "$root/apple/Snapshots/Phone" "$root/apple/InklingCore/Sources"; then
  echo "build delight XCUITest runner..."
  mkdir -p "$proof_dir"
  cat >"$proof_dir/project.yml" <<EOF
name: DelightProof
options:
  deploymentTarget:
    iOS: "26.0"
settings:
  base:
    GENERATE_INFOPLIST_FILE: YES
    SWIFT_VERSION: "6.0"
    TARGETED_DEVICE_FAMILY: "1"
    CODE_SIGNING_ALLOWED: NO
    "EXCLUDED_ARCHS[sdk=iphonesimulator*]": x86_64
packages:
  InklingCore:
    path: "$root/apple/InklingCore"
targets:
  Inkling:
    type: application
    platform: iOS
    settings:
      PRODUCT_BUNDLE_IDENTIFIER: $INKLING_BUNDLE_ID
  Journeys:
    type: bundle.ui-testing
    platform: iOS
    sources:
      - path: "$root/apple/Snapshots/Phone"
      - path: "$script_dir/DelightJourneys.swift"
      - path: "$script_dir/DelightReader.swift"
      - path: "$script_dir/DelightTour.swift"
      - path: "$script_dir/DelightProfile.swift"
      - path: "$script_dir/DelightWriting.swift"
      - path: "$script_dir/DelightAsk.swift"
      - path: "$script_dir/Touches.swift"
    dependencies:
      - package: InklingCore
      - target: Inkling
    settings:
      PRODUCT_BUNDLE_IDENTIFIER: $INKLING_BUNDLE_ID.tests
      TEST_TARGET_NAME: Inkling
schemes:
  DelightProof:
    build:
      targets:
        Inkling: all
        Journeys: [test]
    test:
      targets: [Journeys]
EOF
  (cd "$proof_dir" && xcodegen generate --quiet && \
    xcodebuild build-for-testing -project DelightProof.xcodeproj -scheme DelightProof \
      -destination 'generic/platform=iOS Simulator' -derivedDataPath "$proof_derived" ARCHS=arm64 -quiet)
  touch "$proof_stamp"
else
  echo "reuse cached delight XCUITest runner"
fi

[[ $build_only == 0 ]] || exit 0

# Swap the chosen app bundle into the test runner products.
if ! diff -rq "$app_bundle" "$products/Debug-iphonesimulator/Inkling.app" >/dev/null 2>&1; then
  rm -rf "$products/Debug-iphonesimulator/Inkling.app"
  ditto "$app_bundle" "$products/Debug-iphonesimulator/Inkling.app"
fi
# Unread articles with titles of two and four lines, in the copy this run installs.
if [[ " ${clips[*]-} " == *" open-long "* ]]; then
  copy="$products/Debug-iphonesimulator/Inkling.app"
  find "$copy" -name idlers.html -exec sed -i '' 's/An Apology for Idlers</An Apology for Idlers and Other Papers for the Young</g' {} +
  find "$copy" -name selfreliance.html -exec sed -i '' 's/>Self-Reliance</>Self-Reliance, and Why We Should Trust the Thought That Comes to Us First Rather Than Wait to Hear It From Someone Else</g' {} +
  find "$copy" -name demo.json -exec sed -i '' 's/, "fraction": 0.[14]2//' {} +
  codesign -f -s - --preserve-metadata=entitlements "$copy" 2>/dev/null
fi
xctestrun=$(ls "$products"/DelightProof_*.xctestrun | head -n 1)

# 3. Boot one disposable headless iPhone 17 Pro simulator and run the recorder + journey.
temp=$(mktemp -d)
ctrl="$temp/ctrl"
mkdir -p "$ctrl"
udid=""
booted=0
rec_pid=""
still_pid=""

cleanup() {
  if [[ -n "$rec_pid" ]]; then
    kill "$rec_pid" 2>/dev/null || true
    wait "$rec_pid" 2>/dev/null || true
  fi
  if [[ -n "$still_pid" ]]; then
    kill "$still_pid" 2>/dev/null || true
    wait "$still_pid" 2>/dev/null || true
    [[ -z "${INKLING_DELIGHT_UDID:-}" ]] || xcrun simctl spawn "$udid" "$temp/still" off $switches || true
  fi
  if [[ -n "$udid" && ${INKLING_DELIGHT_CONTRAST:-0} == 1 ]]; then xcrun simctl ui "$udid" increase_contrast disabled || true; fi
  if [[ -n "$udid" && -z "${INKLING_DELIGHT_UDID:-}" ]]; then
    xcrun simctl shutdown "$udid" 2>/dev/null || true
    xcrun simctl delete "$udid" 2>/dev/null || true
  fi
  [[ $booted == 0 ]] || xcrun simctl shutdown "$udid" 2>/dev/null || true
  rm -rf "$temp"
}
trap cleanup EXIT

if [[ -n "${INKLING_DELIGHT_UDID:-}" ]]; then
  udid=$INKLING_DELIGHT_UDID
  if ! xcrun simctl list devices booted | grep -q "$udid"; then
    xcrun simctl boot "$udid"
    booted=1
    xcrun simctl bootstatus "$udid" -b >/dev/null
  fi
else
runtime=$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
ios = [r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and ".iOS-" in r["identifier"]]
print(max(ios, key=lambda r: tuple(map(int, r["version"].split("."))))["identifier"])
')
udid=$(xcrun simctl create "Inkling-delight-$$" com.apple.CoreSimulator.SimDeviceType.${INKLING_DELIGHT_PHONE:-iPhone-17-Pro} "$runtime")
echo "boot disposable ${INKLING_DELIGHT_PHONE:-iPhone 17 Pro} ($udid)..."
xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid" -b >/dev/null
fi
switches=${INKLING_DELIGHT_SWITCHES:-}
if [[ ${INKLING_DELIGHT_REDUCED:-0} == 1 ]]; then switches="ReduceMotion $switches"; fi
if [[ -n $switches ]]; then
  # The simulator puts a written default back to 0, so ask its accessibility library, as Settings does.
  cat > "$temp/still.m" <<'OBJC'
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
int main(int argc, char **argv) {
    int on = strcmp(argv[1], "off") != 0, bad = 0;
    void *lib = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW);
    for (int i = 2; i < argc; i++) {
        char name[99];
        snprintf(name, 99, "_AXSSet%sEnabled", argv[i]);
        void (*set)(int) = lib ? dlsym(lib, name) : 0;
        snprintf(name, 99, "_AXS%sEnabled", argv[i]);
        int (*get)(void) = lib ? dlsym(lib, name) : 0;
        if (!set || !get) { fprintf(stderr, "no %s\n", name); return 2; }
        if (!!get() == on) continue;
        set(on);
        usleep(300000);
        bad |= !!get() != on;
    }
    return bad;
}
OBJC
  xcrun -sdk iphonesimulator clang -target "$(uname -m)-apple-ios17.0-simulator" "$temp/still.m" -o "$temp/still"
  codesign -s - "$temp/still" 2>/dev/null || true
  # It can land after the check. Leaving it on would film the next run on this simulator still.
  xcrun simctl spawn "$udid" "$temp/still" on $switches || { sleep 1; xcrun simctl spawn "$udid" "$temp/still" on $switches; } || {
    xcrun simctl spawn "$udid" "$temp/still" off $switches || true
    echo "$switches did not turn on" >&2; exit 1
  }
  # First boot writes 0 again at a time of its own, and a running process does not
  # see that. A new one looks every second until the simulator goes.
  (while xcrun simctl spawn "$udid" "$temp/still" on $switches; do sleep 1; done) >/dev/null 2>&1 &
  still_pid=$!
fi
if [[ ${INKLING_DELIGHT_CONTRAST:-0} == 1 ]]; then xcrun simctl ui "$udid" increase_contrast enabled; fi
xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3
for domain in com.apple.Preferences com.apple.keyboard.preferences; do
  xcrun simctl spawn "$udid" defaults write "$domain" DidShowContinuousPathIntroduction -bool true
  # Once a key such as ⌘Z has been sent, the keyboard would stay folded away.
  xcrun simctl spawn "$udid" defaults write "$domain" AutomaticMinimizationEnabled -bool false
done

echo "host load before filming: $(uptime)"

# Background recorder controlled by atomic req/ack files from DelightJourneys.swift.
python3 - "$udid" "$ctrl" "$out_dir" "$target" <<'PY' &
import json, os, select, signal, subprocess, sys, time

udid, ctrl, out_dir, target = sys.argv[1:5]
req_path = os.path.join(ctrl, "req")
ack_path = os.path.join(ctrl, "ack")
meta_path = os.path.join(out_dir, "meta.json")
records = {}
if os.path.exists(meta_path):
    try:
        for entry in json.load(open(meta_path)).get("clips", []):
            records[entry["clip"]] = entry
    except Exception:
        pass

proc = None
cur_clip = None
cur_start = None
cur_load = None

def send_ack(seq, msg="OK"):
    tmp = ack_path + ".tmp"
    with open(tmp, "w") as f:
        f.write(f"{seq} {msg}\n")
    os.replace(tmp, ack_path)

def stop_current():
    global proc, cur_clip, cur_start, cur_load
    if proc is None:
        return
    try:
        proc.send_signal(signal.SIGINT)
        proc.wait(timeout=20)
    except Exception:
        try:
            proc.kill()
            proc.wait(timeout=5)
        except Exception:
            pass
    end_t = time.time()
    mp4 = os.path.join(out_dir, f"{cur_clip}.mp4")
    dur = round(end_t - cur_start, 3) if cur_start else 0.0
    end_load = [round(x, 2) for x in os.getloadavg()]
    records[cur_clip] = {
        "clip": cur_clip,
        "target": target,
        "file": mp4,
        "duration_s": dur,
        "load_start": cur_load,
        "load_end": end_load,
    }
    ordered = {"target": target, "clips": list(records.values())}
    with open(meta_path, "w") as f:
        json.dump(ordered, f, indent=2)
    print(f"  filmed {cur_clip:<22} {dur:5.2f}s  load={end_load[0]:.1f}  -> {mp4}", flush=True)
    proc = None
    cur_clip = None

def handle_term(signum, frame):
    stop_current()
    sys.exit(0)

signal.signal(signal.SIGTERM, handle_term)
signal.signal(signal.SIGINT, handle_term)

while True:
    if not os.path.exists(req_path):
        time.sleep(0.015)
        continue
    try:
        line = open(req_path).read().strip()
        os.remove(req_path)
    except FileNotFoundError:
        continue
    parts = line.split()
    if len(parts) < 2:
        continue
    seq, verb = parts[0], parts[1]
    clip = parts[2] if len(parts) > 2 else ""
    if verb == "START":
        stop_current()
        mp4 = os.path.join(out_dir, f"{clip}.mp4")
        cur_clip = clip
        cur_load = [round(x, 2) for x in os.getloadavg()]
        proc = subprocess.Popen(
            ["xcrun", "simctl", "io", udid, "recordVideo", "--codec=h264", "--force", mp4],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
            text=True,
        )
        deadline = time.time() + 12.0
        while time.time() < deadline:
            if proc.poll() is not None:
                break
            r, _, _ = select.select([proc.stderr], [], [], 0.1)
            if r:
                ln = proc.stderr.readline()
                if "Recording started" in ln:
                    break
        cur_start = time.time()
        send_ack(seq, "OK")
    elif verb == "STOP":
        stop_current()
        send_ack(seq, "OK")
    elif verb == "QUIT":
        stop_current()
        send_ack(seq, "OK")
        break
PY
rec_pid=$!

clip_csv=""
if [[ ${#clips[@]} -gt 0 ]]; then
  clip_csv=$(IFS=,; echo "${clips[*]}")
fi

probe=
if [[ ${INKLING_DELIGHT_ACCESS:-0} == 1 ]]; then
  probe="$cache/access.dylib"
  xcrun -sdk iphonesimulator clang -target arm64-apple-ios26.0-simulator -fobjc-arc -dynamiclib -framework UIKit -framework Foundation "$script_dir/access.m" -o "$probe"
fi
start_sec=$SECONDS
status=0
TEST_RUNNER_INKLING_DELIGHT_ACCESS="$probe" \
TEST_RUNNER_INKLING_SNAP_DATA="$temp" \
TEST_RUNNER_INKLING_DATA_DIR="$temp/data" \
TEST_RUNNER_INKLING_DELIGHT_CTRL="$ctrl" \
TEST_RUNNER_INKLING_DELIGHT_CLIPS="$clip_csv" \
TEST_RUNNER_INKLING_APPEARANCE="$([[ ${INKLING_DELIGHT_DARK:-0} == 1 ]] && echo dark || echo light)" \
TEST_RUNNER_INKLING_DELIGHT_PAPER="${INKLING_DELIGHT_PAPER:-}" \
TEST_RUNNER_INKLING_DELIGHT_TEXT="${INKLING_DELIGHT_TEXT:-}" \
TEST_RUNNER_INKLING_DELIGHT_TOUR="$out_dir/tour" \
TEST_RUNNER_INKLING_DEMO="$root/apple/Demo" \
TEST_RUNNER_INKLING_FIXTURES="$root/target/fixtures" \
TEST_RUNNER_INKLING_SNAPSHOTS=YES \
TEST_RUNNER_INKLING_FAKE_AI=1 \
TEST_RUNNER_INKLING_SILENT_SPEECH=1 \
TEST_RUNNER_INKLING_FAKE_DELAY_MS="${INKLING_FAKE_DELAY_MS:-5}" \
TEST_RUNNER_INKLING_FAKE_ANSWER="${INKLING_FAKE_ANSWER:-}" \
  xcodebuild test-without-building -xctestrun "$xctestrun" \
    -destination "platform=iOS Simulator,id=$udid" \
    -parallel-testing-enabled NO \
    -collect-test-diagnostics never \
    -only-testing:Journeys/PhoneSnapshots/testFilmDelight \
    -resultBundlePath "$temp/delight.xcresult" \
    -quiet >"$temp/xcodebuild.log" 2>&1 || status=$?

if [[ $status -ne 0 ]]; then
  echo "FAIL film.sh ($target) after $((SECONDS - start_sec))s" >&2
  tail -n 60 "$temp/xcodebuild.log" >&2
  xcrun xcresulttool get test-results tests --path "$temp/delight.xcresult" 2>/dev/null | grep -B1 '"Failure Message"' >&2 || true
  exit "$status"
fi

echo "ok   filmed $target in $((SECONDS - start_sec))s -> $out_dir"
echo "host load after filming: $(uptime)"
