# Using Branchy

## Find your projects

Choose **Scan This Mac** to review local disks and exclusions. Quick scan looks in project folders first and skips common build directories, dependencies and caches. You can add results while scanning continues. If a project is missing, check skipped paths and **Settings → Discovery**, include generated folders or open the folder directly with ⌘O.

Select trusted paths and choose **Trust and Add**. Branchy groups worktrees by their shared Git directory, including linked folders outside the scan root. Right-click a repository to pin it or forget it. Forgetting removes the group from Branchy and leaves its files on disk.

Discovery reads Git metadata locally without fetching or running Git. Once you open a project, its Git configuration, hooks and filters apply. Branchy stores trusted paths, worktree identities, preferences and commit drafts in macOS defaults. Remote operations use your Git transport and credentials.

## Choose a branch or worktree

| Goal | Action |
| --- | --- |
| Resume another task | Press ⌘K or select its worktree in the sidebar. A branch already checked out elsewhere has an **Open Worktree** action in **Branches**. |
| Switch the current folder | Click the branch name in the header. Type a few letters, use ↑ and ↓ to select a match, then press Return. Escape closes the list. |
| Check out a remote branch | Fetch to refresh the list. Selecting a remote match in the header reuses a matching local tracking branch or creates one. Choose a local name inline if needed. |
| Start from remote main | **New from origin/main** fetches main from origin. Turn off **Switch to the new branch here** to leave the current checkout untouched. Publish the branch when you want an upstream. |
| Start from another commit | Select a commit in **History** and use the branch button above the graph. |
| Keep two tasks open | Choose **New Worktree** and give the new checkout its own folder. Manage it under **Repository → Worktrees**. |

Detached worktrees start collapsed. Expand **Detached worktrees** in the sidebar, **Repository → Worktrees**, Quick Actions, or ⌘K. You can also search for a folder to find it directly.

## Commit and sync

**Changes** separates staged and unstaged files. A commit includes only staged content. The summary accepts 72 characters on one line and the optional description accepts 4,000. An oversized paste leaves the draft intact.

**Pull** requires a clean checkout and a fast-forward. If history diverges, fetch and review it in **History** before merging or rebasing. Finish an interrupted Git operation in **Changes**.

**Push** sends the selected branch tip. **Publish** sets up tracking when there is one unambiguous remote. If Git settings conflict or several destinations are possible, Branchy asks you to choose. Use Terminal for a remote with multiple push URLs.

## Remove and recover

- **Branches → trash** deletes a free local branch using Git’s merged-branch check. Deleting a remote branch affects everyone using that remote. Check the destination before confirming.
- For a detached linked worktree, click the **trash** button in the sidebar or **Delete** in **Repository → Worktrees**. One click saves its commit in Recovery and deletes that folder without a confirmation dialog. Right-click and choose **Remove Worktree…** if you want to review first.
- To clean up one repository, clear the filter in **Repository → Worktrees**, expand **Detached worktrees**, and click **Delete all clean**. This includes the current checkout if it’s a clean detached link. Branchy saves each tip in Recovery and reports any folders it couldn’t remove.
- For a linked worktree on a branch, **Repository → Worktrees → Remove** asks for confirmation and keeps the branch. Both paths protect the primary checkout and check for locks, pending operations (including `git bisect`), edits, untracked files and ignored files.
- **Repository → Recovery** creates a branch from a saved commit or reflog entry. Branchy saves refs under `refs/branchy/recovery/` before local branch deletion, history rewrites and leaving detached tips. They retain commits until removed with Git. They cannot recover uncommitted files.
- **Stash Apply** and **Pop** restore both the index and working files. A failed restore keeps the stash.

If Git hides edits through `assume-unchanged` or `skip-worktree`, Branchy may ask you to inspect those files and clear their flags before continuing. Absent files in sparse checkouts are allowed.

## Software updates

**Coming from 0.1.0?** That version has no updater. Download the [latest universal build](https://github.com/Alexander6060/Branchy/releases/latest/download/Branchy-macOS-universal.zip), quit Branchy with ⌘Q, unzip the download and replace Branchy.app in Applications. Your projects, settings and drafts stay in place.

In 0.2.0 and later, open **Settings → Updates** to see the version and last check time. Daily checks and automatic installation are on by default. Closing the window leaves Branchy running in the menu bar. Quit with ⌘Q to finish a downloaded update. Active Git writes finish first.

- Turn off automatic installation to review release notes before downloading.
- Turn off daily checks to use only **Branchy → Check for Updates…**. Manual checks let you install and relaunch immediately.
- If an update cannot be verified, keep your current copy and try again later.

Checks contact GitHub for the signed release feed. Sparkle system profiling is disabled. Branchy sends no repository names, paths, or Git credentials to the update service.

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| ⌘K | Find a worktree |
| ⌥⌘K | Open Quick Actions while Branchy is active |
| ⌘1 through ⌘4 | History, Changes, Branches, Repository |
| ⇧⌘B / ⇧⌘T | New branch / new worktree |
| ⌘O / ⌘N / ⇧⌘N | Open, initialize or clone |
| ⌘R / ⇧⌘F | Refresh local state / fetch remotes |
| ⌘, | Open settings |

Close the workspace with ⌘W. Reopen it from the menu bar or **File → Show Branchy**. **Settings → Menu Bar** controls visibility and filters. Click the dimmed area around a dialog or press Escape to cancel before an operation starts.
