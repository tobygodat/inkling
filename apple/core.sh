#!/bin/bash
# Builds inkling-ffi for the Mac, the iPhone and the Simulator, writes its Swift side with
# uniffi-bindgen, and puts both into apple/InklingCore, the Swift package the native app imports
# (ADR 0007). Both are build output and are not committed. Runs only on a Mac with Xcode.
#
#   apple/core.sh                 release build
#   PROFILE=dev apple/core.sh     debug build
#   PROFILE=ci apple/core.sh      the fastest build, as CI runs it
#
# Then `swift test --package-path apple/InklingCore` runs the package's tests on the Mac.
set -euo pipefail
cd "$(dirname "$0")/.."

profile=${PROFILE:-release}
folder=$([ "$profile" = dev ] && echo debug || echo "$profile")
# INKLING_CORE_TARGETS narrows the slices; the Mac one is always needed, for uniffi-bindgen.
# shellcheck disable=SC2206
targets=(${INKLING_CORE_TARGETS:-aarch64-apple-darwin aarch64-apple-ios aarch64-apple-ios-sim})
package=apple/InklingCore
generated=target/inkling-ffi-swift

# The C in ring and its kin is compiled for the app's own minimum, not the SDK's newest.
export MACOSX_DEPLOYMENT_TARGET=26.0 IPHONEOS_DEPLOYMENT_TARGET=26.0
# One build for every slice, so Cargo fills the cores with whichever crate is ready.
cargo build -p inkling-ffi --lib --profile "$profile" "${targets[@]/#/--target=}"

rm -rf "$generated"
mkdir -p "$generated/headers"
# The same profile and target as the Mac slice, or Cargo compiles every dependency once more.
cargo run -q -p inkling-ffi --bin uniffi-bindgen --profile "$profile" --target aarch64-apple-darwin -- generate \
  "target/aarch64-apple-darwin/$folder/libinkling_ffi.dylib" \
  --language swift --no-format --out-dir "$generated"
cp "$generated/inkling_ffiFFI.h" "$generated/headers/"
cp "$generated/inkling_ffiFFI.modulemap" "$generated/headers/module.modulemap"

libraries=()
for target in "${targets[@]}"; do
  libraries+=(-library "target/$target/$folder/libinkling_ffi.a" -headers "$generated/headers")
done
rm -rf "$package/InklingFFI.xcframework"
xcodebuild -create-xcframework "${libraries[@]}" -output "$package/InklingFFI.xcframework" >/dev/null
cp "$generated/inkling_ffi.swift" "$package/Sources/InklingCore/InklingFFI.swift"
echo "InklingCore is ready in $package"
