# Sourced by build.sh on Linux: builds the Apple apps with the Darwin SDK that
# https://github.com/joshuaswarren/omarchy-apple-dev installs. The bundles are unsigned.
sdks=${SWIFT_SDKS:-${XDG_CONFIG_HOME:-$HOME/.config}/swiftpm/swift-sdks}/darwin.artifactbundle
swift=$(dirname "$(readlink -f "$(command -v swift)")")
sdk_path() { echo "$sdks/Developer/Platforms/$1.platform/Developer/SDKs/$1.sdk"; }
[[ -d $(sdk_path MacOSX) ]] || { echo "no Darwin SDK in $sdks" >&2; exit 1; }
command -v rsvg-convert >/dev/null || { echo "install librsvg: actool draws the icon with its rsvg-convert" >&2; exit 1; }
export BLOOD_MACOSX_SDK=$(sdk_path MacOSX) BLOOD_IOS_SDK=$(sdk_path iPhoneOS) BLOOD_IOS_SIMULATOR_SDK=$(sdk_path iPhoneSimulator)
shims=$(mktemp -d)
trap 'rm -rf "$shims"' EXIT
# The bundle's own ld64.lld reads this SDK; the distribution's may not.
cat > "$shims/clang" <<X
#!/bin/bash
args=()
for a in "\$@"; do [[ \$a = -fuse-ld=* ]] || args+=("\$a"); done
exec "$swift/clang" -B"$sdks/toolset/bin" -fuse-ld=lld -Wl,-w -Wno-unused-command-line-argument "\${args[@]}"
X
printf '#!/bin/bash\nexec "%s/clang" -isysroot "%s" "$@"\n' "$shims" "$BLOOD_MACOSX_SDK" > "$shims/mac-clang"
printf '#!/bin/bash\nexec -a llvm-libtool-darwin "%s" "$@"\n' "$(readlink -f "$(command -v llvm-libtool-darwin)")" > "$shims/libtool"
chmod +x "$shims"/*
# Blood packs archives with /usr/bin/libtool, which here is GNU's. Only Blood sees the swap.
blood() {
  local tool=("$(type -P blood)")
  [[ ! -e /usr/bin/libtool ]] || tool=(bwrap --dev-bind / / --ro-bind "$shims/libtool" "$(readlink -f /usr/bin/libtool)" "${tool[@]}")
  if [[ $sdk = macosx ]]; then
    BLOOD_CC="$shims/mac-clang" BLOOD_RELEASE_CC="$shims/mac-clang" "${tool[@]}" "$@" --target macos-arm64
  else
    "${tool[@]}" "$@"
  fi
}
# xcrun --sdk <name> clang <args>
xcrun() {
  local name=iPhoneOS runtime=ios
  [[ $2 = iphoneos ]] || name=iPhoneSimulator runtime=iossim
  shift 3
  # ONNX Runtime's @available checks need Apple's compiler runtime, which Linux's clang has no copy of.
  "$shims/clang" -isysroot "$(sdk_path "$name")" "$@" \
    "$sdks"/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/clang/*/lib/darwin/"libclang_rt.$runtime.a"
}
actool() { "$sdks/Developer/Platforms/iPhoneOS.platform/Developer/usr/bin/actool" "$@"; }
# plutil -insert <key> -<type> <value> <file>
plutil() {
  python3 - "$2" "${3#-}" "$4" "$5" <<'X'
import json, plistlib, sys
key, kind, value, path = sys.argv[1:]
with open(path, "rb") as f: plist = plistlib.load(f)
if key in plist: sys.exit(f"{key} is already in {path}")
plist[key] = {"string": str, "bool": lambda v: v == "YES", "json": json.loads}[kind](value)
with open(path, "wb") as f: plistlib.dump(plist, f, sort_keys=False)
X
}
