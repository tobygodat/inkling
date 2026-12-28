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
actool() { xcrun actool "$@"; }
[[ $(uname) != Linux ]] || . ./linux.sh
out="$PWD/out/$1"
if [[ $1 = mac ]]; then out=${INKLING_MAC_OUT:-$out}; fi
app="$out/Inkling.app"
base="$app"
bin="$base"
res="$base"
if [[ $1 = mac ]]; then base="$app/Contents"; bin="$base/MacOS"; res="$base/Resources"; fi
mkdir -p "$bin" "$res/fonts" "$res/speech"
cp ../apple/fonts/* "$res/fonts/"
if [[ $1 != mac ]]; then cp fonts/*.{ttf,txt} "$res/fonts/"; fi
cp ../apple/Demo/demo.json ../apple/Demo/*.html "$res/"
cp ../apple/Demo/pictures/* "$res/"
cp speech/resources/* "$res/speech/"
./speech/ort.sh "$1"
bash app/resvg.sh "$1"
cp "app/out/resvg/$1/resvg-license.txt" "$res/"
id=${INKLING_BUNDLE_ID:-com.tobygodat.inkling.native}
# The port keeps its own folder and sign-in beside the current app. Only the build that replaces
# that app passes INKLING_DATA_FOLDER=Inkling.
case "${INKLING_BUNDLE_ID:-}:${INKLING_DATA_FOLDER:-}" in
  com.tobygodat.inkling:|com.tobygodat.inkling.native:|com.tobygodat.inkling.dev:)
    echo "$id is the current app. Set INKLING_DATA_FOLDER=Inkling to open its library, or it starts empty and signed out." >&2; exit 2 ;;
esac
folder=${INKLING_DATA_FOLDER:-Inkling Blood}
build=${INKLING_BUILD:-1}
plist="$base/Info.plist"
sed "s/\$(INKLING_BUNDLE_ID)/$id/g" ../apple/Info.plist > "$plist"
name=${INKLING_DISPLAY_NAME:-Inkling}
key() { plutil -insert "$1" "-$2" "$3" "$plist"; }
key CFBundleIdentifier string "$id"
# People see the name in lowercase. Info.plist keeps the plain one, because Finder and the Dock show a
# localized name only while the plain one matches the file's, and ship/phone.py checks it. On the iPhone
# Blood is the app, so there "Inkling Blood" shows as inkling.
shown=$(tr '[:upper:]' '[:lower:]' <<< "$name")
if [[ $1 != mac ]]; then shown=${shown% blood}; fi
localize() {
  mkdir -p "$1/en.lproj"
  printf 'CFBundleName = "%s";\nCFBundleDisplayName = "%s";\n' "$shown" "$shown" > "$1/en.lproj/InfoPlist.strings"
}
localize "$res"
key CFBundleDevelopmentRegion string en
key LSHasLocalizedDisplayName bool YES
key CFBundleName string Inkling
key CFBundleDisplayName string "$name"
key CFBundleExecutable string Inkling
key CFBundlePackageType string APPL
key CFBundleVersion string "$build"
key CFBundleShortVersionString string 0.1.0
key LSApplicationCategoryType string public.app-category.productivity
key ITSAppUsesNonExemptEncryption bool NO
key InklingDataFolder string "$folder"
key InklingSnapshots bool "${INKLING_SNAPSHOTS:-NO}"
# See icon/README.md.
icon() {
  local partial; partial=$(mktemp -d)
  actool "$PWD/icon/Inkling.icon" --compile "$res" --platform "$sdk" --app-icon Inkling \
    --target-device "$1" --minimum-deployment-target 26.0 --output-partial-info-plist "$partial/icon.plist" >/dev/null
  python3 - "$plist" "$partial/icon.plist" <<'X'
import plistlib, sys
base, icon = (plistlib.load(open(p, "rb")) for p in sys.argv[1:])
with open(sys.argv[1], "wb") as f: plistlib.dump(base | icon, f, sort_keys=False)
X
  rm -rf "$partial"
}
if [[ $1 = mac ]]; then
  key LSMinimumSystemVersion string 26.0
  # Markdown files open in place from Finder. Alternate leaves the app he already opens them with alone.
  key CFBundleDocumentTypes json '[{"CFBundleTypeName":"Markdown","CFBundleTypeRole":"Editor","LSHandlerRank":"Alternate","LSItemContentTypes":["net.daringfireball.markdown"],"NSDocumentClass":"InkFile"}]'
  key UTImportedTypeDeclarations json '[{"UTTypeIdentifier":"net.daringfireball.markdown","UTTypeDescription":"Markdown","UTTypeConformsTo":["public.plain-text"],"UTTypeTagSpecification":{"public.filename-extension":["md","markdown","mdown","mkd"]}}]'
  icon mac
  blood build app -o "$bin/Inkling"
else
  key MinimumOSVersion string 26.0
  key UIDeviceFamily json '[1]'
  key UILaunchScreen json '{}'
  # The writing folder is this app's folder in Files, under On My iPhone.
  key UIFileSharingEnabled bool YES
  key LSSupportsOpeningDocumentsInPlace bool YES
  key UISupportedInterfaceOrientations json '["UIInterfaceOrientationPortrait"]'
  key UIApplicationSceneManifest json '{"UIApplicationSupportsMultipleScenes":false,"UISceneConfigurations":{"UIWindowSceneSessionRoleApplication":[{"UISceneConfigurationName":"Inkling","UISceneDelegateClassName":"InkScene"}]}}'
  cp ../apple/Inkling/PrivacyInfo.xcprivacy "$app/"
  if [[ $1 = device ]]; then key CFBundleSupportedPlatforms json '["iPhoneOS"]'; fi
  if [[ $1 = device || $(uname) = Darwin ]]; then icon iphone; fi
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
  bash app/math.sh "$sdk" "$triple" "$out" "$app"
  cp native/phone/plates.js "$res/"
  xcrun --sdk "$sdk" clang -target "$triple" ${sim_entitlements[@]+"${sim_entitlements[@]}"} -fblocks -fobjc-arc native/phone/main.c native/phone/live_chart.m native/blocks.c app/note_stream.c app/note_disk.c app/quick_key.c app/plate_address.c app/place_map.c speech/ort.c "$out/phone.a" "speech/.ort/$1/libonnxruntime.a" \
    -Xlinker -force_load -Xlinker "$out/math.a" \
    -framework PhotosUI -framework UniformTypeIdentifiers -framework AuthenticationServices -framework Foundation -framework UIKit -framework QuartzCore -framework CoreText -framework CoreGraphics \
    -framework ImageIO -framework Security -framework CoreML -framework WebKit -framework PDFKit "app/out/resvg/$1/libresvg.a" -Wl,-dead_strip -lobjc -lsqlite3 -lc++ -o "$bin/Inkling"
  # The extension needs an App Group, which only Apple's website can make. INKLING_SHARE=NO leaves it
  # out of a build whose bundle ID has none.
  rm -rf "$app/PlugIns"
  if [[ ${INKLING_SHARE:-YES} = NO ]]; then echo "$app"; exit; fi
  extension="$app/PlugIns/InklingShare.appex"
  mkdir -p "$extension/fonts"
  cp ../apple/fonts/* "$extension/fonts/"
  plist="$extension/Info.plist"
  sed -e "s/\$(INKLING_BUNDLE_ID)/$id/g" -e 's/$(PRODUCT_MODULE_NAME).ShareViewController/InkShareController/' \
    ../apple/ShareExtension/Info.plist > "$plist"
  key CFBundleIdentifier string "$id.share"
  key CFBundleName string InklingShare
  key CFBundleDisplayName string "$name"
  key CFBundleDevelopmentRegion string en
  localize "$extension"
  # Several links at once, and the page itself from Safari, which page.js reads there.
  plutil -replace NSExtension.NSExtensionAttributes -json '{"NSExtensionJavaScriptPreprocessingFile":"page","NSExtensionActivationRule":{"NSExtensionActivationSupportsWebPageWithMaxCount":1,"NSExtensionActivationSupportsWebURLWithMaxCount":50,"NSExtensionActivationSupportsText":true}}' "$plist"
  cp share/page.js "$extension/page.js"
  key CFBundleExecutable string InklingShare
  key CFBundlePackageType string 'XPC!'
  key CFBundleVersion string "$build"
  key CFBundleShortVersionString string 0.1.0
  key MinimumOSVersion string 26.0
  key UIDeviceFamily json '[1]'
  if [[ $1 = device ]]; then key CFBundleSupportedPlatforms json '["iPhoneOS"]'; fi
  blood build share --emit staticlib --target "$target" -o "$out/share.a"
  xcrun --sdk "$sdk" clang -target "$triple" ${sim_entitlements[@]+"${sim_entitlements[@]}"} -fapplication-extension -fblocks -Wl,-e,_NSExtensionMain \
    share/bootstrap.c native/blocks.c "$out/share.a" -framework Foundation -framework UIKit -framework QuartzCore \
    -framework CoreText -framework CoreGraphics -framework ImageIO -framework Security -lobjc -o "$extension/InklingShare"
fi
echo "$app"
