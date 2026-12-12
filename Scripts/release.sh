#!/bin/bash
# Publish a stable release from a trusted Mac. GitHub gets only signed artifacts.
set -euo pipefail
if [[ $# -lt 1 || $# -gt 2 || ( $# -eq 2 && "$2" != --notarize ) || ! -s "$1" ]]; then
  echo "Usage: Scripts/release.sh path/to/release-notes.txt [--notarize]" >&2
  exit 64
fi
notes="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
shift
cd "$(dirname "$0")/.."
repo=Alexander6060/Branchy
plist=Scripts/Info.plist
tag="v$(plutil -extract CFBundleShortVersionString raw -o - "$plist")"
sha="$(git rev-parse HEAD)"
if [[ -n "$(git status --porcelain)" || "$(gh api "repos/$repo/commits/main" --jq .sha)" != "$sha" ]]; then
  echo "Release from a clean checkout of the current public main commit." >&2
  exit 1
fi
if gh api "repos/$repo/git/ref/tags/$tag" >/dev/null 2>&1; then
  echo "$tag already exists. Increment both version fields before releasing." >&2
  exit 1
fi
Scripts/package.sh "$@"
signer=.build/artifacts/sparkle/Sparkle/bin/sign_update
account="$(plutil -extract CFBundleIdentifier raw -o - "$plist")"
archive=dist/Branchy-macOS-universal.zip
feed=dist/appcast.xml
signature="$("$signer" --account "$account" -p "$archive")"
swift Scripts/UpdateFeed.swift create "$plist" "$feed" "$archive" "$signature" "$notes"
"$signer" --account "$account" "$feed"
Scripts/verify-update.sh dist "$tag"
(cd dist && shasum -a 256 Branchy-macOS-universal.zip appcast.xml > SHA256SUMS)
gh release create "$tag" --repo "$repo" --target "$sha" --latest \
  --title "Branchy ${tag#v}" --notes-file "$notes" "$archive" "$feed" dist/SHA256SUMS
