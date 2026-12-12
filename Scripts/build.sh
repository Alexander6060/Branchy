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
mkdir -p "$app/Contents"/{MacOS,Resources,Frameworks}
cp Scripts/Info.plist "$app/Contents/Info.plist"
cp docs/brand/branchy-menu.svg "$app/Contents/Resources/"
swift Scripts/Icon.swift "$stage/Branchy.iconset"
iconutil -c icns "$stage/Branchy.iconset" -o "$app/Contents/Resources/Branchy.icns"
install -m 755 "$bin/Branchy" "$app/Contents/MacOS/Branchy"
sparkle=.build/artifacts/sparkle/Sparkle
framework="$app/Contents/Frameworks/Sparkle.framework"
ditto "$sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$framework"
cp "$sparkle/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"

identity="${BRANCHY_SIGNING_IDENTITY:--}"
signature=(--force --options runtime --sign "$identity")
if [[ "$identity" != "-" ]]; then
  signature+=(--timestamp)
  helpers="$framework/Versions/B"
  for component in "$helpers"/XPCServices/*.xpc "$helpers"/{Autoupdate,Updater.app} "$framework"; do
    codesign "${signature[@]}" "$component"
  done
else
  # Ad hoc signatures have no team ID for the runtime to match against Sparkle.
  # Never include this exception in Developer ID builds.
  signature+=(--entitlements Scripts/AdHoc.entitlements)
fi
codesign "${signature[@]}" "$app"
codesign --verify --deep --strict --all-architectures "$app"
if [[ -e dist/Branchy.app ]]; then mv dist/Branchy.app "$stage/previous.app"; fi
mv "$app" dist/Branchy.app
echo "Built dist/Branchy.app"
