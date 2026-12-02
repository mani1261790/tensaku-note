#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -f Native/Vendor/Sparkle/Sparkle.framework/Versions/B/Sparkle ]]; then exit 0; fi
archive=$(mktemp -t tensaku-sparkle)
trap 'rm -f "$archive"' EXIT
curl --fail --location https://github.com/sparkle-project/Sparkle/releases/download/2.10.1/Sparkle-2.10.1.tar.xz --output "$archive"
printf '1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27  %s\n' "$archive" | shasum -a 256 -c -
mkdir -p Native/Vendor/Sparkle
tar -xJf "$archive" -C Native/Vendor/Sparkle
