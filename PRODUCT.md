# Branchy

<!-- impeccable:product-schema 1 -->

## Platform

macOS

Branchy is an open-source native Mac app with a main window and a menu bar item.

## Stack

Branchy is a Swift package for macOS 14 and later. It uses SwiftUI, AppKit and the installed Git executable. Open Package.swift in Xcode for development or run Scripts/build.sh for a standalone app bundle. The project uses the MIT license. The intended public distribution channel is GitHub Releases.

## Users

Developers who work on several repositories and linked worktrees at once. They need to find a task, tell where its branch is checked out, and resume work without disturbing another checkout.

## Product purpose

Make the correct working folder easy to find and act on from anywhere on the Mac. A developer should be able to leave an unfinished change in one worktree, inspect a commit in another, and return to the original change with its staging state intact.

## Operating context

The developer may use the terminal, an editor and Branchy against the same repositories. A folder, branch, index, in-progress operation or remote can change outside the app. Core Git operations must remain useful for projects hosted elsewhere and for repositories with no remote.

## Capabilities and constraints

- Offer all accessible local disks by default during onboarding. Let developers exclude folders. Discover repositories, local and remote-tracking branches and associated worktrees. Group them by the local repository they share.
- Keep the developer inside Branchy when opening or creating a worktree. Offer separate actions for Finder, an editor and a terminal.
- Open a project into its full commit graph, with direct access to changes, diffs, commits and branch operations.
- Support worktree creation and switching, routine Git operations, advanced history editing, conflict resolution and recovery in the first public release.
- Provide a configurable menu bar item with grouped navigation and contextual actions, including pull and push.
- Keep common operations direct. Use the configured Git transport and request a destination only when the choice is ambiguous. Keep destructive actions explicit.

## Brand commitments

The name is Branchy. Create an original app icon and a recognizable menu bar mark. Use Impeccable for design work. The graph should have the depth and clarity of a dedicated Git client such as GitKraken. GitHub Desktop is a reference for approachable day-to-day operations.

## Product principles

1. Show the repository, worktree and branch affected by an action before it runs.
2. Keep choosing a folder, inspecting a branch and changing a checkout distinct.
3. Preserve unrelated work, especially staged changes, across task switches.
4. Explain what changed, what failed and what can be recovered.
5. Keep local work available when a hosting provider is disconnected.
