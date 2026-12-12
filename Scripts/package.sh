#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 || ( $# -eq 1 && "$1" != "--notarize" ) ]]; then
  echo "usage: Scripts/package.sh [--notarize]" >&2
  exit 64
fi
if [[ $# -eq 1 ]]; then
  if [[ -z "${BRANCHY_SIGNING_IDENTITY:-}" || "${BRANCHY_SIGNING_IDENTITY}" == "-" || -z "${BRANCHY_NOTARY_PROFILE:-}" ]]; then
    echo "Notarization requires BRANCHY_SIGNING_IDENTITY and BRANCHY_NOTARY_PROFILE." >&2
    exit 64
  fi
fi

Scripts/build.sh release
stage="$(mktemp -d dist/package.XXXXXX)"
trap 'rm -rf "$stage"' EXIT
app=dist/Branchy.app
archive=Branchy-macOS-universal.zip
if [[ $# -eq 1 ]]; then
  codesign --verify --strict -R='anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' "$app"
  ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/submission.zip"
  xcrun notarytool submit "$stage/submission.zip" --keychain-profile "$BRANCHY_NOTARY_PROFILE" --wait --output-format plist > "$stage/result.plist"
  if [[ "$(plutil -extract status raw -o - "$stage/result.plist")" != "Accepted" ]]; then
    plutil -p "$stage/result.plist" >&2
    exit 1
  fi
  xcrun stapler staple "$app"
fi

ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/$archive"
ditto -x -k "$stage/$archive" "$stage/verify"
restored="$stage/verify/Branchy.app"
codesign --verify --deep --strict --all-architectures "$restored"
test -x "$restored/Contents/Frameworks/Sparkle.framework/Autoupdate"
test -x "$restored/Contents/Frameworks/Sparkle.framework/Updater.app/Contents/MacOS/Updater"
archs="$(lipo -archs "$restored/Contents/MacOS/Branchy")"
if [[ " $archs " != *" arm64 "* || " $archs " != *" x86_64 "* ]]; then
  echo "Expected a universal executable. Found $archs." >&2
  exit 1
fi
if [[ $# -eq 1 ]]; then xcrun stapler validate "$restored"; fi
mv "$stage/$archive" "dist/$archive"
shasum -a 256 "dist/$archive"
