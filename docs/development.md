# Developing Branchy

Open `Package.swift` in Xcode or use the commands below from the repository root. Target macOS 14 or later with Swift 5.10 or newer and a recent Git.

```sh
swift test
swift test -c release
Scripts/build.sh debug
open dist/Branchy.app
```

The debug build targets the current Mac. Run `Scripts/build.sh` without arguments for a universal release build. Both generate the Dock icon from the [editable SVG](brand/branchy-icon.svg), bundle the menu mark and verify the signature.

## Package a release

Check the version and build number in [Info.plist](../Scripts/Info.plist). Run `Scripts/package.sh` to create `dist/Branchy-macOS-universal.zip`. The script extracts the archive, verifies the signature and both architectures, and prints the SHA-256 checksum. Local builds and CI use ad hoc signing by default.

For a notarized release, set `BRANCHY_SIGNING_IDENTITY` to your Developer ID Application identity and `BRANCHY_NOTARY_PROFILE` to a configured Keychain profile for `notarytool`. Only `Scripts/package.sh --notarize` submits the app to Apple. After acceptance it staples the ticket and validates the extracted copy. Publishing to GitHub is a separate step.

See [release scope and validation](../PLAN.md) for the manual test plan.

## Design checks

The optional project Codex hooks run when Impeccable is installed or linked at `.agents/skills/impeccable`. Local links and hook consent stay outside Git. Review the packaged Mac app against the [design guide](../DESIGN.md). The web checks do not inspect SwiftUI.

The [README screenshots](screenshots) show the native workspace rendered with demo Git history and sample worktree data. Use sample projects when refreshing these images so personal paths, credentials and private code stay out of the repository.
