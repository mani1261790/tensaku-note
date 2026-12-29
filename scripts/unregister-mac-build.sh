#!/bin/bash
# Xcode registers build products even when the directory isn't indexed.
set -eu
app="${TARGET_BUILD_DIR:?}/${WRAPPER_NAME:?}"
case "$app" in
  */TensakuNote.noindex/*/TensakuNote.app) ;;
  *) exit 0 ;;
esac
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
if [[ -x "$lsregister" && -d "$app" ]]; then
  "$lsregister" -u "$app" || true
fi
