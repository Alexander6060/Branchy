<img align="right" width="76" src="docs/brand/branchy-icon.svg" alt="Branchy logo">

# Branchy

A native macOS Git client for developers working across multiple repositories and worktrees. Jump from a half-finished feature to a hotfix and back. Each worktree keeps its own files, staged changes and commit draft.

[Download for macOS](https://github.com/Alexander6060/Branchy/releases/latest) · [User guide](docs/guide.md) · [Build from source](#build-from-source)

![Branchy showing three repositories, the Atlas commit graph and details of the selected commit](docs/screenshots/history.png)

## Install

You need **macOS 14 or later** and a recent version of Git. Download `Branchy-macOS-universal.zip` for Apple Silicon or Intel, unzip it and move **Branchy.app** to Applications.

**Version 0.1.0 is ad hoc signed and has not been notarized by Apple.** macOS may block the downloaded app. You can [build it locally](#build-from-source) using Xcode.

## Switch tasks

1. Press **⌘O** to open a repository or choose **Scan This Mac**. Review the results and add only repositories you trust. Scanning stays local. Opening a repository can run its Git hooks and filters.
2. Press **⌘K** to jump to a worktree. To switch branches in the current folder, click the branch name and type a few letters. Local matches appear above remote matches.
3. Choose **New from origin/main** to start from the latest remote main, or **New Worktree** to work in a separate folder.

![Repository view showing the active checkout, a linked worktree with edits and a clean worktree](docs/screenshots/worktrees.png)

## Review and ship

In **Changes**, compare files side by side or in a unified diff. Stage individual lines, hunks or whole files. **History** lets you compare commits, trace a line with blame, merge, rebase and cherry-pick.

![Branchy in dark mode with a staged Swift diff, unstaged files and a commit draft](docs/screenshots/changes.png)

Close the window with **⌘W** to keep Branchy in the menu bar. From there you can jump to a worktree, fetch, pull or push. Pull only fast-forwards a clean checkout.

## Build from source

Use Xcode with Swift 5.10 or later. Branchy uses SwiftUI, AppKit and the Git executable on your Mac. It has no third-party Swift dependencies.

```sh
git clone https://github.com/Alexander6060/Branchy.git
cd Branchy
swift test
Scripts/build.sh
open dist/Branchy.app
```

[Shortcuts and recovery](docs/guide.md) · [Git internals](docs/git-engine.md) · [Packaging](docs/development.md) · [Design](DESIGN.md) · [MIT license](LICENSE)
