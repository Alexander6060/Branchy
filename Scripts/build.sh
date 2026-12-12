#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
args=(-c "${1:-release}")
case "${1:-release}" in
  release) args+=(--arch arm64 --arch x86_64) ;;
  debug) ;;
  *) echo "usage: Scripts/build.sh [release|debug]" >&2; exit 64 ;;
esac

swift build "${args[@]}"
bin="$(swift build "${args[@]}" --show-bin-path)"
mkdir -p dist
stage="$(mktemp -d dist/build.XXXXXX)"
trap 'rm -rf "$stage"' EXIT
app="$stage/Branchy.app"
mkdir -p "$app/Contents"/{MacOS,Resources}
cp Scripts/Info.plist "$app/Contents/Info.plist"
cp docs/brand/branchy-menu.svg "$app/Contents/Resources/"
swift Scripts/Icon.swift "$stage/Branchy.iconset"
iconutil -c icns "$stage/Branchy.iconset" -o "$app/Contents/Resources/Branchy.icns"
install -m 755 "$bin/Branchy" "$app/Contents/MacOS/Branchy"

identity="${BRANCHY_SIGNING_IDENTITY:--}"
signature=(--force --options runtime --sign "$identity")
if [[ "$identity" != "-" ]]; then signature+=(--timestamp); fi
codesign "${signature[@]}" "$app"
codesign --verify --strict "$app"
if [[ -e dist/Branchy.app ]]; then mv dist/Branchy.app "$stage/previous.app"; fi
mv "$app" dist/Branchy.app
echo "Built dist/Branchy.app"
