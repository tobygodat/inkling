#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/.blood/bin:$PATH"
case "${1:-}" in
  mac) sdk=macosx ;;
  sim) sdk=iphonesimulator; target=ios-sim-arm64; triple=arm64-apple-ios26.0-simulator ;;
  device) sdk=iphoneos; target=ios-arm64; triple=arm64-apple-ios26.0 ;;
  *) echo 'usage: build.sh mac|sim|device' >&2; exit 2 ;;
esac
[[ $(uname) != Linux ]] || . ./linux.sh
out="$PWD/out/$1"
app="$out/Inkling.app"
base="$app"
bin="$base"
res="$base"
if [[ $1 = mac ]]; then base="$app/Contents"; bin="$base/MacOS"; res="$base/Resources"; fi
mkdir -p "$bin" "$res/fonts"
cp ../apple/fonts/* "$res/fonts/"
cp ../apple/Demo/demo.json ../apple/Demo/*.html "$res/"
cp ../apple/Demo/pictures/* "$res/"
id=${INKLING_BUNDLE_ID:-com.tobygodat.inkling.native}
plist="$base/Info.plist"
sed "s/\$(INKLING_BUNDLE_ID)/$id/g" ../apple/Info.plist > "$plist"
key() { plutil -insert "$1" "-$2" "$3" "$plist"; }
key CFBundleIdentifier string "$id"
key CFBundleName string Inkling
key CFBundleDisplayName string "${INKLING_DISPLAY_NAME:-Inkling}"
key CFBundleExecutable string Inkling
key CFBundlePackageType string APPL
key CFBundleVersion string 1
key CFBundleShortVersionString string 0.1.0
key LSApplicationCategoryType string public.app-category.productivity
key ITSAppUsesNonExemptEncryption bool NO
key InklingSnapshots bool "${INKLING_SNAPSHOTS:-NO}"
if [[ $1 = mac ]]; then
  key LSMinimumSystemVersion string 26.0
  blood build app -o "$bin/Inkling"
else
  key MinimumOSVersion string 26.0
  key UIDeviceFamily json '[1]'
  key UILaunchScreen json '{}'
  key UISupportedInterfaceOrientations json '["UIInterfaceOrientationPortrait"]'
  key UIApplicationSceneManifest json '{"UIApplicationSupportsMultipleScenes":false,"UISceneConfigurations":{"UIWindowSceneSessionRoleApplication":[{"UISceneConfigurationName":"Inkling","UISceneDelegateClassName":"InkScene"}]}}'
  # The app and extension share the same entitlement when provisioned.
  # Keep it beside the unsigned products, outside the bundles.
  sed "s/\$(INKLING_BUNDLE_ID)/$id/g" ../apple/Inkling.entitlements > "$out/Inkling.entitlements"
  # Simulator reads application groups from the Mach-O entitlement section.
  # A device build uses the provisioned entitlements at signing time.
  sim_entitlements=()
  if [[ $1 = sim ]]; then
    sim_entitlements=(-Xlinker -sectcreate -Xlinker __TEXT -Xlinker __entitlements -Xlinker "$out/Inkling.entitlements")
  fi
  blood build scene --emit staticlib --target "$target" -o "$out/phone.a"
  xcrun --sdk "$sdk" clang -target "$triple" ${sim_entitlements[@]+"${sim_entitlements[@]}"} -fblocks native/phone/main.c native/image_info.c "$out/phone.a" \
    -framework PhotosUI -framework UniformTypeIdentifiers -framework AuthenticationServices -framework Foundation -framework UIKit -framework QuartzCore -framework CoreText -framework CoreGraphics \
    -framework ImageIO -framework Security -lobjc -o "$bin/Inkling"
  extension="$app/PlugIns/InklingShare.appex"
  mkdir -p "$extension/fonts"
  cp ../apple/fonts/* "$extension/fonts/"
  plist="$extension/Info.plist"
  sed -e "s/\$(INKLING_BUNDLE_ID)/$id/g" -e 's/$(PRODUCT_MODULE_NAME).ShareViewController/InkShareController/' \
    ../apple/ShareExtension/Info.plist > "$plist"
  key CFBundleIdentifier string "$id.share"
  key CFBundleName string InklingShare
  key CFBundleDisplayName string "${INKLING_DISPLAY_NAME:-Inkling}"
  key CFBundleExecutable string InklingShare
  key CFBundlePackageType string 'XPC!'
  key CFBundleVersion string 1
  key CFBundleShortVersionString string 0.1.0
  key MinimumOSVersion string 26.0
  key UIDeviceFamily json '[1]'
  blood build share --emit staticlib --target "$target" -o "$out/share.a"
  xcrun --sdk "$sdk" clang -target "$triple" ${sim_entitlements[@]+"${sim_entitlements[@]}"} -fapplication-extension -fblocks -Wl,-e,_NSExtensionMain \
    share/bootstrap.c native/image_info.c "$out/share.a" -framework Foundation -framework UIKit -framework QuartzCore \
    -framework CoreText -framework CoreGraphics -framework ImageIO -framework Security -lobjc -o "$extension/InklingShare"
fi
echo "$app"
