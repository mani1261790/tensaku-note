#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
project=Native/TensakuNote.xcodeproj
archive="$PWD/Native/build-ios/TensakuNotePad.xcarchive"
xcodebuild -project "$project" -scheme TensakuNotePad -destination 'generic/platform=iOS' \
  -configuration Release -derivedDataPath Native/build-ios -archivePath "$archive" \
  CODE_SIGNING_ALLOWED=NO archive -quiet
app="$archive/Products/Applications/TensakuNotePad.app"
python3 - "$app" <<'PY'
import plistlib, sys, subprocess
from pathlib import Path
app = Path(sys.argv[1])
info = plistlib.loads((app/'Info.plist').read_bytes())
assert info['CFBundleIdentifier'] == 'io.github.mani1261790.TensakuNote'
assert info['UIDeviceFamily'] == [2]
assert info['CFBundleDocumentTypes'][0]['LSItemContentTypes'] == ['com.adobe.pdf']
assert len(info['UISupportedInterfaceOrientations']) == 4
assert info['UISupportsDocumentBrowser'] and info['LSSupportsOpeningDocumentsInPlace']
assert not any(key.startswith('SU') for key in info)
assert (app/'Assets.car').exists() and info.get('CFBundleIcons~ipad')
assert not list(app.rglob('Sparkle*'))
assert 'Sparkle' not in subprocess.check_output(['otool','-L',app/info['CFBundleExecutable']], text=True)
print('PASS: unsigned iPad archive, PDF browser, orientation support, icon and framework isolation')
PY
