#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
identity="${TENSAKU_SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
  identity=$(security find-identity -v -p codesigning | sed -nE 's/.*"(Developer ID Application: .*)"/\1/p')
  if [[ -z "$identity" || "$identity" == *$'\n'* ]]; then
    echo 'Set TENSAKU_SIGN_IDENTITY to the Developer ID certificate to use.' >&2
    exit 1
  fi
fi
scripts/fetch-sparkle.sh
python3 Native/create_project.py
xcodebuild -project Native/TensakuNote.xcodeproj -scheme TensakuNote -configuration Release \
  -destination 'platform=macOS' -derivedDataPath Native/build-mac CODE_SIGNING_ALLOWED=NO build
app="$PWD/output/添削ノート.app"
# Stage each release separately, preserving the previous local build.
stage=$(mktemp -d "$PWD/output/.release.XXXXXX")
trap 'rmdir "$stage" 2>/dev/null || true' EXIT
ditto Native/build-mac/Build/Products/Release/TensakuNote.app "$stage/添削ノート.app"
framework="$stage/添削ノート.app/Contents/Frameworks/Sparkle.framework/Versions/B"
for item in "$framework/XPCServices/Installer.xpc" "$framework/XPCServices/Downloader.xpc" "$framework/Autoupdate" "$framework/Updater.app" "$framework"; do
  codesign --force --timestamp --options runtime --sign "$identity" "$item"
done
entitlements="$stage/entitlements.plist"
python3 - "$entitlements" "$stage/添削ノート.app/Contents/Info.plist" <<'PY'
import plistlib,sys
from pathlib import Path
data=plistlib.loads(Path('Native/TensakuNoteMac.entitlements').read_bytes())
key='com.apple.security.temporary-exception.mach-lookup.global-name'
bundle_id=plistlib.loads(Path(sys.argv[2]).read_bytes())['CFBundleIdentifier']
assert bundle_id == 'io.github.mani1261790.TensakuNote', bundle_id
data[key]=[v.replace('$(PRODUCT_BUNDLE_IDENTIFIER)',bundle_id) for v in data[key]]
Path(sys.argv[1]).write_bytes(plistlib.dumps(data))
PY
codesign --force --timestamp --options runtime --entitlements "$entitlements" --sign "$identity" "$stage/添削ノート.app"
codesign --verify --deep --strict "$stage/添削ノート.app"
if [[ -e "$app" ]]; then
  mkdir -p output/previous
  mv "$app" "output/previous/添削ノート-$(date +%Y%m%d-%H%M%S).app"
fi
mv "$stage/添削ノート.app" "$app"
rm "$entitlements"
printf 'Built and signed: %s\n' "$app"
