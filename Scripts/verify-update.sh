#!/bin/bash
# Verify the signed XML and ZIP before inspecting any downloaded bundle.
set -euo pipefail
if [[ $# -ne 2 ]]; then
  echo "Usage: Scripts/verify-update.sh directory tag" >&2
  exit 64
fi
archive="$1/Branchy-macOS-universal.zip"
swift Scripts/UpdateFeed.swift verify Scripts/Info.plist "$1/appcast.xml" "$archive" "$2" appcast.xml
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto -x -k "$archive" "$stage"
app="$stage/Branchy.app"
codesign --verify --deep --strict --all-architectures "$app"
for arch in arm64 x86_64; do lipo "$app/Contents/MacOS/Branchy" -verify_arch "$arch"; done
test -x "$app/Contents/Frameworks/Sparkle.framework/Autoupdate"
cmp Scripts/Info.plist "$app/Contents/Info.plist"
