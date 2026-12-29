#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
profile=""
configuration=Release
case "$#:${1:-}" in
  0:) ;;
  1:--check) configuration=Debug ;;
  2:--notarize) profile="${2:?Missing keychain profile}" ;;
  *) echo 'Usage: scripts/build-mac.sh [--check | --notarize KEYCHAIN_PROFILE]' >&2; exit 2 ;;
esac
version=$(plutil -extract CFBundleShortVersionString raw -o - Native/Info.plist)
dest="$PWD/output/TensakuNote.zip"
if [[ -n "$profile" ]]; then
  dest="$PWD/output/releases/$version/TensakuNote-$version.zip"
  if [[ -e "$dest" ]]; then
    echo "Refusing to overwrite an existing release: $dest" >&2
    exit 1
  fi
fi
identity="${TENSAKU_SIGN_IDENTITY:-}"
if [[ "$configuration" == Release && -z "$identity" ]]; then
  identity=$(security find-identity -v -p codesigning | sed -nE 's/.*"(Developer ID Application: .*)"/\1/p')
  if [[ -z "$identity" || "$identity" == *$'\n'* ]]; then
    echo 'Set TENSAKU_SIGN_IDENTITY to the Developer ID certificate to use.' >&2
    exit 1
  fi
fi
timestamp=--timestamp
if [[ "$identity" == "-" ]]; then
  [[ -z "$profile" ]] || { echo 'Cannot notarize an ad hoc build.' >&2; exit 2; }
  timestamp=--timestamp=none
fi
scripts/fetch-sparkle.sh
python3 Native/create_project.py
# Keep both Xcode's product and the renamed bundle private to this invocation.
mkdir -p output
stage=$(mktemp -d "$PWD/output/.release.XXXXXX")
cleanup_build() {
  python3 -c 'import shutil,sys; shutil.rmtree(sys.argv[1])' "$stage"
}
trap cleanup_build EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
products="$stage/TensakuNote.noindex/$configuration"
xcodebuild -project Native/TensakuNote.xcodeproj -scheme TensakuNote -configuration "$configuration" \
  -destination 'platform=macOS' -derivedDataPath Native/build-mac \
  CONFIGURATION_BUILD_DIR="$products" CODE_SIGNING_ALLOWED=NO build
if [[ "$configuration" == Debug ]]; then
  exit 0
fi
app="$stage/添削ノート.app"
mv "$products/TensakuNote.app" "$app"
framework="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
for item in "$framework/XPCServices/Installer.xpc" "$framework/XPCServices/Downloader.xpc" "$framework/Autoupdate" "$framework/Updater.app" "$framework"; do
  codesign --force "$timestamp" --options runtime --sign "$identity" "$item"
done
entitlements="$stage/entitlements.plist"
python3 - "$entitlements" "$app/Contents/Info.plist" <<'PY'
import plistlib,sys
from pathlib import Path
data=plistlib.loads(Path('Native/TensakuNoteMac.entitlements').read_bytes())
key='com.apple.security.temporary-exception.mach-lookup.global-name'
bundle_id=plistlib.loads(Path(sys.argv[2]).read_bytes())['CFBundleIdentifier']
assert bundle_id == 'io.github.mani1261790.TensakuNote', bundle_id
data[key]=[v.replace('$(PRODUCT_BUNDLE_IDENTIFIER)',bundle_id) for v in data[key]]
Path(sys.argv[1]).write_bytes(plistlib.dumps(data))
PY
codesign --force "$timestamp" --options runtime --entitlements "$entitlements" --sign "$identity" "$app"
codesign --verify --deep --strict "$app"
zip="$stage/TensakuNote.zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
if [[ -n "$profile" ]]; then
  xcrun notarytool submit "$zip" --keychain-profile "$profile" --wait --output-format json > "$stage/notary.json"
  cat "$stage/notary.json"
  [[ "$(plutil -extract status raw -o - "$stage/notary.json")" == Accepted ]]
  xcrun stapler staple "$app"
  xcrun stapler validate "$app"
  codesign --verify --deep --strict "$app"
  spctl --assess --type execute "$app"
  zip="$stage/stapled.zip"
  ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
  mkdir -p "$(dirname "$dest")"
  # Fail atomically if another build has already published this version.
  ln "$zip" "$dest"
else
  mv -f "$zip" "$dest"
fi
printf 'Built and signed: %s\n' "$dest"
