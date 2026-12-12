#!/bin/bash
# Exercise release signing without access to the production private key.
set -euo pipefail
cd "$(dirname "$0")/.."
swift Scripts/UpdateFeed.swift check Scripts/Info.plist appcast.xml
signer="$PWD/.build/artifacts/sparkle/Sparkle/bin/sign_update"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/Scripts" "$stage/dist"
cp Scripts/{UpdateFeed.swift,verify-update.sh,Info.plist} "$stage/Scripts/"
ditto dist/Branchy.app "$stage/Branchy.app"
cd "$stage"
umask 077
swift -e '
import CryptoKit
import Foundation
let key = Curve25519.Signing.PrivateKey()
try key.rawRepresentation.base64EncodedData().write(to: URL(fileURLWithPath: "test-key"))
print(key.publicKey.rawRepresentation.base64EncodedString())
' > public-key
plist=Scripts/Info.plist
tag="v$(plutil -extract CFBundleShortVersionString raw -o - "$plist")"
account="$(plutil -extract CFBundleIdentifier raw -o - "$plist")"
plutil -replace SUPublicEDKey -string "$(cat public-key)" "$plist"
cp "$plist" Branchy.app/Contents/Info.plist
codesign --force --sign - Branchy.app
archive=dist/Branchy-macOS-universal.zip
ditto -c -k --sequesterRsrc --keepParent Branchy.app "$archive"
cat > appcast.xml <<XML
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel><sparkle:bundleIdentifier>$account</sparkle:bundleIdentifier></channel>
</rss>
XML
sign() { "$signer" --ed-key-file test-key "$@"; }
sign appcast.xml
printf 'Test updates with <markup> & unicode ✓\n' > notes.txt
swift Scripts/UpdateFeed.swift create "$plist" dist/appcast.xml "$archive" "$(sign -p "$archive")" notes.txt
sign dist/appcast.xml
grep -Fq '&lt;markup&gt; &amp;' dist/appcast.xml
Scripts/verify-update.sh dist "$tag"
reject() {
  if "$@"; then
    echo "Unexpectedly accepted invalid release" >&2
    exit 1
  fi
}
reject Scripts/verify-update.sh dist v0.0.0
cp dist/appcast.xml signed.xml
sed -i '' 's/Test updates/Edited updates/' dist/appcast.xml
reject Scripts/verify-update.sh dist "$tag"
cp signed.xml dist/appcast.xml
cp appcast.xml old.xml
cp signed.xml appcast.xml
reject Scripts/verify-update.sh dist "$tag"
cp old.xml appcast.xml
printf 'altered' >> "$archive"
reject Scripts/verify-update.sh dist "$tag"
echo "Verified valid release and rejected mismatched tag, modified notes, replay and altered archive."
