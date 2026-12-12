# Local Git and worktree design

[Release plan](../PLAN.md)

## One repository, several independent checkouts

A project is one local Git repository. Its branches, tags, remotes, stash list and history are shared. Each worktree has its own path, HEAD, index, files and operation state. A branch can exist without a worktree. A detached worktree can exist without a branch.

| Record | Stable identity and important state |
| --- | --- |
| Repository | Canonical absolute common Git directory, with volume and file identifiers where available. Separate clones with identical remote URLs stay separate. |
| Worktree | Repository plus administrative Git directory. Store the current path separately. Track main, linked, bare, detached, unborn, locked, inaccessible, missing and prunable states independently as appropriate. |
| Ref | Repository plus full ref name, object ID, upstream, ahead/behind and associated worktrees. Keep ref names case-sensitive. |
| Window | Selected worktree, inspected ref or commit, graph position, filters and draft message per worktree. An inspector selection never changes the target of a write. |
| Operation | Immutable target, requested action, expected HEAD and branch, affected refs, start time, progress and result. Redact credentials, remote URL secrets, paths in exported diagnostics and command output by default. |

Resolve identities with [Git rev-parse](https://git-scm.com/docs/git-rev-parse) using `--path-format=absolute --git-common-dir` and `--git-dir`. Build the checkout list with [git worktree list --porcelain -z](https://git-scm.com/docs/git-worktree). Join [refs](https://git-scm.com/docs/git-for-each-ref) to those records by full name. Read [status](https://git-scm.com/docs/git-status) per worktree using `--porcelain=v2 --branch -z`. Reconcile stale identities on move or drive reconnect before restoring actions.

## Discovery without surprises

1. Show mounted local disks, configurable folder exclusions and what Branchy will read before **Start Scan**. Default to all accessible local disks, including attached local drives. Network shares require an explicit selection. Let the user add a folder, clone or initialize immediately instead.
2. Enumerate in bounded batches off the main thread. Include hidden locations, nested repos, submodules, bare candidates and `.git` files as well as directories. Avoid symlink loops, duplicate volume mounts and Git object stores. Stay inside allowed roots, skip excluded paths and avoid downloading cloud placeholders.
3. Discover candidates through filesystem metadata only. Present the paths for import, including unfamiliar roots and repositories whose Git metadata points elsewhere. Allow a trusted folder or selected repos to be approved in one step. [Git warns that repository configuration and hooks can execute commands](https://git-scm.com/docs/git#_security). Never run Git in an untrusted candidate or silently edit `safe.directory`.
4. Index approved repositories. Follow Git’s registered worktrees, even outside the original folder. Respect exclusions and access boundaries when following links. Show an unavailable entry with a way to grant access. Keep skipped, denied and disconnected locations visible in the scan report. Never require Full Disk Access to proceed. Account for [macOS folder permissions](https://developer.apple.com/documentation/bundleresources/information-property-list/nsdocumentsfolderusagedescription).
5. Show useful results progressively. Cancel retains imported entries. Rescan on demand and refresh known projects on launch. Discover changes to trusted folders incrementally. A scan never fetches, publishes or prunes anything. Remote-tracking branches are local snapshots until the user fetches.

## Git execution

Use Foundation Process with a verified executable, explicit working directory and argument array. Keep command construction separate from parsing. Handle arbitrary paths with NUL-delimited formats and literal path handling where supported. Validate branch names and separate revision arguments from paths. Keep credentials out of process arguments, logs and the app database. Surface missing Git, SSH agent, signing, hook and credential-helper failures with specific remedies.

A shared Swift actor per repository serializes app writes from all windows and the menu bar. Allow cancellable reads with bounded concurrency. Recheck paths, branch, HEAD, index and relevant remote state before mutation. If another tool changed the target, stop and show the new state. Git’s own locks and failures remain authoritative. Never delete a lock automatically.

Refresh after completion, failure, process interruption, app activation and debounced file events. Watch both shared metadata and individual checkouts. Prioritize visible and pinned worktrees. Do a fresh read after lost events or wake. Invalidate superseded responses so a slow refresh for one folder cannot overwrite another. Keep the local catalog, bookmarks, preferences and caches rebuildable. Git owns the source of truth.

## Actions by target

| Target | Menu bar and main window behavior |
| --- | --- |
| Checked-out local branch | Open that folder, inspect changes, fetch, pull or push there. Show the upstream and destination. Quick Pull permits a clean fast-forward. Divergence stops the pull so the user can choose merge or rebase. |
| Branch checked out elsewhere | **Open Existing Worktree** focuses it. Offer a new branch from that commit for a second checkout. Never force a duplicate checkout. |
| Local branch with no worktree | Inspect, compare, create a worktree, switch a chosen worktree or push the explicit branch to a named destination. Pull is available in a checkout tracking an upstream. |
| Remote-tracking branch | Fetch, inspect, compare or create a local tracking branch in a chosen worktree. Handle duplicate branch names across remotes explicitly. |
| Detached HEAD | Inspect, compare, commit with a clear warning, or create a branch here. Offer to retain unreferenced commits before leaving. |
| Unborn or bare repository | Show first-commit guidance for an empty checkout. A bare repository offers history, refs and worktree creation. |
| Conflict, missing access or pending operation | Expose the reason and the relevant remedy. Keep unrelated worktrees navigable. |

[Pull integrates into the current branch](https://git-scm.com/docs/git-pull). [Push can specify a source and destination ref](https://git-scm.com/docs/git-push). The same targeting rules apply to keyboard commands and contextual menus.

## Graph and changes

- Stream [topologically ordered history](https://git-scm.com/docs/git-log) with parent IDs. Seed traversal from local branches, remote-tracking refs, peeled commit tags and **every worktree HEAD**, including detached tips. Treat stashes and recovery refs separately. Allow the user to inspect those histories without filling the everyday graph with internal refs.
- Assign stable lane positions in a pure layout function. Carry pending parents across page boundaries. Support octopus merges, multiple roots, shallow boundaries and missing objects. Retain selection by commit ID through refresh. A filter must distinguish omitted ancestry from a real edge.
- Reuse visible table rows and draw only visible edges. Enable keyboard traversal and a textual parent list. Show an empty state for a repo without commits and label incomplete history when offline or shallow.
- Separate staged, unstaged, untracked and conflicted files. Show unified or side-by-side text, whitespace controls, word changes, file history, blame and comparisons by branch, commit or merge base. Handle renames, binary and oversized files explicitly. Cap previews with an opt-in to load more.
- Stage and unstage by file, hunk or line. Verify partial patches against the current index before applying. On stale input, reload the diff and keep the draft. A commit uses only the staged content. Confirm amendments and show the active identity and signing result.

## Recovery is part of each operation

- **Switching and cleanup.** Check staged, unstaged, untracked and ignored files before operations that could remove them. Offer commit, explicit stash, another worktree or cancel. Distinguish removing a worktree, deleting its branch and forgetting it in Branchy. Preview the exact path and potential data loss. Protect the main, dirty and locked worktrees from quick removal. Preview prune candidates and offer repair for moved paths.
- **Conflicts.** Detect ongoing merges, rebases, cherry-picks and reverts after relaunch. Show the base, named sides and editable result. Label sides with real commit or branch names during rebase. Handle add/delete, rename and binary decisions. Allow external resolution, refresh, mark resolved, continue, skip where supported or abort. Explain what abort restores.
- **History editing.** Preview the affected range for rebase, reorder, edit, reword, squash, fixup and drop. Save a recovery ref before local history rewrites. A reflog browser can restore a commit to a new branch. Show the retention policy and allow manual cleanup. A recovery ref protects commits only. Warn separately about uncommitted changes.
- **Publishing.** Send the selected commit directly when the destination is unambiguous. Review the target when tracking and push settings disagree. Keep destructive commands in the main window. For a justified rewrite require an explicit expected remote object ID with a lease. Respect protected branches. Treat an interrupted network write as uncertain until reread. Avoid blind retries.

## Evidence from planning

In temporary repositories on Apple Git 2.54.0, a main checkout, a linked branch and a detached checkout reported one common directory and distinct Git directories. A second checkout of the busy branch failed. An unused branch had no worktree path. Staging a file in the linked checkout left the main index unchanged. A history query limited to branches, remotes and tags omitted a detached commit that `git log --all` included. These observations inform the proposed integration tests. They do not constitute app test results.
