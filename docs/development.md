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

## Publish a signed update

Branchy uses [Sparkle 2](https://sparkle-project.org/documentation/) for in-app updates. The initial signed [appcast](../appcast.xml) contains no releases. GitHub Actions publishes a new entry only for a verified, stable GitHub Release. Pushing code alone leaves the update channel unchanged.

1. Increment both version fields in [Info.plist](../Scripts/Info.plist). Use a three-part release number and a strictly increasing integer build. Commit and push to `main`. Wait for the macOS workflow to pass.
2. Prepare a nonempty plain-text notes file outside the checkout. The same notes appear in the update prompt and on GitHub.
3. From a clean checkout on the signing Mac, with the GitHub CLI authenticated, run **one** of the commands below. Each publishes immediately.

```sh
Scripts/release.sh /path/to/notes.txt --notarize
# For a build without Apple notarization, omit the flag.
Scripts/release.sh /path/to/notes.txt
```

The script builds a universal ZIP, signs the final archive and feed, verifies both, and publishes the GitHub release with checksums. Sparkle’s Ed25519 key is in the signing Mac’s login Keychain under account `io.github.alexander6060.Branchy`. Protect a backup using [Sparkle’s key management instructions](https://sparkle-project.org/documentation/). Keep the private key out of Git and CI. Loss of the key can require users to reinstall. Developer ID signing and Apple notarization are separate from update signatures. Ad hoc builds include a library validation exception for the embedded framework. Developer ID builds sign the nested helpers with the app’s identity.

The [publish workflow](../.github/workflows/updates.yml) downloads the latest stable release, checks both signatures, build number, versioned URL, architectures and app metadata, then updates only `appcast.xml` on `main`. Pull this commit before the next release. If publication fails, the previous signed feed stays live. Fix the cause and retry **Publish signed update** in Actions with the release tag. The workflow needs permission to write that file.

Run `Scripts/package.sh` followed by `Scripts/test-updates.sh` to exercise signing and rejection cases locally with a temporary key. Neither command publishes. Forks should change the bundle ID, feed URL, repository links and signing key before distributing their own builds.

## Landing page

The [website](../web) uses TypeScript, Vite and Three.js. The Swift app builds independently. Run these commands from the repository root with Node.js 24 and npm.

```sh
npm ci --prefix web
npm run dev --prefix web
```

`npm run build --prefix web` checks the types and writes the site to `web/dist`. Vite reuses the artwork in `docs/brand` and `docs/screenshots`. Treat `web/public` as generated output.

The [website workflow](../.github/workflows/website.yml) deploys [branchy-mac.vercel.app](https://branchy-mac.vercel.app) on pushes to `main` and after the signed update workflow publishes the release feed. Vercel builds from the repository root using [vercel.json](../vercel.json).

Publishing a stable GitHub release updates the version label, release notes link and both download buttons together. Vite reads the version and ZIP URL from the verified `appcast.xml` and fails the build if they disagree. Drafts, prereleases and failed verification leave the previous download in place.

GitHub Actions uses the `production` environment and the repository variables `VERCEL_ORG_ID` and `VERCEL_PROJECT_ID`. Vercel's `branchy-main` OIDC policy grants this workflow short-lived deployment access to `branchy-mac`. Update the policy if you rename the repository, workflow file or branch.

## Design checks

The optional project Codex hooks run when Impeccable is installed or linked at `.agents/skills/impeccable`. Local links and hook consent stay outside Git. Review the packaged Mac app against the [design guide](../DESIGN.md). The web checks do not inspect SwiftUI.

The [README screenshots](screenshots) show the native workspace rendered with demo Git history and sample worktree data. Use sample projects when refreshing these images so personal paths, credentials and private code stay out of the repository.
