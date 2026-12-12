# Branchy release plan

## Product decision

Developers using several repositories and worktrees need to answer two questions quickly. Where is this branch open? Which folder will this action affect? The app opens the graph in Branchy, keeps other checkouts intact, and makes Finder, editor and terminal launches explicit.

The current build is **0.2.0** for macOS 14 and later. It focuses on local repositories, worktrees and standard Git transports. The target for public releases is a signed, notarized app archive distributed through GitHub Releases. Source builds use a single Swift package and an ad hoc signature. The license is MIT.

## Current implementation

| Workflow | Entry point and behavior |
| --- | --- |
| Find work | Onboarding defaults to accessible local volumes. Review results, excluded folders and access failures before running Git. Repository identity comes from the common Git directory. Linked folders have separate state. |
| Resume work | Search with ⌘K or use the menu bar. Pin groups, include or hide free branches and remote refs, and open a checkout without changing its branch. |
| Inspect history | History draws parent lanes and labels local, remote and detached tips. Filter or search, inspect parents and files, compare changes and open a file diff or blame. |
| Manage branches and worktrees | Create, track, switch, rename, delete or publish branches. Add, move, lock, remove, repair or prune worktrees. An occupied branch links to its owner. |
| Change files | Review staged and unstaged content, stage selected changes, edit conflict results and commit, amend or sign using Git. Find an interrupted operation again in Changes. |
| Integrate and recover | Fetch, fast-forward, merge, squash, rebase, cherry-pick, revert, reset and use interactive rebase on linear ranges. Browse stashes, tags, remotes, recovery refs and the selected worktree's reflog. |

See [local Git and worktrees](docs/git-engine.md) for behavior and design targets.

## Software updates

The 0.2.0 build starts daily checks from a signed Sparkle feed. Installation waits for quit and active Git writes. See [release signing and publication](docs/development.md#publish-a-signed-update).

## Verification and release gates

- **Automated** — Run `swift test` and `swift test -c release` against temporary Git repositories and local bare remotes. Exercise scanner exclusions, lookalike markers, merge topology, stale selections, hidden edits, stage isolation, conflicts, recovery, branch targeting and push destination changes.
- **Desktop** — Create and verify the universal archive with `Scripts/package.sh`. Scan a folder containing a repository, a linked worktree with edits, and an invalid marker. Verify grouping, switch tasks, select commits, inspect a diff, perform a clean pull and publish to a local remote. Check both indexes and the destination with Git. Close the last workspace window, reopen Quick Actions and test keyboard shortcuts.
- **Before public distribution** — Validate on the oldest supported Mac, with remounted disks and large libraries. Run `Scripts/package.sh --notarize` with release credentials and test a downloaded archive on Apple Silicon and Intel.

## Boundaries of this build

- Local status refreshes on activation, after actions, on demand and on a configurable timer. An all-disk scan is explicit. System mounts, symlink traversal and ubiquitous cloud entries are skipped. Remote branches reflect fetched refs.
- A worktree with unrelated changes should stay open while another one is used. Some filesystem transitions, submodule conflicts and unusual binary or oversized files need an external editor or Terminal. Interactive rebase does not flatten merge ranges.
- Scanning local disks depends on macOS permissions. Quick mode skips system libraries, generated and dependency folders. The deeper scan includes those additional folders while protecting excluded locations and cloud placeholders.
